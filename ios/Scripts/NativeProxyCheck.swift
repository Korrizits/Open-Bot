import Foundation
import OpenBotProxy

// Use a synthetic grant on the actual ephemeral callback. No token exchange or
// external request is made. Never print the URL, state, codes or bearer value.
@main struct NativeProxyCheck {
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
        }
        for provider in PhoneProvider.allCases {
            for streaming in [true, false] {
                let connection = provider.connection(model: "fixture", streams: streaming)
                let request = try connection.request(key: "native-test", generation: generation)
                let fields =
                    try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                guard request.url?.host == URL(string: provider.base)?.host,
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
        print(
            "Verified native Swift → Go → CLIProxyAPI for \(PhoneProvider.allCases.count) provider presets, callback and cancellation."
        )
    }
}
