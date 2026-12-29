import Foundation

// A system model may report that it is ready while the asset service is
// stalled. Only the wait for the first nonempty snapshot has a deadline.
// Once the answer starts we never change models, however long it takes.
enum LocalResponse {
    struct StartupTimeout: Error {}
    typealias Emit = @Sendable (String) -> Void
    typealias Producer = @Sendable (@escaping Emit) async throws -> Void

    static func snapshots(startWithin limit: Duration, produce: @escaping Producer)
        -> AsyncThrowingStream<String, Error>
    {
        let (stream, continuation) = AsyncThrowingStream.makeStream(
            of: String.self, throwing: Error.self, bufferingPolicy: .bufferingNewest(1))
        let timer = Task {
            do {
                try await Task.sleep(for: limit)
                try Task.checkCancellation()
                continuation.finish(throwing: StartupTimeout())
            } catch {}
        }
        let producing = Task {
            do {
                try Task.checkCancellation()
                try await produce { text in
                    guard !text.isEmpty else { return }
                    timer.cancel()
                    continuation.yield(text)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            timer.cancel()
            producing.cancel()
        }
        return stream
    }
}
