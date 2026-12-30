import SwiftUI
import UIKit
import UserNotifications

/// One finite iOS background assertion per operation, even when several rooms
/// share a bot exchange. Expiration can never interrupt a replacement reply.
@MainActor final class ReplyBackground {
    private static var following = Set<UUID>()
    private var assertion = UIBackgroundTaskIdentifier.invalid

    static func follow(_ app: Workshop, room: UUID) {
        guard let work = app.active[room], following.insert(work.token).inserted else { return }
        let lease = ReplyBackground()
        lease.assertion = UIApplication.shared.beginBackgroundTask(withName: "Open Bot reply") {
            [weak app, weak lease] in
            guard let lease, lease.assertion != .invalid else { return }
            if app?.active[room]?.token == work.token {
                app?.stop(room)
                notify(room: room, success: false)
            }
            lease.end()
        }
        Task {
            defer {
                following.remove(work.token)
                lease.end()
            }
            await work.task.value
            guard !work.task.isCancelled, !app.running(room), let chat = app.room(room),
                let last = chat.posts.last(where: { $0.threadID == work.threadID && $0.role == .bot })
            else { return }
            app.flush()
            notify(room: room, success: last.status == .done)
        }
    }

    private func end() {
        guard assertion != .invalid else { return }
        let id = assertion
        assertion = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    static func notify(room: UUID, success: Bool) {
        guard UIApplication.shared.applicationState == .background,
            UserDefaults.standard.object(forKey: key(room)) as? Bool != false
        else { return }
        let content = UNMutableNotificationContent()
        content.title = "Open Bot"
        content.body = success ? "A reply is ready." : "A task needs your attention."
        content.sound = .default
        content.threadIdentifier = room.uuidString
        content.userInfo = ["room": room.uuidString]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: key(room), content: content, trigger: nil),
            withCompletionHandler: nil)
    }

    static func key(_ room: UUID) -> String { "replyAlerts." + room.uuidString }
}

struct ReplyAlerts: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @AppStorage private var enabled: Bool
    @State private var permission: UNAuthorizationStatus?

    init(room: UUID) {
        _enabled = AppStorage(wrappedValue: true, ReplyBackground.key(room))
    }

    var body: some View {
        Section {
            if permission == .denied {
                Button("Enable notifications in Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            } else {
                Toggle("Notifications", isOn: Binding(
                    get: { enabled && permission != nil && permission != .notDetermined },
                    set: { value in
                        enabled = value
                        if value && permission == .notDetermined {
                            Task {
                                let center = UNUserNotificationCenter.current()
                                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                                permission = await center.notificationSettings().authorizationStatus
                            }
                        }
                    }))
                    .disabled(permission == nil)
                    .accessibilityIdentifier("profile.replyAlerts")
            }
        } footer: {
            Text("Get notified when work finishes or needs attention while Open Bot is in the background. Message text stays private.")
        }
        .task(id: phase) {
            if phase == .active {
                permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            }
        }
    }
}
