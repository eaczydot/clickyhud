import Foundation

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
        linkedSessionId: String? = nil,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil
    ) -> ClickyNote? {
        ClickyNotesStore.shared.addNote(
            title: title,
            body: body,
            source: source,
            linkedSessionId: linkedSessionId,
            linkedTranscript: linkedTranscript,
            linkedResponse: linkedResponse
        )
    }

    @discardableResult
    func captureLatestRuntime() -> ClickyNote? {
        let runtime = ClickySessionAdapter.shared
        let transcript = runtime.latestTranscript
        let response = runtime.latestResponse

        let body = [transcript, response]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        return captureExplicit(
            body: body,
            title: "Clicky runtime note",
            source: response == nil ? .transcript : .response,
            linkedTranscript: transcript,
            linkedResponse: response
        )
    }

    @discardableResult
    func captureSession(_ session: SessionState) -> ClickyNote? {
        let messageText = session.lastMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chatText = session.chatItems.reversed().compactMap { item -> String? in
            switch item.type {
            case .user(let text), .assistant(let text), .thinking(let text):
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .toolCall, .interrupted:
                return nil
            }
        }.first { !$0.isEmpty }

        let body = messageText?.isEmpty == false ? messageText! : (chatText ?? "")
        return captureExplicit(
            body: body,
            title: session.displayTitle,
            source: .session,
            linkedSessionId: session.sessionId,
            linkedTranscript: session.lastMessageRole == "user" ? body : nil,
            linkedResponse: session.lastMessageRole == "assistant" ? body : nil
        )
    }

    @discardableResult
    func captureVoiceCommandIfNeeded(
        _ transcript: String,
        linkedSessionId: String? = nil,
        linkedResponse: String? = nil
    ) -> ClickyNote? {
        guard let content = noteContent(fromVoiceCommand: transcript) else { return nil }
        return captureExplicit(
            body: content,
            title: "Voice note",
            source: .voiceCommand,
            linkedSessionId: linkedSessionId,
            linkedTranscript: transcript,
            linkedResponse: linkedResponse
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
