import Combine
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

enum ClickyVoiceState: String {
    case idle
    case listening
    case processing
    case responding

    var title: String {
        switch self {
        case .idle:
            return "Idle"
        case .listening:
            return "Listening"
        case .processing:
            return "Processing"
        case .responding:
            return "Responding"
        }
    }
}

struct ClickyPermissionState: Equatable {
    var hasAccessibilityPermission = false
    var hasScreenRecordingPermission = false
    var hasMicrophonePermission = false
    var hasScreenContentPermission = false

    var grantedCount: Int {
        [
            hasAccessibilityPermission,
            hasScreenRecordingPermission,
            hasMicrophonePermission,
            hasScreenContentPermission
        ].filter { $0 }.count
    }

    var summary: String {
        "\(grantedCount)/4 granted"
    }

    var missingPermissionNames: [String] {
        var missing: [String] = []
        if !hasAccessibilityPermission { missing.append("Accessibility") }
        if !hasScreenRecordingPermission { missing.append("Screen Recording") }
        if !hasMicrophonePermission { missing.append("Microphone") }
        if !hasScreenContentPermission { missing.append("Screen Content") }
        return missing
    }
}

struct ClickyPointTarget: Equatable {
    let x: Double
    let y: Double
    let label: String?
    let screenNumber: Int?

    var summary: String {
        let targetLabel = label?.isEmpty == false ? label! : "target"
        if let screenNumber {
            return "\(targetLabel) \(Int(x)),\(Int(y)) s\(screenNumber)"
        }
        return "\(targetLabel) \(Int(x)),\(Int(y))"
    }
}

@MainActor
final class ClickySessionAdapter: ObservableObject {
    static let shared = ClickySessionAdapter()

    private struct ClickyAgentTranscript {
        let sessionId: String
        let name: String
        var phase: SessionPhase
        var userMessages: [String]
        var agentOutputs: [String]

        var chatItems: [ChatHistoryItem] {
            var items: [ChatHistoryItem] = []
            for (index, userMessage) in userMessages.enumerated() {
                items.append(ChatHistoryItem(
                    id: "\(sessionId)-user-\(index)",
                    type: .user(userMessage),
                    timestamp: Date().addingTimeInterval(Double(index) * 2)
                ))
                if index < agentOutputs.count {
                    items.append(ChatHistoryItem(
                        id: "\(sessionId)-agent-\(index)",
                        type: .assistant(agentOutputs[index]),
                        timestamp: Date().addingTimeInterval(Double(index) * 2 + 1)
                    ))
                }
            }
            if agentOutputs.count > userMessages.count, let output = agentOutputs.last {
                items.append(ChatHistoryItem(
                    id: "\(sessionId)-agent-latest",
                    type: .assistant(output),
                    timestamp: Date()
                ))
            }
            return items
        }

        var lastUserMessage: String? {
            userMessages.last
        }

        var lastAgentOutput: String {
            agentOutputs.last ?? "\(name) is ready."
        }
    }

    private struct PointingParseResult {
        let spokenText: String
        let pointTarget: ClickyPointTarget?
        let explicitNone: Bool
    }

    private var agents: [ClickyAgentTranscript] = []
    private var timer: Timer?
    private var transientVoiceStateExpiresAt: Date?

    @Published private(set) var voiceState: ClickyVoiceState = .idle
    @Published private(set) var activeAgentCount = 0
    @Published private(set) var selectedModel: String = "claude-sonnet-4-6"
    @Published private(set) var workerBaseURL: String?
    @Published private(set) var isClickyCursorEnabled = true
    @Published private(set) var isCursorOverlayVisible = false
    @Published private(set) var latestTranscript: String?
    @Published private(set) var latestResponse: String?
    @Published private(set) var latestPointTarget: ClickyPointTarget?
    @Published private(set) var permissions = ClickyPermissionState()

    var workerStatusText: String {
        guard let workerBaseURL, !workerBaseURL.isEmpty else {
            return "Worker not configured"
        }
        return URL(string: workerBaseURL)?.host ?? workerBaseURL
    }

    var workerEndpointSummary: String {
        Self.workerEndpoints.joined(separator: " ")
    }

    var cursorOverlayStatusText: String {
        guard isClickyCursorEnabled else { return "Off" }
        if isCursorOverlayVisible { return "Visible" }
        if permissions.hasAccessibilityPermission && permissions.hasScreenRecordingPermission {
            return "Ready"
        }
        return "Needs permission"
    }

    var cursorTargetStatusText: String {
        if let latestPointTarget {
            return latestPointTarget.summary
        }
        guard isClickyCursorEnabled else { return "Off" }
        return isCursorOverlayVisible ? "Awaiting [POINT]" : cursorOverlayStatusText
    }

    private var hasConfiguredWorker: Bool {
        guard let workerBaseURL else { return false }
        return !workerBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static let defaultSelectedModel = "claude-sonnet-4-6"
    private static let workerBaseURLKey = "clickyWorkerBaseURL"
    private static let selectedModelKey = "selectedClaudeModel"
    private static let clickyCursorEnabledKey = "isClickyCursorEnabled"
    private static let screenContentPermissionKey = "hasScreenContentPermission"
    private static let workerEndpoints = ["/chat", "/tts", "/transcribe-token"]

    private init() {}

    func start() {
        guard timer == nil else { return }
        refreshRuntimeState()
        agents = [
            ClickyAgentTranscript(
                sessionId: "clicky-agent-companion",
                name: "Clicky Companion",
                phase: .waitingForInput,
                userMessages: [],
                agentOutputs: [runtimeReadinessMessage()]
            )
        ]
        publishAgents()

        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshRuntimeState()
                self?.syncCompanionReadinessOutput()
                self?.publishAgents()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func spawnAgent() {
        let nextIndex = agents.count + 1
        let agent = ClickyAgentTranscript(
            sessionId: "clicky-agent-\(nextIndex)",
            name: "Clicky Agent \(nextIndex)",
            phase: .waitingForInput,
            userMessages: ["Spawned from the notch."],
            agentOutputs: [runtimeReadinessMessage(prefix: "Clicky agent ready in the notch shell.")]
        )
        agents.append(agent)
        setTransientVoiceState(.processing)
        publishAgents()
    }

    func sendMessage(_ message: String, to sessionId: String) {
        guard let index = agents.firstIndex(where: { $0.sessionId == sessionId }) else { return }

        if let note = ClickyNoteCaptureService.shared.captureVoiceCommandIfNeeded(message, linkedSessionId: sessionId) {
            agents[index].phase = .waitingForInput
            agents[index].agentOutputs.append("Saved note: \(note.title)")
            latestTranscript = note.body
            latestResponse = "Saved note: \(note.title)"
            latestPointTarget = nil
            setTransientVoiceState(.responding)
            publishAgents()
            return
        }

        agents[index].phase = hasConfiguredWorker ? .processing : .waitingForInput
        agents[index].userMessages.append(message)
        latestTranscript = message

        let response = responseForCurrentRuntime(message: message)
        applyRuntimeResponse(response, toAgentAt: index)
        setTransientVoiceState(hasConfiguredWorker ? .processing : .responding)
        publishAgents()
    }

    func ingestRuntimeResponse(_ response: String, for sessionId: String? = nil) {
        guard let index = agentIndex(for: sessionId) else {
            applyRuntimeResponse(response, toAgentAt: nil)
            return
        }
        applyRuntimeResponse(response, toAgentAt: index)
        agents[index].phase = .waitingForInput
        setTransientVoiceState(.responding)
        publishAgents()
    }

    func isClickySession(_ sessionId: String) -> Bool {
        sessionId.hasPrefix("clicky-agent-")
    }

    private func agentIndex(for sessionId: String?) -> Int? {
        if let sessionId {
            return agents.firstIndex { $0.sessionId == sessionId }
        }
        return agents.indices.last
    }

    private func setTransientVoiceState(_ state: ClickyVoiceState) {
        voiceState = state
        transientVoiceStateExpiresAt = Date().addingTimeInterval(2.5)
    }

    private func refreshRuntimeState() {
        selectedModel = UserDefaults.standard.string(forKey: Self.selectedModelKey) ?? Self.defaultSelectedModel
        workerBaseURL = UserDefaults.standard.string(forKey: Self.workerBaseURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isClickyCursorEnabled = UserDefaults.standard.object(forKey: Self.clickyCursorEnabledKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.clickyCursorEnabledKey)

        let permissionState = ClickyPermissionState(
            hasAccessibilityPermission: AXIsProcessTrusted(),
            hasScreenRecordingPermission: CGPreflightScreenCaptureAccess(),
            hasMicrophonePermission: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            hasScreenContentPermission: UserDefaults.standard.bool(forKey: Self.screenContentPermissionKey)
        )
        permissions = permissionState
        isCursorOverlayVisible = isClickyCursorEnabled && permissionState.grantedCount == 4

        if let transientVoiceStateExpiresAt, Date() >= transientVoiceStateExpiresAt {
            voiceState = .idle
            self.transientVoiceStateExpiresAt = nil
        }
    }

    private func publishAgents() {
        refreshRuntimeState()
        activeAgentCount = agents.filter { $0.phase.isActive || $0.phase.needsAttention }.count
        latestTranscript = agents.last?.lastUserMessage ?? latestTranscript
        latestResponse = agents.last?.lastAgentOutput ?? latestResponse

        for agent in agents {
            Task {
                await SessionStore.shared.upsertClickyAgentSession(
                    sessionId: agent.sessionId,
                    agentName: agent.name,
                    status: agent.phase,
                    lastUserMessage: agent.lastUserMessage,
                    lastAgentOutput: agent.lastAgentOutput,
                    chatItems: agent.chatItems
                )
            }
        }
    }

    private func syncCompanionReadinessOutput() {
        guard agents.indices.contains(0), agents[0].userMessages.isEmpty else { return }
        let message = runtimeReadinessMessage()
        if agents[0].agentOutputs.last != message {
            agents[0].agentOutputs = [message]
        }
    }

    private func responseForCurrentRuntime(message: String) -> String {
        if !hasConfiguredWorker {
            return runtimeReadinessMessage(
                prefix: "Clicky captured your message locally, but the worker URL is not configured."
            )
        }

        let pointer = cursorTargetStatusText
        let permissionSummary = permissions.missingPermissionNames.isEmpty
            ? "all Clicky permissions are granted"
            : "missing \(permissions.missingPermissionNames.joined(separator: ", "))"

        return [
            "Clicky runtime is ready to route this through \(workerStatusText)/chat.",
            "Model: \(selectedModel). Endpoints: \(workerEndpointSummary).",
            "Voice: \(voiceState.title). Cursor: \(cursorOverlayStatusText). Pointer: \(pointer). Permissions: \(permissionSummary).",
            "Worker calls remain behind the Clicky proxy; no API keys are stored in this app."
        ].joined(separator: " ")
    }

    private func runtimeReadinessMessage(prefix: String = "Clicky runtime is connected to the notch shell.") -> String {
        var parts = [prefix]

        if hasConfiguredWorker {
            parts.append("Worker: \(workerStatusText) with \(workerEndpointSummary).")
        } else {
            parts.append("Worker not configured; set the Clicky worker base URL to enable chat, TTS, and transcription-token requests.")
        }

        if permissions.missingPermissionNames.isEmpty {
            parts.append("Permissions: \(permissions.summary).")
        } else {
            parts.append("Permissions: \(permissions.summary); missing \(permissions.missingPermissionNames.joined(separator: ", ")).")
        }

        parts.append("Voice: \(voiceState.title). Cursor: \(cursorOverlayStatusText). Pointer: \(cursorTargetStatusText). Model: \(selectedModel).")
        return parts.joined(separator: " ")
    }

    private func applyRuntimeResponse(_ response: String, toAgentAt index: Int?) {
        let parseResult = Self.parsePointingCoordinates(from: response)
        latestResponse = parseResult.spokenText
        latestPointTarget = parseResult.pointTarget

        if let index, agents.indices.contains(index) {
            agents[index].agentOutputs.append(parseResult.spokenText)
            agents[index].phase = .waitingForInput
        }

        if parseResult.explicitNone {
            latestPointTarget = nil
        }
    }

    private static func parsePointingCoordinates(from responseText: String) -> PointingParseResult {
        let pattern = #"\[POINT:(?:none|(\d+)\s*,\s*(\d+)(?::([^\]:\s][^\]:]*?))?(?::screen(\d+))?)\]\s*$"#

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(
                in: responseText,
                range: NSRange(responseText.startIndex..., in: responseText)
              ),
              let tagRange = Range(match.range, in: responseText)
        else {
            return PointingParseResult(
                spokenText: responseText.trimmingCharacters(in: .whitespacesAndNewlines),
                pointTarget: nil,
                explicitNone: false
            )
        }

        let spokenText = String(responseText[..<tagRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let xNSRange = match.range(at: 1)
        let yNSRange = match.range(at: 2)
        guard xNSRange.location != NSNotFound,
              yNSRange.location != NSNotFound,
              let xRange = Range(xNSRange, in: responseText),
              let yRange = Range(yNSRange, in: responseText),
              let x = Double(responseText[xRange]),
              let y = Double(responseText[yRange])
        else {
            return PointingParseResult(spokenText: spokenText, pointTarget: nil, explicitNone: true)
        }

        var label: String?
        let labelNSRange = match.range(at: 3)
        if labelNSRange.location != NSNotFound, let labelRange = Range(labelNSRange, in: responseText) {
            label = String(responseText[labelRange]).trimmingCharacters(in: .whitespaces)
        }

        var screenNumber: Int?
        let screenNSRange = match.range(at: 4)
        if screenNSRange.location != NSNotFound, let screenRange = Range(screenNSRange, in: responseText) {
            screenNumber = Int(responseText[screenRange])
        }

        return PointingParseResult(
            spokenText: spokenText,
            pointTarget: ClickyPointTarget(x: x, y: y, label: label, screenNumber: screenNumber),
            explicitNone: false
        )
    }
}
