import Foundation
import Observation

/// An approved turn may wait on another active bot. Nothing is sent until
/// both sides are available and revalidated. No message body, provider key
/// or authorization to resume work is serialized with the workspace.
@MainActor @Observable final class BotMailbox {
    struct Pending: Identifiable, Equatable {
        let id: UUID
        let chat: UUID
        let sender: BotIdentity
        let recipient: BotIdentity
        let thread: UUID?
        var required: [UUID] { [sender.id, recipient.id] }
    }

    private(set) var waiting: [Pending] = []
    @ObservationIgnored private var suspended: [UUID: CheckedContinuation<Void, Error>] = [:]

    func acquire(_ request: Pending, in app: Workshop) async throws {
        try Task.checkCancellation()
        guard app.active[request.chat]?.token == request.id else { throw CancellationError() }
        if reserve(request, in: app) { return }
        guard waiting.count < 32 else { throw BotError("Finish a queued request before starting another.") }
        // Each record corresponds to exactly one suspended task. A reverse
        // request must not cause two (or more) bots to wait on each other.
        guard !cycle(adding: request, in: app) else {
            throw BotError("These bots are already waiting for one another. Finish the earlier request first.")
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled, suspended[request.id] == nil else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                suspended[request.id] = continuation
                waiting.append(request)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(token: request.id) }
        }
        try Task.checkCancellation()
    }

    private func reserve(_ request: Pending, in app: Workshop) -> Bool {
        guard var work = app.active[request.chat], work.token == request.id,
            !work.task.isCancelled,
            request.required.allSatisfy({ app.active[$0] == nil || app.active[$0]?.token == request.id })
        else { return false }
        for id in request.required {
            if !work.rooms.contains(id) { work.rooms.append(id) }
            if !work.speakers.contains(id) { work.speakers.append(id) }
        }
        for id in work.rooms { app.active[id] = work }
        return true
    }

    private func cycle(adding request: Pending, in app: Workshop) -> Bool {
        var seen = Set<UUID>()
        var stack = [request]
        while let item = stack.popLast() {
            guard seen.insert(item.id).inserted else { continue }
            for id in item.required {
                guard let dependency = app.active[id]?.token, dependency != item.id else { continue }
                if dependency == request.id { return true }
                if let next = waiting.first(where: { $0.id == dependency }) { stack.append(next) }
            }
        }
        return false
    }

    func released(_ token: UUID, in app: Workshop) {
        cancel(token: token)
        guard !waiting.isEmpty else { return }
        // A redirect releases one task and registers the next in a single
        // main-actor turn. Deliver only after that replacement is complete.
        Task { @MainActor [weak app, weak self] in
            guard let app, let self else { return }
            self.drain(in: app)
        }
    }

    private func drain(in app: Workshop) {
        for item in waiting {
            guard let owner = app.active[item.chat], owner.token == item.id, !owner.task.isCancelled else {
                cancel(token: item.id)
                continue
            }
            if reserve(item, in: app) {
                waiting.removeAll { $0.id == item.id }
                suspended.removeValue(forKey: item.id)?.resume()
            } else if cycle(adding: item, in: app) {
                waiting.removeAll { $0.id == item.id }
                suspended.removeValue(forKey: item.id)?.resume(
                    throwing: BotError("These bots are already waiting for one another."))
            }
        }
    }

    private func cancel(token: UUID) {
        guard let continuation = suspended.removeValue(forKey: token) else { return }
        waiting.removeAll { $0.id == token }
        continuation.resume(throwing: CancellationError())
    }

    func stop(_ item: Pending, in app: Workshop) {
        guard waiting.contains(item), app.active[item.chat]?.token == item.id else { return }
        app.stop(item.chat)
    }

    func stopRequests(involving id: UUID, in app: Workshop) {
        for item in waiting where item.required.contains(id) { stop(item, in: app) }
    }
}
