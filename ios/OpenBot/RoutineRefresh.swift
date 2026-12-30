import BackgroundTasks
import UIKit

/// One optional iOS refresh request for the entire workspace. A delayed or
/// unavailable refresh leaves the existing foreground catch-up path intact.
@MainActor final class RoutineRefresh {
    private static let identifier = (Bundle.main.bundleIdentifier ?? "app.openbot") + ".routines"

    // Registration explicitly delivers on the main queue. Keep all BGTask
    // access there, including expiration callbacks from arbitrary queues.
    private struct Delivery: @unchecked Sendable {
        let task: BGTask
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            let delivery = Delivery(task: task)
            MainActor.assumeIsolated {
                RoutineRefresh(task: delivery.task).start()
            }
        }
    }

    static func schedule(_ workspace: Workspace) {
        guard let next = workspace.nextRoutineRefresh() else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        submit(next)
    }

    private static func submit(_ earliest: Date) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = earliest
        // Submitting the same identifier replaces its pending request. The
        // user may have disabled refresh, and reminders must still work.
        try? BGTaskScheduler.shared.submit(request)
    }

    private let task: BGTask
    private var finished = false
    private var run: RoutineRefreshRun?

    private init(task: BGTask) { self.task = task }

    private func start() {
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expire() }
        }
        // Complete file protection may prevent cold launch while locked.
        // Retry later without loading or overwriting the protected workspace.
        guard UIApplication.shared.isProtectedDataAvailable else {
            retry()
            return
        }
        do {
            let app = try LaunchCenter.shared.workspace()
            let started = try app.beginRoutineRefresh()
            run = started
            Self.schedule(app.state)
            guard let started else {
                finish(success: true)
                return
            }
            Task {
                await started.task?.value
                guard !finished else { return }
                let status = app.refreshStatus(started)
                app.flush()
                if status == .done || status == .failed {
                    ReplyBackground.notify(room: started.room, success: status == .done)
                }
                finish(success: status == .done)
            }
        } catch {
            retry()
        }
    }

    private func retry() {
        Self.submit(Date().addingTimeInterval(15 * 60))
        finish(success: false)
    }

    private func expire() {
        guard !finished else { return }
        if let run { LaunchCenter.shared.app?.expireRoutineRefresh(run) }
        finish(success: false)
    }

    private func finish(success: Bool) {
        guard !finished else { return }
        finished = true
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
    }
}
