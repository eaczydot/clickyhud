import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum ClickyNoteSource: String, Codable, CaseIterable {
    case manual
    case voiceCommand
    case transcript
    case response
    case webPage

    var title: String {
        switch self {
        case .manual: return "Manual"
        case .voiceCommand: return "Voice"
        case .transcript: return "Transcript"
        case .response: return "Response"
        case .webPage: return "Page"
        }
    }
}

struct ClickyNote: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var source: ClickyNoteSource
    var createdAt: Date
    var updatedAt: Date
    var pinned: Bool
    var linkedTranscript: String?
    var linkedResponse: String?
    var sourceURL: URL?

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        source: ClickyNoteSource,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        pinned: Bool = false,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil,
        sourceURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pinned = pinned
        self.linkedTranscript = linkedTranscript
        self.linkedResponse = linkedResponse
        self.sourceURL = sourceURL
    }
}

@MainActor
final class ClickyNotesStore: ObservableObject {
    static let shared = ClickyNotesStore()

    @Published private(set) var notes: [ClickyNote] = [] {
        didSet { save() }
    }

    let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {
        let directory = ClickyStorage.supportDirectory
            .appendingPathComponent("Notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("notes.json")
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        notes = load()
    }

    @discardableResult
    func addNote(
        title: String? = nil,
        body: String,
        source: ClickyNoteSource,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil,
        sourceURL: URL? = nil
    ) -> ClickyNote? {
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBody.isEmpty else { return nil }

        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = ClickyNote(
            title: cleanTitle?.isEmpty == false ? cleanTitle! : Self.makeTitle(from: cleanBody),
            body: cleanBody,
            source: source,
            linkedTranscript: linkedTranscript,
            linkedResponse: linkedResponse,
            sourceURL: sourceURL
        )
        notes.insert(note, at: 0)
        sortNotes()
        return note
    }

    func remove(_ note: ClickyNote) {
        notes.removeAll { $0.id == note.id }
    }

    func togglePinned(_ note: ClickyNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes[index].pinned.toggle()
        notes[index].updatedAt = Date()
        sortNotes()
    }

    func clearAll() {
        notes.removeAll()
    }

    private func load() -> [ClickyNote] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([ClickyNote].self, from: data) else {
            return []
        }
        return decoded.sorted(by: Self.noteSort)
    }

    private func save() {
        do {
            let data = try encoder.encode(notes)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Clicky notes save failed: \(error.localizedDescription)")
        }
    }

    private func sortNotes() {
        notes.sort(by: Self.noteSort)
    }

    private static func noteSort(lhs: ClickyNote, rhs: ClickyNote) -> Bool {
        if lhs.pinned != rhs.pinned {
            return lhs.pinned && !rhs.pinned
        }
        return lhs.createdAt > rhs.createdAt
    }

    private static func makeTitle(from body: String) -> String {
        let firstLine = body.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Clicky Note"
        guard !firstLine.isEmpty else { return "Clicky Note" }
        return firstLine.count > 54 ? String(firstLine.prefix(51)) + "..." : firstLine
    }
}

@MainActor
final class ClickyNoteCaptureService {
    static let shared = ClickyNoteCaptureService()

    private let voiceCommandPrefixes = [
        "take a note",
        "save this as a note",
        "save this note",
        "save note",
        "remember this",
        "note this"
    ]

    private init() {}

    @discardableResult
    func captureExplicit(
        body: String,
        title: String? = nil,
        source: ClickyNoteSource = .manual,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil,
        sourceURL: URL? = nil
    ) -> ClickyNote? {
        ClickyNotesStore.shared.addNote(
            title: title,
            body: body,
            source: source,
            linkedTranscript: linkedTranscript,
            linkedResponse: linkedResponse,
            sourceURL: sourceURL
        )
    }

    @discardableResult
    func captureLatestRuntime(from companionManager: CompanionManager) -> ClickyNote? {
        let transcript = companionManager.lastTranscript
        let response = companionManager.lastResponse
        let body = [transcript, response]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        return captureExplicit(
            body: body,
            title: "Clicky response",
            source: response == nil ? .transcript : .response,
            linkedTranscript: transcript,
            linkedResponse: response
        )
    }

    @discardableResult
    func captureVoiceCommandIfNeeded(_ transcript: String) -> ClickyNote? {
        guard let content = noteContent(fromVoiceCommand: transcript) else { return nil }
        return captureExplicit(
            body: content,
            title: "Voice note",
            source: .voiceCommand,
            linkedTranscript: transcript
        )
    }

    func noteContent(fromVoiceCommand transcript: String) -> String? {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = trimmed.lowercased()

        for prefix in voiceCommandPrefixes {
            guard lowercased == prefix || lowercased.hasPrefix(prefix + " ") || lowercased.hasPrefix(prefix + ":") else {
                continue
            }

            var content = String(trimmed.dropFirst(prefix.count))
            content = content.trimmingCharacters(in: .whitespacesAndNewlines)
            content = content.trimmingCharacters(in: CharacterSet(charactersIn: ":,-"))
            content = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return content.isEmpty ? nil : content
        }
        return nil
    }
}

enum ClickyShelfItemKind: Codable, Equatable, Sendable {
    case file(bookmark: Data)
    case text(String)
    case link(URL)

    enum CodingKeys: String, CodingKey { case type, value }
    enum KindTag: String, Codable { case file, text, link }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(KindTag.self, forKey: .type) {
        case .file:
            self = .file(bookmark: try container.decode(Data.self, forKey: .value))
        case .text:
            self = .text(try container.decode(String.self, forKey: .value))
        case .link:
            self = .link(try container.decode(URL.self, forKey: .value))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .file(let bookmark):
            try container.encode(KindTag.file, forKey: .type)
            try container.encode(bookmark, forKey: .value)
        case .text(let text):
            try container.encode(KindTag.text, forKey: .type)
            try container.encode(text, forKey: .value)
        case .link(let url):
            try container.encode(KindTag.link, forKey: .type)
            try container.encode(url, forKey: .value)
        }
    }
}

struct ClickyShelfItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var kind: ClickyShelfItemKind
    var title: String?
    var createdAt: Date
    var updatedAt: Date
    var isTemporary: Bool

    init(
        id: UUID = UUID(),
        kind: ClickyShelfItemKind,
        title: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isTemporary: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isTemporary = isTemporary
    }

    var identityKey: String {
        switch kind {
        case .file(let bookmark):
            if let url = ClickyBookmark(data: bookmark).resolveURL() {
                return "file://" + url.standardizedFileURL.path
            }
            return "file://missing/" + bookmark.base64EncodedString()
        case .text(let text):
            return "text://" + text
        case .link(let url):
            return "link://" + url.absoluteString
        }
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        switch kind {
        case .file(let bookmark):
            guard let url = ClickyBookmark(data: bookmark).resolveURL() else { return "Missing file" }
            return (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
        case .text(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count > 60 ? String(trimmed.prefix(57)) + "..." : (trimmed.isEmpty ? "Text" : trimmed)
        case .link(let url):
            return url.host(percentEncoded: false) ?? url.absoluteString
        }
    }
}

struct ClickyBookmark: Sendable, Equatable, Codable {
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(url: URL) throws {
        guard url.isFileURL else {
            throw NSError(domain: "ClickyBookmark", code: 1, userInfo: [NSLocalizedDescriptionKey: "URL is not a file URL"])
        }
        self.data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolve() -> (url: URL?, refreshedData: Data?) {
        guard !data.isEmpty else { return (nil, nil) }
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if isStale, let refreshed = try? url.bookmarkData(options: [.withSecurityScope]) {
                return (url, refreshed)
            }
            return (url, nil)
        } catch {
            print("Clicky bookmark resolve failed: \(error.localizedDescription)")
            return (nil, nil)
        }
    }

    func resolveURL() -> URL? {
        resolve().url
    }
}

struct ClickyPendingContext: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var source: String

    init(id: UUID = UUID(), title: String, body: String, source: String) {
        self.id = id
        self.title = title
        self.body = body
        self.source = source
    }

    var promptBlock: String {
        """
        [\(source)] \(title)
        \(body)
        """
    }
}

enum ClickyStorage {
    static var supportDirectory: URL {
        let support = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = (support ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Clicky", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var shelfDirectory: URL {
        let directory = supportDirectory.appendingPathComponent("Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var temporaryShelfDirectory: URL {
        let directory = shelfDirectory.appendingPathComponent("Temporary", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

extension URL {
    func clickyAccessSecurityScopedResource<Value>(_ accessor: (URL) throws -> Value) rethrows -> Value {
        let didStart = startAccessingSecurityScopedResource()
        defer {
            if didStart {
                stopAccessingSecurityScopedResource()
            }
        }
        return try accessor(self)
    }
}
