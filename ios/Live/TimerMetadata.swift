import AlarmKit
import AppIntents
import Foundation

// Only the user's chosen alert label can appear on the Lock Screen. No room
// IDs, messages or model information are copied into the timer activity.
struct TimerMetadata: AlarmMetadata {
    let title: String
}

struct ControlBotTimer: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume an Open Bot timer"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer") var timer: String
    @Parameter(title: "Resume") var resume: Bool

    init() {}
    init(id: UUID, resume: Bool) {
        timer = id.uuidString
        self.resume = resume
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
            let manager = AlarmManager.shared
            if let id = UUID(uuidString: timer), let item = try manager.alarms.first(where: { $0.id == id }),
                item.schedule == nil
            {
                if resume && item.state == .paused {
                    try manager.resume(id: id)
                } else if !resume && item.state == .countdown {
                    try manager.pause(id: id)
                }
            }
        #endif
        return .result()
    }
}

struct CancelBotTimer: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel an Open Bot timer"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer") var timer: String

    init() {}
    init(id: UUID) { timer = id.uuidString }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
            let manager = AlarmManager.shared
            if let id = UUID(uuidString: timer), let item = try manager.alarms.first(where: { $0.id == id }),
                item.schedule == nil, item.state == .countdown || item.state == .paused
            {
                try manager.cancel(id: id)
            }
        #endif
        return .result()
    }
}
