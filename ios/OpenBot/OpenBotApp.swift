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
        RoutineRefresh.register()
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
        let info = response.notification.request.content.userInfo
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let room = info["room"] as? String, let id = UUID(uuidString: room)
        else { return }
        let action: Launch.Action
        if let routine = info["routine"] {
            guard let raw = routine as? String, let reminder = UUID(uuidString: raw) else { return }
            action = .routine(reminder)
        } else {
            action = .open
        }
        await MainActor.run { LaunchCenter.shared.request = Launch(room: id, action: action) }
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
    private(set) var app: Workshop?

    // A refresh may launch the process before SwiftUI creates a scene.
    // Both paths must edit the same live workspace.
    func workspace() throws -> Workshop {
        if let app { return app }
        #if DEBUG && targetEnvironment(simulator)
            let loaded = try SimulatorChecks.workspace() ?? Workshop()
        #else
            let loaded = try Workshop()
        #endif
        loaded.modelFiles.recover(keeping: loaded.state.importedModels)
        app = loaded
        return loaded
    }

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
            if next == .background, let workshop {
                workshop.flush()
                RoutineRefresh.schedule(workshop.state)
            }
        }
    }

    // Catch up when iOS delays or skips a background refresh.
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
            workshop = try LaunchCenter.shared.workspace()
            issue = nil
        } catch {
            issue =
                (error as? BotError)?.message
                ?? "Unlock your iPhone and try again. Open Bot won’t replace unreadable data."
        }
    }
}
