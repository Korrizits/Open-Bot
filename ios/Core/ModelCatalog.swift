import Foundation

enum ModelCatalog {
    static let limit = 4 * 1024 * 1024
    static let tooLarge = BotError("The model list is too large. Enter an exact model ID instead.")

    static func identifiers(in data: Data, format: WireFormat) throws -> [String] {
        guard data.count <= limit else { throw tooLarge }
        let empty = BotError("No model IDs were found. Check the base URL or enter an ID manually.")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let records = json[(format == .ollama || format == .gemini) ? "models" : "data"] as? [Any]
        else { throw empty }
        var ids = Set<String>()
        for item in records {
            guard let record = item as? [String: Any] else { continue }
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
