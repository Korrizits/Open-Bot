import ActivityKit
import Foundation

@MainActor final class ActivityHub {
    static let shared = ActivityHub()
    private var live: Activity<BotActivity>?
    private var handler: ((Bool) -> Void)?
    private var latest: BotActivity.ContentState?
    private var room: UUID?

    private init() {
        // A killed process no longer owns a voice session or a generation.
        // End any orphan from an earlier launch without resending a message.
        for old in Activity<BotActivity>.activities {
            let token = old.attributes.token
            Task { await Self.refresh(token, state: nil) }
        }
    }

    @discardableResult
    func begin(_ mode: BotActivity.Mode, room: UUID, phase: BotActivity.Phase, action: @escaping (Bool) -> Void)
        -> String?
    {
        guard UserDefaults.standard.object(forKey: "showActivities") as? Bool != false,
            ActivityAuthorizationInfo().areActivitiesEnabled
        else { return nil }
        if mode == .reply && live?.attributes.mode != .reply && live != nil { return nil }
        end()
        let token = UUID().uuidString
        let attributes = BotActivity(token: token, mode: mode, since: Date())
        let state = BotActivity.ContentState(phase: phase, canSend: false)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
        do {
            live = try Activity.request(attributes: attributes, content: content, pushType: nil)
            self.room = room
            latest = state
            handler = action
            if mode == .dictation {
                Task { await Self.observeDictation(token) }
            }
            return token
        } catch {
            // The system may refuse Live Activities. The conversation remains functional.
            return nil
        }
    }

    // The Lock Screen receives a single-use session identifier. Even a valid
    // link can only navigate. It cannot submit a prompt or start recording.
    func destination(_ url: URL) -> UUID? {
        guard let live, url.absoluteString == live.attributes.link?.absoluteString else { return nil }
        return room
    }

    func showsDictation(_ key: String?) -> Bool {
        guard let live, live.attributes.mode == .dictation, live.attributes.token == key else { return false }
        return live.activityState == .active
    }

    func update(_ token: String?, phase: BotActivity.Phase, canSend: Bool = false) {
        guard let live, live.attributes.token == token else { return }
        let state = BotActivity.ContentState(phase: phase, canSend: canSend)
        guard state != latest else { return }
        latest = state
        let key = live.attributes.token
        Task { await Self.refresh(key, state: state) }
    }

    func finish(_ token: String?) {
        guard let token, live?.attributes.token == token else { return }
        end()
    }

    func perform(token: String, send: Bool) {
        guard let live, live.attributes.token == token else { return }
        if send && (live.attributes.mode != .dictation || latest?.canSend != true) { return }
        let action = handler
        end()
        action?(send)
    }

    // Keep ActivityKit references on the executor that consumes them.
    private nonisolated static func refresh(_ key: String, state: BotActivity.ContentState?) async {
        guard let activity = Activity<BotActivity>.activities.first(where: { $0.attributes.token == key })
        else { return }
        if let state {
            await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(600)))
        } else {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func observeDictation(_ key: String) async {
        guard let activity = Activity<BotActivity>.activities.first(where: { $0.attributes.token == key })
        else { return }
        for await state in activity.activityStateUpdates {
            if state == .dismissed || state == .ended {
                await MainActor.run { shared.perform(token: key, send: false) }
                return
            }
        }
    }

    func cancelCurrentVoice() {
        guard let token = live?.attributes.token, live?.attributes.mode != .reply else { return }
        perform(token: token, send: false)
    }

    func followReply(_ app: Workshop, room: UUID) {
        guard let operation = app.operation(room) else { return }
        ReplyBackground.follow(app, room: room)
        let token = begin(.reply, room: room, phase: .thinking) { [weak app] _ in app?.stop(room) }
        Task {
            await operation.value
            finish(token)
        }
    }

    private func end() {
        guard let live else { return }
        self.live = nil
        room = nil
        handler = nil
        latest = nil
        let key = live.attributes.token
        Task { await Self.refresh(key, state: nil) }
    }
}
