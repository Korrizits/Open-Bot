import Foundation
import FoundationModels

struct Exchange: Equatable, Sendable {
    enum Role: String { case user, assistant }
    var role: Role
    var text: String
}

struct Generation: Equatable, Sendable {
    let instructions: String
    let messages: [Exchange]

    // Leave space for instructions, tokenization overhead and a useful reply.
    // Never silently truncate the current user message on a small local model.
    func localPrompt(historyBudget: Int = 7_000) throws -> String {
        guard let last = messages.last else { throw BotError("Enter a message first.") }
        let current = last.text
        guard current.count + instructions.count <= 10_000 else {
            throw BotError(
                "This is long for Apple Intelligence. Send a smaller excerpt or shorten the bot’s instructions."
            )
        }
        var budget = historyBudget - current.count - instructions.count
        var history: [String] = []
        for message in messages.dropLast().reversed() {
            let line = (message.role == .assistant ? "Assistant: " : "User: ") + message.text
            guard line.count < budget else { break }
            budget -= line.count + 2
            history.append(line)
        }
        if history.isEmpty { return current }
        return "Earlier conversation for context:\n" + history.reversed().joined(separator: "\n\n")
            + "\n\nCurrent message:\n" + current
    }
}

typealias Snapshot = @Sendable (String) async -> Void

protocol Inference: Sendable {
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String
}

struct ModelDriver: Inference {
    let secrets = SecretStore()
    private let device = OnDeviceModel()

    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        try Task.checkCancellation()
        if let model {
            let key = model.hasKey ? try secrets.read(model.id) : ""
            return try await DirectSession().complete(model, key: key, generation: generation, update: update)
        }
        return try await device.complete(generation, update: update)
    }
}

// Serialize access to the system model. Each turn owns its private session
// and cancellation never replays a partially generated answer.
private actor OnDeviceModel {
    private var busy = false
    func complete(_ generation: Generation, update: Snapshot) async throws -> String {
        while busy { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        if let unavailable = OnDeviceStatus.reason {
            throw BotError(unavailable + "\n\n" + OfflineTool.guide)
        }
        let prompt = try generation.localPrompt()
        let session = LanguageModelSession(
            model: SystemLanguageModel.default, instructions: generation.instructions)
        var answer = ""
        do {
            for try await snapshot in session.streamResponse(to: prompt) {
                try Task.checkCancellation()
                answer = snapshot.content
                if !answer.isEmpty { await update(answer) }
            }
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            throw BotError(
                "This message is too long for Apple Intelligence. Try a shorter excerpt or reset the conversation."
            )
        } catch LanguageModelSession.GenerationError.guardrailViolation, LanguageModelSession.GenerationError
            .refusal
        {
            throw BotError("Apple Intelligence declined this request.")
        } catch LanguageModelSession.GenerationError.unsupportedLanguageOrLocale {
            throw BotError("This language isn't supported by the on-device model.")
        } catch LanguageModelSession.GenerationError.rateLimited, LanguageModelSession.GenerationError
            .concurrentRequests
        {
            throw BotError("Apple Intelligence is busy. Give it a moment and try again.")
        } catch {
            try Task.checkCancellation()
            throw BotError(
                "The on-device model couldn’t finish. Check Apple Intelligence in Settings and try again.")
        }
        try Task.checkCancellation()
        guard !answer.trimmed.isEmpty else {
            throw BotError("Apple Intelligence returned no text. Try rephrasing.")
        }
        return answer
    }
}

enum OnDeviceStatus {
    static var reason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible):
            "On-device chat requires a device that supports Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            "Turn on Apple Intelligence in Settings to use on-device chat."
        case .unavailable(.modelNotReady):
            "The on-device model is downloading. Keep this device on Wi-Fi and power, then try again."
        case .unavailable:
            "Apple Intelligence is currently unavailable. Check your language and region in Settings."
        @unknown default: "Apple Intelligence is currently unavailable."
        }
    }
}
