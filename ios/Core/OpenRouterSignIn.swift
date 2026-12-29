import Foundation

// The same embedded listener used during ChatGPT setup can wait for a
// distinct OpenRouter authorization. Its result is a provider API key. A
// successful exchange is never a grant to use the ChatGPT account store.
struct OpenRouterSignIn: Sendable {
    var transport: any AccountTransport = AccountHTTP(provider: "OpenRouter")
    private static let invalid = BotError("The OpenRouter sign-in is invalid or expired. Start again.")

    func key(from proof: LoginProof) async throws -> String {
        try Task.checkCancellation()
        guard proof.client == "openrouter", let callback = URLComponents(string: proof.redirect),
            callback.scheme == "http", callback.host == "localhost", callback.path == "/auth/callback",
            callback.user == nil, callback.password == nil, callback.fragment == nil, callback.query == nil,
            let port = callback.port, (1...65535).contains(port),
            (43...128).contains(proof.verifier.utf8.count),
            proof.verifier.utf8.allSatisfy({ (33...126).contains($0) }),
            !proof.code.isEmpty, proof.code.utf8.count <= 8192, !proof.code.contains(where: \.isWhitespace)
        else { throw Self.invalid }
        var request = URLRequest(
            url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": proof.code, "code_verifier": proof.verifier, "code_challenge_method": "S256",
        ])
        let reply = try await transport.send(request)
        try Task.checkCancellation()
        guard (200...299).contains(reply.status), reply.data.count <= 64 * 1024,
            let body = try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any],
            let raw = body["key"] as? String, let key = try? Connection.checkedKey(raw),
            !key.isEmpty, key == raw
        else { throw Self.invalid }
        return key
    }

    func wait(_ login: BrowserLogin) async throws -> String {
        let proxy = EmbeddedProxy()
        defer { proxy.cancel(login) }
        while true {
            try Task.checkCancellation()
            if let response = try proxy.poll(login) { return try await key(from: response) }
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}
