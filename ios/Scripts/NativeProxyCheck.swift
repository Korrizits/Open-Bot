import Foundation
import ImageIO
import OpenBotProxy
import UniformTypeIdentifiers

// Use synthetic grants on the actual ephemeral callback without exchanging
// credentials. Only the opt-in public catalog check contacts providers.
// Never print the URL, state, codes or bearer value.
@main struct NativeProxyCheck {
    /// No library photos or provider requests. Check the final request bytes
    /// produced after the real embedded bridge has translated the text.
    private static func testPhoto() throws -> MessagePhoto {
        let data = NSMutableData()
        guard
            let context = CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw BotError("Couldn’t create a test image.") }
        context.setFillColor(red: 0.7, green: 0.35, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let image = context.makeImage() else { throw BotError("No test pixels.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw BotError("Missing test JPEG.") }
        return try MessagePhoto(data as Data)
    }

    private static func inspectPhoto(_ connection: Connection, input: Generation, image: MessagePhoto) throws {
        var generation = input
        generation.photos = [image]
        let request = try connection.request(key: "synthetic-header", generation: generation)
        let key: String =
            connection.format == .responses ? "input" : connection.format == .gemini ? "contents" : "messages"
        guard let body = request.httpBody,
            let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any],
            let rows = payload[key] as? [[String: Any]], let last = rows.last,
            last["role"] as? String == "user", payload["tools"] == nil,
            request.url?.host == connection.host,
            !String(decoding: body, as: UTF8.self).contains("synthetic-header")
        else { throw BotError("Invalid native image envelope.") }
        let history = try JSONSerialization.data(
            withJSONObject: Array(rows.dropLast()), options: .withoutEscapingSlashes)
        let final = try JSONSerialization.data(withJSONObject: last, options: .withoutEscapingSlashes)
        let encoded = image.jpeg.base64EncodedString()
        guard !String(decoding: history, as: UTF8.self).contains(encoded),
            String(decoding: final, as: UTF8.self).contains(encoded),
            String(decoding: final, as: UTF8.self).contains("Hello 🌎")
        else { throw BotError("Photo reached the wrong part of the conversation.") }
    }

    static func main() async throws {
        let bridge = EmbeddedProxy()
        let host = UUID()
        let login = try bridge.begin(host: host, client: nil)
        defer { bridge.cancel(login) }
        let query = URLComponents(url: login.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ key: String) -> String? { query.first { $0.name == key }?.value }
        guard item("ext_agent_host_id") == "urn:uuid:" + host.uuidString.lowercased(),
            item("client_id") == "dynamic_agent_client", let state = item("state"),
            let path = item("redirect_uri"), var callback = URLComponents(string: path),
            callback.host == "127.0.0.1", callback.path == "/auth/callback",
            callback.port != nil && callback.scheme == "http",
            try bridge.poll(login) == nil
        else { throw BotError("Invalid loopback setup.") }
        callback.queryItems = [
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "code", value: "synthetic"),
            URLQueryItem(name: "client_id", value: "test-client"),
        ]
        let session = DirectSession().session(timeout: 4)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: callback.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            !String(decoding: data, as: UTF8.self).contains("synthetic"),
            let result = try bridge.poll(login), result.client == "test-client", result.redirect == path,
            result.nonce == item("nonce"), result.code == "synthetic", !result.verifier.isEmpty
        else { throw BotError("Local callback did not complete.") }
        let cancelled = try bridge.begin(host: host, client: result.client)
        bridge.cancel(cancelled)
        if (try? bridge.poll(cancelled)) != nil { throw BotError("Cancelled login reused.") }

        let router = try bridge.beginOpenRouter()
        defer { bridge.cancel(router) }
        let fields = URLComponents(url: router.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let handoff = fields.first(where: { $0.name == "callback_url" })?.value,
            let routerState = fields.first(where: { $0.name == "state" })?.value,
            var local = URLComponents(string: handoff),
            local.host == "localhost", local.path == "/auth/callback",
            local.port != nil && local.scheme == "http", try bridge.poll(router) == nil
        else { throw BotError("Missing OpenRouter callback.") }
        local.queryItems = [
            URLQueryItem(name: "state", value: routerState), URLQueryItem(name: "code", value: "synthetic"),
        ]
        let (routerBody, routerHTTP) = try await session.data(from: local.url!)
        guard (routerHTTP as? HTTPURLResponse)?.statusCode == 200,
            !String(decoding: routerBody, as: UTF8.self).contains("synthetic"),
            let grant = try bridge.poll(router), grant.client == "openrouter", grant.code == "synthetic",
            grant.verifier.count >= 43, grant.redirect == handoff
        else { throw BotError("The OpenRouter callback was not bound to this sign-in.") }
        let stop = try bridge.beginOpenRouter()
        bridge.cancel(stop)
        if (try? bridge.poll(stop)) != nil { throw BotError("Cancelled OpenRouter login reused.") }

        let photo = try testPhoto()
        let generation = Generation(
            instructions: "Keep replies short.",
            messages: [
                Exchange(role: .user, text: "One"), Exchange(role: .assistant, text: "Two"),
                Exchange(role: .user, text: "Hello 🌎"),
            ])
        for route in [EmbeddedGateway.chatGPT, .openAIKey] {
            let model = Connection.embedded(
                route, model: "sample", name: "GPT",
                account: route == .chatGPT ? UUID() : nil)
            let request = try model.request(key: "test-only", generation: generation)
            guard request.url?.absoluteString == "https://api.openai.com/v1/responses",
                request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only",
                let bytes = request.httpBody,
                let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                payload["model"] as? String == "sample", payload["stream"] as? Bool == true,
                payload["store"] as? Bool == false, payload["tools"] == nil,
                let input = payload["input"] as? [[String: Any]],
                input.compactMap({ $0["role"] as? String }) == ["developer", "user", "assistant", "user"],
                input.compactMap({ ($0["content"] as? [[String: String]])?.first?["text"] })
                    == ["Keep replies short.", "One", "Two", "Hello 🌎"]
            else { throw BotError("CLIProxyAPI changed or lost message content.") }
            try inspectPhoto(model, input: generation, image: photo)
        }
        for provider in PhoneProvider.allCases {
            let scope: String? =
                switch provider {
                case .azure: "fixture-account"
                case .cloudflare: String(repeating: "c", count: 32)
                case .qwenWorkspace: QwenRegion.frankfurt.location(workspace: "llm-fixture")
                default: nil
                }
            for streaming in [true, false] {
                let connection = provider.connection(
                    model: "fixture", streams: streaming, location: scope)
                let request = try connection.request(key: "native-test", generation: generation)
                try inspectPhoto(connection, input: generation, image: photo)
                let fields =
                    try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                guard request.url?.host == URL(string: connection.base)?.host,
                    !text.contains("native-test"), !text.contains("authorization"), !text.contains("metadata"),
                    text.contains("Keep replies short."), text.contains("One"), text.contains("Two"),
                    text.contains("Hello 🌎"), let fields, fields["tools"] == nil
                else { throw BotError("A native provider lost text or mixed credentials into the body.") }
                switch provider.format {
                case .gemini:
                    guard fields["contents"] != nil, fields["systemInstruction"] != nil,
                        request.value(forHTTPHeaderField: "x-goog-api-key") == "native-test"
                    else { throw BotError("Invalid native Google translation.") }
                case .messages:
                    guard fields["system"] != nil, fields["max_tokens"] as? Int == 4096,
                        request.value(forHTTPHeaderField: "x-api-key") == "native-test"
                    else { throw BotError("Invalid native Claude translation.") }
                case .responses:
                    guard fields["input"] != nil, fields["store"] as? Bool == false else {
                        throw BotError("Invalid native Responses translation.")
                    }
                case .chat, .ollama:
                    guard fields["messages"] != nil else { throw BotError("Missing chat messages.") }
                }
            }
        }
        // Custom endpoints must exercise the linked translator too. Compare
        // decoded JSON, since key order isn't part of any provider's contract.
        let messages =
            [["role": "system", "content": generation.instructions]]
            + generation.messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        for format in WireFormat.allCases {
            for streams in [true, false] {
                let custom = Connection(
                    name: "Custom", format: format,
                    base: "https://inference.example.org/v1", model: "custom-test", streams: streams)
                let request = try custom.request(key: "native-test", generation: generation)
                let expected = try EmbeddedProxy.adapt(
                    format: format, model: custom.model, messages: messages, streaming: streams)
                guard request.url?.host == "inference.example.org",
                    let body = request.httpBody,
                    let actual = try JSONSerialization.jsonObject(with: body) as? NSDictionary,
                    let target = try JSONSerialization.jsonObject(with: expected) as? NSDictionary,
                    actual.isEqual(target),
                    !String(decoding: body, as: UTF8.self).contains("native-test")
                else { throw BotError("Custom endpoint lost its local CLIProxyAPI translation.") }
                try inspectPhoto(custom, input: generation, image: photo)
            }
        }
        print("Verified custom endpoints in both streaming modes across \(WireFormat.allCases.count) formats.")
        if ProcessInfo.processInfo.environment["OPENBOT_IOS_PUBLIC_MODELS"] == "1" {
            for provider in PhoneProvider.allCases where provider.publicCatalog {
                let connection = provider.connection()
                let request = try connection.catalogRequest(key: "")
                guard request.url?.host == connection.host,
                    request.value(forHTTPHeaderField: "Authorization") == nil,
                    request.httpMethod == "GET"
                else { throw BotError("Public model listing was not anonymous.") }
                let entries = try await DirectSession().models(connection, key: "")
                guard !entries.isEmpty else { throw BotError("Missing public catalog.") }
                print("\(provider.rawValue) · \(entries.count) live public model IDs")
            }
        }
        print("Verified final text and image envelopes locally. No image upload or billed completion.")
        print(
            "Verified native Swift → Go → CLIProxyAPI for \(PhoneProvider.allCases.count) provider presets, callback and cancellation."
        )
    }
}
