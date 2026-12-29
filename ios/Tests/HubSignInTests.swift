import Foundation
import Testing

@testable import OpenBotCore

private actor HubFixture: AccountTransport {
    var replies: [AccountResponse]
    var sent: [URLRequest] = []
    var delays: [Int] = []
    init(_ replies: [AccountResponse]) { self.replies = replies }

    func send(_ request: URLRequest) async throws -> AccountResponse {
        sent.append(request)
        guard !replies.isEmpty else { throw BotError("Unexpected request") }
        return replies.removeFirst()
    }

    func delay(_ interval: Int) { delays.append(interval) }
}

private func authorizationResponse(_ overrides: [String: Any] = [:]) throws -> AccountResponse {
    let record: [String: Any] = [
        "device_code": "test-device-secret+&=", "user_code": "ABCD-WXYZ",
        "verification_uri": "https://huggingface.co/activate", "expires_in": 600, "interval": 5,
    ]
    return AccountResponse(
        status: 200,
        data: try JSONSerialization.data(withJSONObject: record.merging(overrides) { _, new in new }))
}

private func hubResult(_ fields: [String: Any], status: Int = 200) throws -> AccountResponse {
    AccountResponse(status: status, data: try JSONSerialization.data(withJSONObject: fields))
}

private func api(_ fixture: HubFixture) -> HubSignIn {
    HubSignIn(transport: fixture, delay: { await fixture.delay($0) })
}

@Test func hubDeviceSignInUsesOnlyPublicClientAndWaitsForApproval() async throws {
    let fixture = try HubFixture([
        authorizationResponse(), hubResult(["error": "authorization_pending"], status: 400),
        hubResult(["error": "slow_down"], status: 400),
        hubResult([
            "token_type": "Bearer", "access_token": "scoped-test-token", "expires_in": 7200,
            "scope": "inference-api", "refresh_token": "unexpected-private-value",
        ]),
    ])
    let client = api(fixture)
    let session = try await client.start(client: "public-client")
    #expect(session.verification.absoluteString == "https://huggingface.co/activate")
    #expect(session.userCode == "ABCD-WXYZ")
    let grant = try await client.wait(session)
    #expect(grant.token == "scoped-test-token")
    #expect(try #require(grant.expires).timeIntervalSinceNow > 7100)
    #expect(await fixture.delays == [5, 5, 10])
    let issued = await fixture.sent
    #expect(issued.count == 4)
    for (index, request) in issued.enumerated() {
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        if index == 0 {
            #expect(request.url?.absoluteString == "https://huggingface.co/oauth/device")
            #expect(body == "client_id=public-client&scope=inference-api")
        } else {
            #expect(request.url?.absoluteString == "https://huggingface.co/oauth/token")
            #expect(body.contains("device_code=test-device-secret%2B%26%3D"))
            #expect(body.contains("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code"))
            #expect(!body.contains("ABCD") && !body.contains("client_secret"))
        }
    }
}

@Test func hubDeviceSignInRefusesDangerousVerificationURLsAndInvalidCodes() async throws {
    var untrusted = try #require(URLComponents(string: "https://huggingface.co/login"))
    untrusted.user = "example"
    untrusted.password = "sample"
    for address in [
        "https://huggingface.co.example.org", "http://huggingface.co/activate",
        try #require(untrusted.string), "https://huggingface.co/activate?redirect=bad",
        "https://huggingface.co:444/login", "https://huggingface.co/activate#foreign",
    ] {
        let server = try HubFixture([authorizationResponse(["verification_uri": address])])
        await #expect(throws: BotError.self) { _ = try await api(server).start(client: "public-client") }
    }
    for change: [String: Any] in [
        ["interval": 0], ["expires_in": -1], ["device_code": "tiny"], ["user_code": "X\nY"],
        ["device_code": "ABCD-WXYZ"],
    ] {
        let server = try HubFixture([authorizationResponse(change)])
        await #expect(throws: BotError.self) { _ = try await api(server).start(client: "public-client") }
    }
    let blank = HubFixture([])
    for client in ["", "https://example.com", "abc&extra=1", "hf_private", "id with whitespace"] {
        await #expect(throws: BotError.self) { _ = try await api(blank).start(client: client) }
    }
    #expect(await blank.sent.isEmpty)
}

@Test func hubDeviceSignInRejectsExpandedScopesExpiredCodesAndMalformedTokens() async throws {
    for response in try [
        hubResult(["token_type": "Bearer", "access_token": "test-only", "scope": "inference-api read-repos"]),
        hubResult(["token_type": "Bearer", "access_token": "test-only", "scope": "openid profile"]),
        hubResult(["token_type": "Bearer", "access_token": "token\nheader"]),
        hubResult(["token_type": "Bearer", "access_token": "test-only", "expires_in": 0]),
        hubResult(["token_type": "Basic", "access_token": "test-only"]),
        hubResult(["error": "access_denied", "error_description": "secret details"], status: 400),
        hubResult(["error": "expired_token"], status: 400),
    ] {
        let server = try HubFixture([authorizationResponse(), response])
        let flow = api(server)
        let session = try await flow.start(client: "public-client")
        do {
            _ = try await flow.wait(session)
            Issue.record("Invalid authorization was accepted.")
        } catch {
            #expect(!error.localizedDescription.contains("secret details"))
        }
        #expect(await server.sent.count == 2)
    }
    let server = try HubFixture([authorizationResponse()])
    let flow = api(server)
    let session = try await flow.start(client: "public-client", now: .distantPast)
    await #expect(throws: BotError.self) { _ = try await flow.wait(session) }
    #expect(await server.sent.count == 1)
}

@Test func hubDeviceSignInDoesNotSendADeviceCodeAfterCancellation() async throws {
    let server = try HubFixture([authorizationResponse()])
    let session = try await api(server).start(client: "public-client")
    let flow = HubSignIn(transport: server, delay: { _ in throw CancellationError() })
    await #expect(throws: CancellationError.self) { _ = try await flow.wait(session) }
    #expect(await server.sent.count == 1)
}
