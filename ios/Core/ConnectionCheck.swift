import Foundation

/// A diagnostic never constructs a Turn. No history, memories, names, files,
/// location, tool results, draft or web excerpts can enter this generation.
struct ConnectionCheck: Sendable, Equatable {
    static let instruction = "This is a connection test."
    static let message = "Reply with OK."
    static let request = Generation(
        instructions: instruction, messages: [.init(role: .user, text: message)])

    let elapsed: Duration
    let responseLength: Int
}

extension Workshop {
    func checkConnection(_ connection: Connection, approved: Bool) async throws -> ConnectionCheck {
        guard approved else { throw BotError("Review the test request before sending.") }
        try Task.checkCancellation()
        let changed = BotError("The connection changed. Open it again to run a new test.")
        guard state.model(connection.id) == connection else { throw changed }
        let route = try connection.checked()
        let clock = ContinuousClock()
        let start = clock.now
        let answer = try await engine.complete(ConnectionCheck.request, with: route) { _ in }
        try Task.checkCancellation()
        guard state.model(connection.id) == connection else { throw changed }
        let count = answer.trimmed.count
        guard count > 0 else { throw BotError("The provider returned an empty reply. Check the model ID.") }
        return ConnectionCheck(elapsed: start.duration(to: clock.now), responseLength: count)
    }

    /// Renaming or selecting another model cannot repoint an existing secret
    /// at a different provider. Endpoint changes require a new connection.
    @discardableResult
    func configure(_ current: Connection, name: String, model: String, streaming: Bool) throws -> Connection {
        guard let index = state.models.firstIndex(of: current) else {
            throw BotError("The connection changed. Open its settings again.")
        }
        guard !active.values.contains(where: { $0.models.contains(current.id) }) else {
            throw BotError("Wait for this connection to finish replying or stop its active tasks.")
        }
        if current.gateway == .chatGPT && current.model != model {
            throw BotError("Choose an eligible model from Connect GPT.")
        }
        var updated = current
        updated.name = name
        updated.model = model
        updated.streams = streaming
        updated = try updated.checked()
        guard updated.base == current.base, updated.format == current.format else {
            throw BotError("To change the endpoint, create a new connection.")
        }
        guard !state.models.contains(where: { $0.id != current.id && $0.name.key == updated.name.key }),
            !state.importedModels.contains(where: { $0.name.key == updated.name.key })
        else {
            throw BotError("Choose a different connection name.")
        }
        try change { $0.models[index] = updated }
        return updated
    }
}
