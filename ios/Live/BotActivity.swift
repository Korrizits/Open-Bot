import ActivityKit
import AppIntents
import Foundation

// No message, transcription, bot name, account or provider information is
// exposed to the Lock Screen or passed to the widget process.
struct BotActivity: ActivityAttributes {
    enum Mode: String, Codable, Hashable {
        case dictation = "Dictation"
        case voice = "Voice chat"
        case reply = "Open Bot"
    }
    enum Phase: String, Codable, Hashable {
        case listening = "Listening"
        case ready = "Review dictation"
        case speaking = "Speaking"
        case thinking = "Thinking"
        case writing = "Writing"
        case paused = "Paused"
        case complete = "Finished"

        var symbol: String {
            switch self {
            case .listening: "waveform"
            case .ready: "mic.fill"
            case .speaking: "speaker.wave.2.fill"
            case .thinking: "ellipsis.bubble.fill"
            case .writing: "text.append"
            case .paused: "pause.fill"
            case .complete: "checkmark"
            }
        }
    }
    struct ContentState: Codable, Hashable {
        let phase: Phase
        let canSend: Bool
    }
    let token: String
    let mode: Mode
    let since: Date
    var link: URL? { URL(string: "openbot-live://session/" + token) }
}

struct EndBotActivity: LiveActivityIntent {
    static let title: LocalizedStringResource = "End Open Bot activity"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Session") var token: String

    init() {}
    init(_ value: String) { token = value }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
            ActivityHub.shared.perform(token: token, send: false)
        #endif
        return .result()
    }
}

struct SendBotDictation: LiveActivityIntent {
    static let title: LocalizedStringResource = "Send dictation on device"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Session") var token: String

    init() {}
    init(_ value: String) { token = value }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
            ActivityHub.shared.perform(token: token, send: true)
        #endif
        return .result()
    }
}
