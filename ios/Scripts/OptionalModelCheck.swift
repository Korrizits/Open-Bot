import Foundation

@main enum OptionalModelCheck {
    static func main() async {
        do { try await run() } catch {
            // Never print signed redirect URLs from networking errors.
            print((error as? BotError)?.message ?? "Optional model check failed (\((error as NSError).code)).")
            exit(1)
        }
    }

    private static func log(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
    }

    private static func run() async throws {
        let directory = URL.temporaryDirectory.appending(path: "openbot-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let weights = OfflineWeights(directory: directory)
        try await weights.download(cellular: false) { update in
            switch update {
            case .receiving(let bytes):
                if (bytes / 1_000_000).isMultiple(of: 50) {
                    log("Received \(bytes / 1_000_000) MB")
                }
            case .verifying: log("Checking model digest and byte count")
            }
        }
        let reopened = OfflineWeights(directory: directory)
        let file = try await reopened.verifiedURL()
        guard reopened.installed else { throw BotError("Downloaded model not found.") }
        log("The optional download and independent verification on next launch passed.")
        let generation = Generation(
            instructions: "Give a one-word answer to the user's question.",
            messages: [.init(role: .user, text: "What is the capital of France?")],
            localModel: .qwen15)
        let answer = try await BundledModel.reply(generation, url: file) { _ in }
        guard answer.localizedCaseInsensitiveContains("Paris") else {
            throw BotError("The optional model did not give the expected answer.")
        }
        log("Qwen 2.5 1.5B generated the expected answer entirely on device.")
        try await reopened.remove()
        guard !reopened.installed else { throw BotError("Failed to remove test weights.") }
        log("Removal passed.")
    }
}
