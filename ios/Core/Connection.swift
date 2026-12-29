import Foundation

enum WireFormat: String, Codable, CaseIterable {
    case chat = "Chat Completions"
    case responses = "Responses"
    case messages = "Messages"
    case ollama = "Ollama"

    var suffix: String {
        switch self {
        case .chat: "chat/completions"
        case .messages: "messages"
        case .responses: "responses"
        case .ollama: "api/chat"
        }
    }
}

struct Connection: Identifiable, Equatable, Codable {
    var id = UUID()
    var name: String
    var format: WireFormat
    var base: String
    var model: String
    var streams = true
    var hasKey = false

    static let presets: [Connection] = [
        Connection(name: "CLIProxyAPI", format: .chat, base: "http://127.0.0.1:8317/v1", model: ""),
        Connection(name: "xAI", format: .chat, base: "https://api.x.ai/v1", model: ""),
        Connection(name: "OpenAI", format: .responses, base: "https://api.openai.com/v1", model: ""),
        Connection(name: "Anthropic", format: .messages, base: "https://api.anthropic.com/v1", model: ""),
        Connection(
            name: "Gemini", format: .chat, base: "https://generativelanguage.googleapis.com/v1beta/openai",
            model: ""),
        Connection(name: "OpenRouter", format: .chat, base: "https://openrouter.ai/api/v1", model: ""),
        Connection(name: "Ollama", format: .ollama, base: "", model: ""),
        Connection(name: "Custom", format: .chat, base: "", model: ""),
    ]

    var host: String {
        URL(string: base)?.host(percentEncoded: true) ?? "Unknown host"
    }

    func checked() throws -> Connection {
        var item = self
        item.name = try name.checked("a connection name", limit: 64)
        item.model = try model.checked("a model ID", limit: 300)
        guard !item.model.contains(where: \.isNewline), !item.name.contains(where: \.isNewline) else {
            throw BotError("Keep the name and model ID on one line.")
        }
        let value = try base.checked("a base URL", limit: 2048)
        guard !value.contains("\\"),
            let parts = URLComponents(string: value, encodingInvalidCharacters: false),
            let host = parts.host, !host.isEmpty,
            parts.scheme?.lowercased() == "https"
                || (parts.scheme?.lowercased() == "http"
                    && ["127.0.0.1", "localhost"].contains(host.lowercased())),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            !parts.path.components(separatedBy: "/").contains(".."),
            (1...65535).contains(parts.port ?? 443),
            let url = parts.url
        else {
            throw BotError(
                "Use HTTPS for other devices or HTTP on iPhone loopback. Remove credentials, query, and fragment."
            )
        }
        if url.scheme?.lowercased() == "http" {
            // Pin the explicit loopback exception to one address rather than
            // trusting name resolution or permitting cleartext LAN requests.
            var local = parts
            local.host = "127.0.0.1"
            guard let endpoint = local.url else { throw BotError("Invalid loopback URL.") }
            item.base = endpoint.absoluteString
        } else {
            item.base = url.absoluteString
        }
        while item.base.hasSuffix("/") { item.base.removeLast() }
        if item.base.hasSuffix("/" + format.suffix) { item.base.removeLast(format.suffix.count + 1) }
        if format == .ollama && item.base.hasSuffix("/api") { item.base.removeLast(4) }
        return item
    }

    static func checkedKey(_ raw: String) throws -> String {
        let key = raw.trimmed
        guard key.utf8.count < 8192, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw BotError("Check your API key for spaces or extra lines.")
        }
        return key
    }

    func request(key raw: String, generation: Generation) throws -> URLRequest {
        let item = try checked()
        let key = try Self.checkedKey(raw)
        guard let url = URL(string: item.base + "/" + format.suffix) else {
            throw BotError("Check your server URL.")
        }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if format == .messages {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        var messages = generation.messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        var payload: [String: Any] = ["model": item.model, "stream": streams]
        switch format {
        case .messages:
            payload["system"] = generation.instructions
            payload["max_tokens"] = 4096
            payload["messages"] = messages
        case .responses:
            payload["instructions"] = generation.instructions
            payload["input"] = messages
            payload["store"] = false
        case .ollama, .chat:
            messages.insert(["role": "system", "content": generation.instructions], at: 0)
            payload["messages"] = messages
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }
}

// Do not allow a redirect to carry an API key, private chat, or request body
// to another destination. All model requests originate at a user-chosen URL.
final class DirectSession: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func complete(_ connection: Connection, key: String, generation: Generation, update: Snapshot) async throws
        -> String
    {
        let request = try connection.request(key: key, generation: generation)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw BotError("Unexpected provider reply.") }
            guard (200...299).contains(http.statusCode) else { throw Self.failure(http.statusCode) }
            var decoder = StreamDecoder(contentType: http.mimeType, streaming: connection.streams)
            var lastPaint = ContinuousClock.now - .seconds(1)
            for try await byte in bytes {
                try Task.checkCancellation()
                if try decoder.push(byte), lastPaint.duration(to: .now) > .milliseconds(45) {
                    await update(decoder.text)
                    lastPaint = .now
                }
                if decoder.ended { break }
            }
            try Task.checkCancellation()
            return try decoder.finish()
        } catch let error as BotError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw BotError("Couldn’t reach \(connection.host). Check your network and server address.")
        }
    }

    static func failure(_ status: Int) -> BotError {
        let hint =
            switch status {
            case 300...399: "Redirect blocked. Enter the final HTTPS endpoint."
            case 401, 403: "Check the API key and model access."
            case 404: "Check the base URL and model ID."
            case 408, 504: "The provider timed out."
            case 429: "The provider is busy or the account reached its limit."
            default: "Check the model, API format and request size."
            }
        return BotError("Provider returned \(status). \(hint)")
    }
}
