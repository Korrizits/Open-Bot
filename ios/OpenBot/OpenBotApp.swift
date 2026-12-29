import SwiftUI
import UserNotifications

@main struct OpenBotApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("appearance") private var appearance = AppearanceChoice.system

    var body: some Scene {
        WindowGroup { AppScene().preferredColorScheme(appearance.scheme) }
    }
}

@MainActor final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        _ = ActivityHub.shared
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let room = response.notification.request.content.userInfo["room"] as? String,
            let routine = response.notification.request.content.userInfo["routine"] as? String,
            let id = UUID(uuidString: room), let reminder = UUID(uuidString: routine)
        else { return }
        await MainActor.run { LaunchCenter.shared.request = Launch(room: id, action: .routine(reminder)) }
    }
}

struct Launch: Equatable {
    enum Action: Equatable {
        case send(String)
        case routine(UUID)
        case dictate, talk, open
    }
    let id = UUID()
    var room: UUID?
    var action: Action
}

@MainActor @Observable final class LaunchCenter {
    static let shared = LaunchCenter()
    var request: Launch?
    var incoming: IncomingDocument?
    weak var app: Workshop?

    func receive(_ url: URL) {
        if let file = IncomingDocument(url) {
            incoming = file
        } else if let room = ActivityHub.shared.destination(url) {
            request = Launch(room: room, action: .open)
        }
    }
}

private struct AppScene: View {
    @State private var workshop: Workshop?
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let workshop {
                WorkspaceHome().environment(workshop)
                    .task(id: phase) {
                        guard phase == .active else { return }
                        await watchRoutines(workshop)
                    }
            } else if let issue {
                ContentUnavailableView {
                    Label("Workspace unavailable", systemImage: "lock")
                } description: {
                    Text(issue)
                } actions: {
                    Button("Try again", action: load).buttonStyle(.bordered)
                }
            } else {
                ProgressView("Opening workspace")
            }
        }
        .task { load() }
        .onOpenURL { url in
            LaunchCenter.shared.receive(url)
        }
        .onChange(of: phase) { _, next in
            if next == .active && workshop == nil { load() }
            if next == .background { workshop?.flush() }
        }
    }

    // No background service. Re-evaluate promptly after the user returns
    // to the app. Cadence is tied to the foreground scene, not the chat.
    private func watchRoutines(_ app: Workshop) async {
        while !Task.isCancelled && phase == .active {
            do {
                if let id = try app.runDueRoutine() {
                    ActivityHub.shared.followReply(app, room: id)
                }
            } catch {
                app.report(error)
                return
            }
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
        }
    }

    private func load() {
        guard workshop == nil else { return }
        do {
            #if DEBUG && targetEnvironment(simulator)
                let app = try SimulatorChecks.workspace() ?? Workshop()
            #else
                let app = try Workshop()
            #endif
            app.modelFiles.recover(keeping: app.state.importedModels)
            LaunchCenter.shared.app = app
            workshop = app
            issue = nil
        } catch {
            issue =
                (error as? BotError)?.message
                ?? "Unlock your iPhone and try again. Open Bot won’t replace unreadable data."
        }
    }
}
