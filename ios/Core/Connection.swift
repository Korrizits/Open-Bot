import Foundation

enum WireFormat: String, Codable, CaseIterable {
    case chat = "Chat Completions"
    case responses = "Responses"
    case messages = "Messages"
    case ollama = "Ollama"
    case gemini = "Gemini"

    var suffix: String {
        switch self {
        case .chat: "chat/completions"
        case .messages: "messages"
        case .responses: "responses"
        case .ollama: "api/chat"
        case .gemini: "models"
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
    var gateway: EmbeddedGateway?
    var accountID: UUID?
    var provider: PhoneProvider?
    var location: String?
    // A missing revision keeps existing Keychain entries usable after upgrade.
    var keyRevision: UUID?
    var keyExpiration: Date?
    var keySlot: KeySlot { KeySlot(model: id, version: keyRevision) }

    static func embedded(_ gateway: EmbeddedGateway, model: String, name: String, account: UUID? = nil) -> Self
    {
        Connection(
            name: name, format: .responses, base: EmbeddedGateway.provider, model: model,
            hasKey: gateway == .openAIKey, gateway: gateway, accountID: account)
    }

    private func checkRoute() throws {
        guard keyExpiration == nil || provider == .huggingFace,
            keyRevision == nil || (hasKey && gateway != .chatGPT)
        else {
            throw BotError("Reconnect this model with an eligible credential.")
        }
        if let provider {
            guard gateway == nil, accountID == nil, provider.endpoint(location: location) == base,
                provider.format == format
            else {
                throw BotError("This provider’s endpoint changed. Add a new connection instead.")
            }
        }
        guard let gateway else {
            if accountID != nil { throw BotError("Invalid model account. Reconnect your model.") }
            return
        }
        guard base == EmbeddedGateway.provider, format == .responses, streams,
            (gateway == .chatGPT) == (accountID != nil), (gateway == .openAIKey) == hasKey
        else { throw BotError("This connection requires a direct, authenticated OpenAI request.") }
    }

    // An external listener is an advanced opt-in. The built-in translator
    // doesn't need a local HTTP server and has no default network address.
    static let externalProxy = Connection(
        name: "External CLIProxyAPI", format: .chat,
        base: "http://127.0.0.1:8317/v1", model: "")
    static let presets: [Connection] = [
        Connection(name: "Custom", format: .chat, base: "", model: ""),
        Connection(name: "xAI", format: .chat, base: "https://api.x.ai/v1", model: ""),
        Connection(name: "OpenAI", format: .responses, base: "https://api.openai.com/v1", model: ""),
        Connection(name: "Anthropic", format: .messages, base: "https://api.anthropic.com/v1", model: ""),
        Connection(
            name: "Gemini", format: .chat, base: "https://generativelanguage.googleapis.com/v1beta/openai",
            model: ""),
        Connection(name: "OpenRouter", format: .chat, base: "https://openrouter.ai/api/v1", model: ""),
        Connection(name: "Ollama", format: .ollama, base: "", model: ""),
        externalProxy,
    ]

    var host: String {
        URL(string: base)?.host(percentEncoded: true) ?? "Unknown host"
    }

    func checked() throws -> Connection {
        try checkRoute()
        var item = self
        item.name = try name.checked("a connection name", limit: 64)
        item.model = try model.checked("a model ID", limit: 300)
        guard !item.model.contains(where: \.isNewline), !item.name.contains(where: \.isNewline) else {
            throw BotError("Keep the name and model ID on one line.")
        }
        item.base = try normalizedBase()
        if format == .gemini {
            if item.model.hasPrefix("models/") { item.model.removeFirst("models/".count) }
            guard item.model.first?.isLetter == true,
                item.model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) })
            else { throw BotError("Enter a Google model ID without URL parameters or a version path.") }
        }
        return item
    }

    private func normalizedBase() throws -> String {
        var endpoint: String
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
            guard let loopback = local.url else { throw BotError("Invalid loopback URL.") }
            endpoint = loopback.absoluteString
        } else {
            endpoint = url.absoluteString
        }
        while endpoint.hasSuffix("/") { endpoint.removeLast() }
        if endpoint.hasSuffix("/" + format.suffix) { endpoint.removeLast(format.suffix.count + 1) }
        if format == .ollama && endpoint.hasSuffix("/api") { endpoint.removeLast(4) }
        return endpoint
    }

    static func checkedKey(_ raw: String) throws -> String {
        let key = raw.trimmed
        guard key.utf8.count < 8192, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw BotError("Check your API key for spaces or extra lines.")
        }
        return key
    }

    private func authenticated(_ url: URL, key raw: String, timeout: TimeInterval) throws -> URLRequest {
        if let keyExpiration, keyExpiration <= Date() {
            throw BotError("This sign-in expired. Open the saved connection and sign in again.")
        }
        let key = try Self.checkedKey(raw)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        if provider != nil && key.isEmpty {
            throw BotError("Enter an API key for \(provider?.rawValue ?? name).")
        }
        if provider == .azure {
            request.setValue(key, forHTTPHeaderField: "api-key")
        } else if format == .gemini {
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        } else if format == .messages {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // The user can ask for model IDs before selecting or saving a model.
    // This GET has no access to conversations, bot prompts, or draft text.
    func catalogRequest(key: String) throws -> URLRequest {
        try checkRoute()
        if gateway == .chatGPT { throw BotError("Use your ChatGPT account to choose a model.") }
        if provider?.catalog == false { throw BotError("Enter a model ID from your provider’s console.") }
        let suffix = format == .ollama ? "api/tags" : "models"
        guard let url = URL(string: try normalizedBase() + "/" + suffix) else {
            throw BotError("Check your server URL.")
        }
        // Public listings never need a credential, even when a key has
        // already been entered in the editor.
        var request =
            provider?.publicCatalog == true
            ? URLRequest(url: url, timeoutInterval: 25)
            : try authenticated(url, key: key, timeout: 25)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func request(key raw: String, generation: Generation) throws -> URLRequest {
        var request = try textRequest(key: raw, generation: generation)
        if !generation.photos.isEmpty {
            guard generation.messages.last?.role == .user, generation.choiceLimit == nil else {
                throw BotError("Attach photos to your current message.")
            }
            request.httpBody = try PhotoPayload.adding(generation.photos, to: request.httpBody, format: format)
        }
        return request
    }

    private func textRequest(key raw: String, generation: Generation) throws -> URLRequest {
        let item = try checked()
        let endpoint: String
        if format == .gemini {
            let method = streams ? "streamGenerateContent?alt=sse" : "generateContent"
            endpoint = item.base + "/models/" + item.model + ":" + method
        } else {
            endpoint = item.base + "/" + format.suffix
        }
        guard let url = URL(string: endpoint) else {
            throw BotError("Check your server URL.")
        }
        var request = try authenticated(url, key: raw, timeout: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var messages = generation.messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        if gateway != nil {
            guard !raw.trimmed.isEmpty else { throw ChatGPTAPI.signInAgain }
            messages.insert(["role": "system", "content": generation.instructions], at: 0)
            request.httpBody = try EmbeddedProxy.request(model: item.model, messages: messages)
            return request
        }
        #if canImport(OpenBotProxy)
            // Include custom endpoints in the exact same on-device translation
            // path as built-in providers. Only URLSession sees the credentials.
            messages.insert(["role": "system", "content": generation.instructions], at: 0)
            request.httpBody = try EmbeddedProxy.adapt(
                format: format, model: item.model, messages: messages, streaming: streams)
            return request
        #else
            // The platform-neutral Swift package runs without the Go archive.
            var payload: [String: Any] = ["model": item.model, "stream": streams]
            switch format {
            case .gemini:
                let contents = generation.messages.map { message -> [String: Any] in
                    ["role": message.role == .assistant ? "model" : "user", "parts": [["text": message.text]]]
                }
                payload = [
                    "systemInstruction": ["parts": [["text": generation.instructions]]], "contents": contents,
                ]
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
        #endif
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

    func session(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = timeout
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func models(_ connection: Connection, key: String) async throws -> [String] {
        let request = try connection.catalogRequest(key: key)
        let session = session(timeout: 35)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw BotError("Unexpected model list.") }
            guard (200...299).contains(http.statusCode) else { throw Self.failure(http.statusCode) }
            var data = Data()
            for try await byte in bytes {
                if data.count % 4096 == 0 { try Task.checkCancellation() }
                guard data.count < ModelCatalog.limit else { throw ModelCatalog.tooLarge }
                data.append(byte)
            }
            try Task.checkCancellation()
            return try ModelCatalog.identifiers(
                in: data, format: connection.format, provider: connection.provider)
        } catch let error as BotError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw BotError(
                "Couldn’t load models from \(connection.host). Enter a model ID manually or try again.")
        }
    }

    func complete(_ connection: Connection, key: String, generation: Generation, update: Snapshot) async throws
        -> String
    {
        let request = try connection.request(key: key, generation: generation)
        let session = session(timeout: 300)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw BotError("Unexpected provider reply.") }
            guard (200...299).contains(http.statusCode) else {
                if connection.gateway == .chatGPT { throw ChatGPTAPI.failure(http.statusCode) }
                throw Self.failure(http.statusCode)
            }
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
            do {
                return try decoder.finish(requireCompletion: connection.gateway != nil)
            } catch {
                // Flush the last throttled snapshot, including plain JSON replies.
                if decoder.truncated && !decoder.text.isEmpty { await update(decoder.text) }
                throw error
            }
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
