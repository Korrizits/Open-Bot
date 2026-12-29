import Foundation

private actor Progress {
    private(set) var last: String?
    func record(_ value: String) { last = value }
}

@main struct OfflineModelCheck {
    static func main() async throws {
        guard Bundle.main.url(forResource: "qwen", withExtension: "gguf") != nil else {
            throw BotError("The test application has no bundled weights.")
        }
        let engine = ModelDriver()
        func prompt(_ text: String) -> Generation {
            Generation(
                instructions: "Answer briefly.", messages: [.init(role: .user, text: text)], localModel: .qwen)
        }
        let progress = Progress()
        let answer = try await engine.complete(
            prompt("What is the capital of France? Give just one word."), with: nil
        ) { await progress.record($0) }
        guard answer.lowercased().contains("paris"), await progress.last == answer else {
            throw BotError("Unexpected offline answer or missing final snapshot.")
        }
        print("Real Qwen generation and streaming passed.")
        let stop = Task {
            try await engine.complete(prompt("List the months of the year."), with: nil) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await stop.value
            throw BotError("An interrupted generation must not finish as a normal answer.")
        } catch is CancellationError {
            print("Cancellation on the first streamed token passed.")
        }
        do {
            _ = try await engine.complete(prompt(String(repeating: " test", count: 6000)), with: nil) { _ in }
            throw BotError("An oversized current message must not be truncated.")
        } catch let error as BotError where error.message.contains("too long for Qwen") {
            print("Context protection passed.")
        }
        let after = try await engine.complete(prompt("What is 7 plus 4? Reply in digits only."), with: nil) {
            _ in
        }
        guard after.contains("11") else { throw BotError("Unexpected reply after cancellation.") }
        print("The next private inference session answered correctly.")
    }
}
