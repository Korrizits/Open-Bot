import Foundation
import Testing

@testable import OpenBotCore

private actor RouterFixture: AccountTransport {
    let reply: AccountResponse
    private(set) var requests: [URLRequest] = []
    init(_ status: Int, _ text: String) { reply = AccountResponse(status: status, data: Data(text.utf8)) }
    func send(_ request: URLRequest) async throws -> AccountResponse {
        requests.append(request)
        return reply
    }
}

private func routerProof(
    client: String = "openrouter", callback: String = "http://localhost:51234/auth/callback"
) -> LoginProof {
    LoginProof(
        client: client, code: "grant", verifier: String(repeating: "x", count: 43), nonce: "ignored",
        redirect: callback)
}

@Test func openRouterExchangesOnlyTheVerifiedGrantAtTheFixedOrigin() async throws {
    let transport = RouterFixture(200, #"{"key":"issued-credential"}"#)
    let api = OpenRouterSignIn(transport: transport)
    let key = try await api.key(from: routerProof())
    #expect(key == "issued-credential")
    let calls = await transport.requests
    try #require(calls.count == 1)
    let request = calls[0]
    #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/auth/keys")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
    #expect(
        body == ["code": "grant", "code_challenge_method": "S256", "code_verifier": routerProof().verifier])
    for bad in [
        "https://example.org", "http://evil.test:9999/auth/callback", "http://localhost:9999/auth/callback?x=1",
        "http://localhost/auth/callback", "http://login@localhost:9999/auth/callback",
    ] {
        await #expect(throws: BotError.self) { try await api.key(from: routerProof(callback: bad)) }
    }
    await #expect(throws: BotError.self) { try await api.key(from: routerProof(client: "other-client")) }
    #expect(await transport.requests.count == 1)
}

@Test func openRouterRejectsRedirectsProviderErrorsAndMalformedKeys() async throws {
    for (status, body) in [
        (307, #"{"key":"redirected"}"#), (401, "sensitive"), (200, #"{"key":""}"#),
        (200, #"{"key":"unsafe\nkey"}"#), (200, #"{"access_token":"other"}"#), (204, ""),
    ] {
        let api = OpenRouterSignIn(transport: RouterFixture(status, body))
        await #expect(throws: BotError("The OpenRouter sign-in is invalid or expired. Start again.")) {
            try await api.key(from: routerProof())
        }
    }
}

@Test func cancelledOpenRouterSignInNeverExchangesTheProof() async throws {
    let transport = RouterFixture(200, #"{"key":"unusable"}"#)
    let api = OpenRouterSignIn(transport: transport)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await api.key(from: routerProof())
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await transport.requests.isEmpty)
}
