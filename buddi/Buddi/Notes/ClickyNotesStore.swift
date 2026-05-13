import Foundation

@MainActor
final class ClickyNotesStore: ObservableObject {
    static let shared = ClickyNotesStore()

    @Published private(set) var notes: [ClickyNote] = [] {
        didSet { save() }
    }

    let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    var storageLocation: String {
        fileURL.deletingLastPathComponent().path
    }

    private init() {
        let fm = FileManager.default
        let support = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let supportRoot = support ?? fm.temporaryDirectory
        let dir = supportRoot
            .appendingPathComponent("Clicky", isDirectory: true)
            .appendingPathComponent("ClickyNotes", isDirectory: true)
        let legacyDir = supportRoot
            .appendingPathComponent("buddi", isDirectory: true)
            .appendingPathComponent("ClickyNotes", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("notes.json")
        let legacyFileURL = legacyDir.appendingPathComponent("notes.json")
        if !fm.fileExists(atPath: fileURL.path), fm.fileExists(atPath: legacyFileURL.path) {
            try? fm.copyItem(at: legacyFileURL, to: fileURL)
        }

        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        notes = load()
    }

    @discardableResult
    func addNote(
        title: String? = nil,
        body: String,
        source: ClickyNoteSource,
        linkedSessionId: String? = nil,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil
    ) -> ClickyNote? {
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBody.isEmpty else { return nil }

        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = ClickyNote(
            title: cleanTitle?.isEmpty == false ? cleanTitle! : Self.makeTitle(from: cleanBody),
            body: cleanBody,
            source: source,
            linkedSessionId: linkedSessionId,
            linkedTranscript: linkedTranscript,
            linkedResponse: linkedResponse
        )
        notes.insert(note, at: 0)
        return note
    }

    func remove(_ note: ClickyNote) {
        notes.removeAll { $0.id == note.id }
    }

    func togglePinned(_ note: ClickyNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes[index].pinned.toggle()
        notes[index].updatedAt = Date()
        notes.sort { lhs, rhs in
            if lhs.pinned != rhs.pinned {
                return lhs.pinned && !rhs.pinned
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    func clearAll() {
        notes.removeAll()
    }

    private func load() -> [ClickyNote] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        guard let decoded = try? decoder.decode([ClickyNote].self, from: data) else { return [] }
        return decoded.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned {
                return lhs.pinned && !rhs.pinned
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private func save() {
        do {
            let data = try encoder.encode(notes)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save Clicky notes: \(error.localizedDescription)")
        }
    }

    private static func makeTitle(from body: String) -> String {
        let firstLine = body
            .components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Clicky Note"
        if firstLine.count > 54 {
            return String(firstLine.prefix(51)) + "..."
        }
        return firstLine.isEmpty ? "Clicky Note" : firstLine
    }
}
