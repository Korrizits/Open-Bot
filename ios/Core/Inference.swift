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
    var localModel: LocalModel = .automatic
    // Navigation uses a small integer vocabulary. Zero always means stop.
    // Only local inference can inspect the page and choose a destination.
    var choiceLimit: Int?
    // Transient copies for one approved model call. Never stored as history.
    var photos: [MessagePhoto] = []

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
    private let device: OnDeviceModel

    init(modelFiles: ModelFileStore = .shared) {
        device = OnDeviceModel(modelFiles: modelFiles)
    }

    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        try Task.checkCancellation()
        guard generation.photos.isEmpty || (model != nil && generation.choiceLimit == nil) else {
            throw BotError("Choose a connected vision model before sending photos.")
        }
        if let model {
            if case .imported = generation.localModel {
                throw BotError("Choose a local model or a provider before sending.")
            }
            guard generation.choiceLimit == nil else {
                throw BotError("Link selection must use an on-device model.")
            }
            let model = try model.checked()
            let key: String
            if let account = model.accountID, model.gateway == .chatGPT {
                key = try await ChatGPTAccounts.shared.access(account)
            } else {
                key = model.hasKey ? try secrets.read(model.keySlot) : ""
            }
            try Task.checkCancellation()
            return try await DirectSession().complete(model, key: key, generation: generation, update: update)
        }
        return try await device.complete(generation, update: update)
    }
}

// Serialize access to the on-device models. Each turn owns its private session
// and cancellation never replays a partially generated answer.
private actor OnDeviceModel {
    private let modelFiles: ModelFileStore
    init(modelFiles: ModelFileStore) { self.modelFiles = modelFiles }

    private var busy = false
    private var unavailableUntil: ContinuousClock.Instant?

    private func weights(_ generation: Generation, update: Snapshot) async throws -> String {
        #if canImport(llama)
            let file: URL?
            if case .imported(let selected) = generation.localModel {
                file = try await modelFiles.verifiedURL(for: selected)
            } else if generation.localModel == .qwen15 {
                file = try await OfflineWeights.shared.verifiedURL()
            } else {
                file = Bundle.main.url(forResource: "qwen", withExtension: "gguf")
            }
            return try await BundledModel.reply(generation, url: file, update: update)
        #else
            if case .imported = generation.localModel {
                throw BotError("Local model files need the native runtime.")
            }
            // The protocol-only Swift package has no embedded app resources.
            throw BotError("Qwen is included in the iPhone app. " + OfflineTool.guide)
        #endif
    }

    func complete(_ generation: Generation, update: Snapshot) async throws -> String {
        while busy { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        switch generation.localModel {
        case .qwen, .qwen15, .imported:
            return try await weights(generation, update: update)
        case .automatic, .apple: break
        }
        let automatic = generation.localModel == .automatic
        if automatic, let until = unavailableUntil, ContinuousClock.now < until {
            return try await weights(generation, update: update)
        }
        if let unavailable = OnDeviceStatus.reason {
            if automatic { return try await weights(generation, update: update) }
            throw BotError(unavailable + "\n\n" + OfflineTool.guide)
        }
        let prompt = try generation.localPrompt()
        var answer = ""
        for attempt in 0...1 {
            let snapshots = LocalResponse.snapshots(startWithin: .seconds(automatic ? 20 : 100)) { emit in
                let session = LanguageModelSession(
                    model: SystemLanguageModel.default, instructions: generation.instructions)
                let options = GenerationOptions(maximumResponseTokens: generation.choiceLimit == nil ? nil : 8)
                for try await snapshot in session.streamResponse(to: prompt, options: options) {
                    try Task.checkCancellation()
                    emit(snapshot.content)
                }
            }
            do {
                for try await text in snapshots {
                    try Task.checkCancellation()
                    answer = text
                    await update(text)
                }
                break
            } catch is LocalResponse.StartupTimeout {
                try Task.checkCancellation()
                if automatic && answer.isEmpty {
                    unavailableUntil = ContinuousClock.now.advanced(by: .seconds(60))
                    return try await weights(generation, update: update)
                }
                throw BotError(
                    "Apple Intelligence took too long to start. Try again, or choose Qwen 2.5 in this bot’s profile."
                )
            } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                throw BotError(
                    "This message is too long for Apple Intelligence. Try a shorter excerpt or reset the conversation."
                )
            } catch LanguageModelSession.GenerationError.guardrailViolation, LanguageModelSession
                .GenerationError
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
                if OnDeviceStatus.missingAssets(error) {
                    // An enabled system model can temporarily lose access to
                    // its asset catalog. Never restart a partially emitted
                    // reply or reroute a failed request to another provider.
                    if automatic && answer.isEmpty {
                        // Avoid another catalog timeout on every follow-up.
                        // Explicit Apple choices always retry Apple directly.
                        unavailableUntil = ContinuousClock.now.advanced(by: .seconds(60))
                        return try await weights(generation, update: update)
                    }
                    if attempt == 0 && answer.isEmpty {
                        try await Task.sleep(for: .seconds(1))
                        continue
                    }
                    throw BotError(OnDeviceStatus.assetMessage)
                }
                throw BotError(
                    "The on-device model couldn’t finish. Check Apple Intelligence in Settings and try again.")
            }
        }
        try Task.checkCancellation()
        guard !answer.trimmed.isEmpty else {
            throw BotError("Apple Intelligence returned no text. Try rephrasing.")
        }
        unavailableUntil = nil
        return answer
    }
}

enum OnDeviceStatus {
    static let assetMessage =
        "Apple Intelligence couldn’t load its on-device model. Check Apple Intelligence & Siri in Settings, then try again. Notes, summaries and word counts still work from + → Offline tools."

    // On iOS 26 a missing model catalog can be wrapped in an NSError even
    // when the availability check has already returned .available.
    static func missingAssets(_ error: Error, depth: Int = 0) -> Bool {
        guard depth < 5 else { return false }
        if let generation = error as? LanguageModelSession.GenerationError, case .assetsUnavailable = generation
        {
            return true
        }
        let cause = error as NSError
        if cause.domain == "com.apple.UnifiedAssetFramework" && cause.code == 5000 { return true }
        // iOS 26.0 Simulator wraps the catalog failure in this NSError
        // and drops the asset-framework child before handing it to Swift.
        if cause.domain == "ModelManagerServices.ModelManagerError" && cause.code == 1026 { return true }
        if let inner = cause.userInfo[NSUnderlyingErrorKey] as? NSError,
            missingAssets(inner, depth: depth + 1)
        {
            return true
        }
        if let group = cause.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] {
            return group.contains { missingAssets($0, depth: depth + 1) }
        }
        return false
    }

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
