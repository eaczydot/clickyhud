import Foundation

enum ClickyNoteSource: String, Codable, CaseIterable {
    case manual
    case voiceCommand
    case session
    case transcript
    case response

    var title: String {
        switch self {
        case .manual:
            return "Manual"
        case .voiceCommand:
            return "Voice"
        case .session:
            return "Session"
        case .transcript:
            return "Transcript"
        case .response:
            return "Response"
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
    var linkedSessionId: String?
    var linkedTranscript: String?
    var linkedResponse: String?

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        source: ClickyNoteSource,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        pinned: Bool = false,
        linkedSessionId: String? = nil,
        linkedTranscript: String? = nil,
        linkedResponse: String? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pinned = pinned
        self.linkedSessionId = linkedSessionId
        self.linkedTranscript = linkedTranscript
        self.linkedResponse = linkedResponse
    }
}
