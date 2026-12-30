import Foundation

enum ModelCatalog {
    static let limit = 4 * 1024 * 1024
    static let tooLarge = BotError("The model list is too large. Enter an exact model ID instead.")

    /// Prefer explicit capabilities over guessing from model names. Generic
    /// OpenAI-compatible servers still get their full list of IDs.
    private static func supportsChat(_ record: [String: Any], provider: PhoneProvider?) -> Bool {
        switch provider {
        case .vercel:
            guard record["type"] as? String == "language" else { return false }
            if let modes = record["modalities"] as? [String: [String]] {
                for key in ["input", "output"] {
                    if let channels = modes[key], !channels.contains("text") { return false }
                }
            }
        case .deepInfra:
            if let metadata = record["metadata"] as? [String: Any], let tags = metadata["tags"] as? [String] {
                if tags.contains("chat") { return true }
                let unsupported = Set(["embed", "tts", "stt", "video-gen", "image-gen", "rerank"])
                if !unsupported.isDisjoint(with: tags) { return false }
            }
        case .nvidia:
            if let endpoints = record["supported_endpoints"] as? [String], !endpoints.isEmpty {
                return endpoints.contains("/v1/chat/completions") || endpoints.contains("/chat/completions")
            }
        case .openRouter, .huggingFace:
            if let details = record["architecture"] as? [String: Any],
                let modes = details["output_modalities"] as? [String]
            {
                return modes.contains("text")
            }
        case .ollama:
            if let caps = record["capabilities"] as? [String], !caps.isEmpty {
                return caps.contains("completion") || caps.contains("chat")
            }
        default: break
        }
        return true
    }

    static func identifiers(in data: Data, format: WireFormat, provider: PhoneProvider? = nil) throws
        -> [String]
    {
        guard data.count <= limit else { throw tooLarge }
        let empty = BotError("No model IDs were found. Check the base URL or enter an ID manually.")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let records = json[(format == .ollama || format == .gemini) ? "models" : "data"] as? [Any]
        else { throw empty }
        var ids = Set<String>()
        for item in records {
            guard let record = item as? [String: Any], supportsChat(record, provider: provider) else {
                continue
            }
            let raw: Any?
            if format == .gemini {
                if let methods = record["supportedGenerationMethods"] as? [String],
                    !methods.contains("generateContent")
                {
                    continue
                }
                guard let full = record["name"] as? String, full.hasPrefix("models/") else { continue }
                let path = String(full.dropFirst("models/".count))
                guard !path.contains("/") else { continue }
                raw = path
            } else {
                raw = format == .ollama ? record["model"] ?? record["name"] : record["id"]
            }
            guard let value = raw as? String, !value.isEmpty, value.count <= 300,
                value == value.trimmed,
                !value.unicodeScalars.contains(where: {
                    $0.properties.isBidiControl || $0.properties.generalCategory == .control
                }),
                !value.contains(where: \.isNewline)
            else { continue }
            ids.insert(value)
            guard ids.count <= 4096 else { throw tooLarge }
        }
        guard !ids.isEmpty else { throw empty }
        return ids.sorted()
    }
}
