import Foundation
import Synchronization
import Testing

@testable import OpenBotCore

private final class FixtureVault: OAuthVault, Sendable {
    private let value: Mutex<OAuthAccountBook?>
    private let afterWrite: @Sendable (inout OAuthAccountBook) -> Void
    init(
        book: OAuthAccountBook? = nil,
        afterWrite: @escaping @Sendable (inout OAuthAccountBook) -> Void = { _ in }
    ) {
        value = Mutex(book)
        self.afterWrite = afterWrite
    }
    func read() -> OAuthAccountBook? { value.withLock { $0 } }
    func replace(_ book: OAuthAccountBook) {
        value.withLock {
            var current = book
            afterWrite(&current)
            $0 = current
        }
    }
}

private struct FixtureIdentity: SignInHelper {
    var client = "issued_1"
    var subject = "fixture-account"
    var pending = false
    func begin(host: UUID, client: String?) throws -> BrowserLogin {
        BrowserLogin(id: UUID().uuidString, url: URL(string: "https://auth.openai.com")!)
    }
    func poll(_ login: BrowserLogin) throws -> LoginProof? {
        if pending { return nil }
        return LoginProof(
            client: client, code: "fixture+value&next", verifier: "verifier",
            nonce: "nonce", redirect: "http://127.0.0.1:4551/auth/callback")
    }
    func cancel(_ login: BrowserLogin) {}
    func verify(_ idToken: String, access: String, proof: LoginProof, keys: Data) throws -> VerifiedProfile {
        guard idToken == "synthetic-identity", keys == Data("fixture-keys".utf8) else {
            throw BotError("Missing JWKS")
        }
        return VerifiedProfile(subject: subject, email: "tester@example.org")
    }
}

private actor FixtureTransport: AccountTransport {
    var history: [URLRequest] = []
    let reject: Int?
    let grants: String
    let failedLogout: Bool

    init(
        reject: Int? = nil, grants: String = "offline_access chatgpt.tokens.use.direct",
        failedLogout: Bool = false
    ) {
        self.reject = reject
        self.grants = grants
        self.failedLogout = failedLogout
    }

    func send(_ request: URLRequest) async throws -> AccountResponse {
        history.append(request)
        switch request.url?.absoluteString {
        case "https://auth.openai.com/api/accounts/oauth/token":
            if let reject { return AccountResponse(status: reject, data: Data("never show secret".utf8)) }
            try await Task.sleep(for: .milliseconds(20))
            let data = try JSONSerialization.data(withJSONObject: [
                "access_token": "fresh-access", "refresh_token": "fresh-refresh",
                "id_token": "synthetic-identity", "token_type": "Bearer", "scope": grants, "expires_in": 3600,
            ])
            return AccountResponse(status: 200, data: data)
        case "https://auth.openai.com/.well-known/jwks.json":
            return AccountResponse(status: 200, data: Data("fixture-keys".utf8))
        case "https://api.openai.com/v1/models":
            return AccountResponse(
                status: 200,
                data: Data(
                    """
                    {"models":[{"slug":"test-z","display_name":"Last","visibility":"list"},
                    {"slug":"internal","visibility":"hidden"},{"slug":"second","visibility":"list"},
                    {"slug":"test-z","visibility":"list"},{"slug":"bad\\nname","visibility":"list"}]}
                    """.utf8))
        case "https://auth.openai.com/api/accounts/oauth/revoke":
            return AccountResponse(status: failedLogout ? 400 : 200, data: Data())
        default: throw BotError("Unexpected host")
        }
    }
}

private func expiredBook() -> OAuthAccountBook {
    let old = OAuthCredentials(
        access: "old-access", refresh: "old-refresh", expires: .distantPast,
        scope: "chatgpt.tokens.use.direct")
    return OAuthAccountBook(
        host: UUID(),
        accounts: [
            .init(client: "issued_1", subject: "fixture-account", credentials: old, welcomed: true)
        ])
}

@Test func accountFlowUsesIssuedClientAndOnlyEligibleModels() async throws {
    let vault = FixtureVault()
    let transport = FixtureTransport()
    let client = ChatGPTAccounts(vault: vault, helper: FixtureIdentity(), transport: transport)
    let start = try await client.begin(nil)
    let host = try #require(vault.read()?.host)
    let first = try await client.finish(start)
    #expect(first.showWelcome)
    let id = first.account.id
    let models = try await client.models(id)
    #expect(models == [AccountModel(id: "test-z", name: "Last"), AccountModel(id: "second", name: "second")])
    let requests = await transport.history
    #expect(requests.count == 3)
    let body = String(decoding: try #require(requests.first?.httpBody), as: UTF8.self)
    #expect(body.contains("client_id=issued_1"))
    #expect(body.contains("code=fixture%2Bvalue%26next"))
    #expect(body.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A4551%2Fauth%2Fcallback"))
    #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-access")
    #expect(requests[1].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(try await client.signOut(id))
    #expect(vault.read()?.accounts.first?.credentials == nil)
    #expect(vault.read()?.accounts.first?.client == "issued_1")
    let second = try await client.finish(client.begin(id))
    #expect(!second.showWelcome)
    #expect(second.account.id == id)
    #expect(vault.read()?.host == host)
    #expect(try await client.signOut(id, forget: true))
    #expect(try await client.accounts().isEmpty)
}

@Test func grantWithoutPlanScopeKeepsRegistrationOnly() async throws {
    let vault = FixtureVault()
    let client = ChatGPTAccounts(
        vault: vault, helper: FixtureIdentity(),
        transport: FixtureTransport(grants: "openid email profile"))
    let start = try await client.begin(nil)
    await #expect(throws: ChatGPTAPI.planRequired) { try await client.finish(start) }
    #expect(vault.read()?.accounts.first?.credentials == nil)
    #expect(vault.read()?.accounts.first?.client == "issued_1")
}

@Test func differentIdentityCannotReplaceExistingRegistration() async throws {
    let original = expiredBook()
    let vault = FixtureVault(book: original)
    let client = ChatGPTAccounts(
        vault: vault, helper: FixtureIdentity(subject: "other"), transport: FixtureTransport())
    let login = try await client.begin(original.accounts[0].id)
    await #expect(throws: BotError.self) { try await client.finish(login) }
    #expect(vault.read()?.accounts.first?.credentials == original.accounts[0].credentials)
}

@Test func concurrentTurnsRotateCredentialsOnlyOnce() async throws {
    let original = expiredBook()
    let id = original.accounts[0].id
    let vault = FixtureVault(book: original)
    let transport = FixtureTransport()
    let client = ChatGPTAccounts(vault: vault, helper: FixtureIdentity(), transport: transport)
    async let a = client.access(id)
    async let b = client.access(id)
    let result = try await [a, b]
    #expect(result == ["fresh-access", "fresh-access"])
    let requests = await transport.history
    #expect(requests.count == 1)
    let body = String(decoding: try #require(requests.first?.httpBody), as: UTF8.self)
    #expect(body.contains("grant_type=refresh_token"))
    #expect(body.contains("refresh_token=old-refresh"))
    #expect(!body.contains("scope"))
    #expect(vault.read()?.accounts.first?.credentials?.refresh == "fresh-refresh")
    #expect(try await client.signOut(id))
    let revokeBody = await transport.history.last?.httpBody
    #expect(String(decoding: try #require(revokeBody), as: UTF8.self).contains("token=fresh-refresh"))
    await #expect(throws: ChatGPTAPI.signInAgain) { try await client.access(id) }
}

@Test(arguments: [false, true])
func refreshOwnerRejectsSignedOutOrReplacedSession(reconnected: Bool) async throws {
    let original = expiredBook()
    let replacement: OAuthCredentials? =
        reconnected
        ? OAuthCredentials(
            access: "other-access", refresh: "other-refresh", expires: .distantFuture,
            scope: "chatgpt.tokens.use.direct")
        : nil
    // Simulate another writer completing sign-out or reconnect immediately
    // after rotation, before the awaiting caller can use the new access token.
    let vault = FixtureVault(book: original) { book in
        book.accounts[0].credentials = replacement
    }
    let transport = FixtureTransport()
    let client = ChatGPTAccounts(vault: vault, helper: FixtureIdentity(), transport: transport)
    await #expect(throws: ChatGPTAPI.signInAgain) {
        try await client.models(original.accounts[0].id)
    }
    let requests = await transport.history
    let paths = requests.compactMap { $0.url?.path }
    #expect(paths == ["/api/accounts/oauth/token"])
    #expect(vault.read()?.accounts.first?.credentials == replacement)
}

@Test func failedRemoteRevokeStillClearsLocalSession() async throws {
    let original = expiredBook()
    let vault = FixtureVault(book: original)
    let client = ChatGPTAccounts(
        vault: vault, helper: FixtureIdentity(), transport: FixtureTransport(failedLogout: true))
    #expect(try await !client.signOut(original.accounts[0].id))
    #expect(vault.read()?.accounts.first?.credentials == nil)
}

@Test func invalidGrantClearsExpiredSecretsAndSanitizesFailure() async throws {
    let original = expiredBook()
    let vault = FixtureVault(book: original)
    let client = ChatGPTAccounts(
        vault: vault, helper: FixtureIdentity(), transport: FixtureTransport(reject: 400))
    await #expect(throws: ChatGPTAPI.signInAgain) { try await client.access(original.accounts[0].id) }
    #expect(vault.read()?.accounts.first?.credentials == nil)
}

@Test func cancellingBrowserLeavesNoAccountAndCannotBeReplayed() async throws {
    let vault = FixtureVault()
    let client = ChatGPTAccounts(
        vault: vault, helper: FixtureIdentity(pending: true), transport: FixtureTransport())
    let login = try await client.begin(nil)
    await client.cancel(login)
    await #expect(throws: CancellationError.self) { try await client.finish(login) }
    #expect(vault.read()?.accounts.isEmpty == true)
}

@Test func gatewayRejectsTamperingAndHasNoPrivateDataInWorkspace() throws {
    let choice = Connection.embedded(.chatGPT, model: "test", name: "Example", account: UUID())
    let modifications: [(inout Connection) -> Void] = [
        { $0.base = "https://example.org/v1" }, { $0.base = "https://api.openai.com.evil.example/v1" },
        { $0.base = "http://127.0.0.1:8317/v1" }, { $0.format = .chat }, { $0.hasKey = true },
        { $0.accountID = nil }, { $0.gateway = nil }, { $0.streams = false },
    ]
    for modification in modifications {
        var test = choice
        modification(&test)
        #expect(throws: BotError.self) { try test.checked() }
        #expect(throws: BotError.self) { try test.catalogRequest(key: "sample") }
    }
    let data = try JSONEncoder().encode(choice.checked())
    let decoded = try JSONDecoder().decode(Connection.self, from: data)
    #expect(choice == decoded)
    let saved = String(decoding: data, as: UTF8.self)
    for field in ["client_id", "access_token", "subject", "email", "refresh_token"] {
        #expect(!saved.contains(field))
    }
}

@Test func gptRequiresTheEndOfTheResponseStream() throws {
    func parse(_ finished: Bool) throws -> String {
        var decoder = StreamDecoder(contentType: "text/event-stream", streaming: true)
        var events = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n\n"
        if finished { events += "data: {\"type\":\"response.completed\"}\n\n" }
        for value in (events + "data: [DONE]\n\n").utf8 { try decoder.push(value) }
        return try decoder.finish(requireCompletion: true)
    }
    #expect(throws: BotError.self) { try parse(false) }
    #expect(try parse(true) == "partial")
}

@Test @MainActor func assignGPTAndDisconnectOnlyTheSelectedAccount() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let disk = WorkspaceDisk(directory: dir)
    let app = try Workshop(disk: disk)
    let first = try #require(app.state.primaryID)
    let second = Room(name: "Other")
    try app.saveProfile(second, creating: true)
    let account = UUID()
    let a = Connection.embedded(.chatGPT, model: "one", name: "One", account: account)
    let b = Connection.embedded(.chatGPT, model: "two", name: "Two", account: UUID())
    #expect(throws: BotError.self) { try app.addModel(a, key: "never-written", assignTo: first) }
    #expect(throws: BotError.self) { try app.addModel(a, key: "", assignTo: UUID()) }
    #expect(app.state.models.isEmpty)
    let active = try app.addModel(a, key: "", assignTo: first)
    let other = try app.addModel(b, key: "", assignTo: second.id)
    #expect(app.room(first)?.modelID == active)
    app.editDraft(first) { $0.text = "Private unsent message" }
    let preview = try app.prepare(first)
    #expect(preview.remote.map(\.id) == [active])
    #expect(throws: BotError.self) { try app.send(preview) }
    try app.disconnectAccount(account)
    let reloaded = try disk.load()
    #expect(reloaded.model(active) == nil)
    #expect(reloaded.room(first)?.modelID == nil)
    #expect(reloaded.room(first)?.draft.text == "Private unsent message")
    #expect(reloaded.room(second.id)?.modelID == other)
    #expect(throws: BotError.self) { try app.send(preview, approved: true) }
}
