import Foundation
import Security

// Only the opaque id is stored in a bot's connection. Identity, client IDs and
// rotating credentials live together in a separate, device-only Keychain item.
struct ChatGPTAccount: Identifiable, Equatable, Sendable {
    let id: UUID
    let label: String
    let connected: Bool
}

struct OAuthAccountBook: Codable, Sendable {
    struct Registration: Identifiable, Codable, Sendable {
        var id = UUID()
        let client: String
        var subject: String?
        var email: String?
        var credentials: OAuthCredentials?
        var welcomed = false

        var summary: ChatGPTAccount {
            let name = email.flatMap { $0.isEmpty ? nil : $0 } ?? "ChatGPT account"
            return ChatGPTAccount(
                id: id, label: name + " · " + String(id.uuidString.prefix(4)), connected: credentials != nil)
        }
    }

    let host: UUID
    var accounts: [Registration] = []
}

protocol OAuthVault: Sendable {
    func read() throws -> OAuthAccountBook?
    func replace(_ book: OAuthAccountBook) throws
}

struct DeviceAccountVault: OAuthVault {
    private var query: [String: Any] {
        let service = (Bundle.main.bundleIdentifier ?? "app.openbot") + ".chatgpt"
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "accounts",
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private var unavailable: BotError {
        BotError("Can’t access your ChatGPT accounts. Unlock this iPhone and try again.")
    }

    func read() throws -> OAuthAccountBook? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var entry: CFTypeRef?
        let code = SecItemCopyMatching(search as CFDictionary, &entry)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = entry as? Data,
            let book = try? JSONDecoder().decode(OAuthAccountBook.self, from: data)
        else { throw unavailable }
        return book
    }

    func replace(_ book: OAuthAccountBook) throws {
        let data = try JSONEncoder().encode(book)
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw unavailable }
        } else if status != errSecSuccess {
            throw unavailable
        }
    }
}

struct AccountSignIn: Sendable {
    let account: ChatGPTAccount
    let showWelcome: Bool
}

actor ChatGPTAccounts {
    static let shared = ChatGPTAccounts()
    private let vault: any OAuthVault
    private let helper: any SignInHelper
    private let api: ChatGPTAPI
    private var attempt: (login: BrowserLogin, selected: UUID?)?
    private var renewing = [UUID: Task<String, Error>]()
    private var signingOut = Set<UUID>()

    init(
        vault: any OAuthVault = DeviceAccountVault(), helper: any SignInHelper = EmbeddedProxy(),
        transport: any AccountTransport = AccountHTTP(provider: "OpenAI")
    ) {
        self.vault = vault
        self.helper = helper
        api = ChatGPTAPI(transport: transport)
    }

    private func book() throws -> OAuthAccountBook {
        if let existing = try vault.read() { return existing }
        let next = OAuthAccountBook(host: UUID())
        try vault.replace(next)
        return next
    }

    func accounts() throws -> [ChatGPTAccount] {
        try vault.read()?.accounts.map(\.summary) ?? []
    }

    func begin(_ selected: UUID?) throws -> BrowserLogin {
        try Task.checkCancellation()
        guard attempt == nil else { throw BotError("Finish the current sign-in first.") }
        let stored = try book()
        var client: String?
        if let selected {
            guard let record = stored.accounts.first(where: { $0.id == selected }),
                !signingOut.contains(selected), renewing[selected] == nil
            else { throw BotError("Wait for the account update to finish and try again.") }
            client = record.client
        }
        let login = try helper.begin(host: stored.host, client: client)
        attempt = (login, selected)
        return login
    }

    func cancel(_ login: BrowserLogin) {
        guard attempt?.login.id == login.id else { return }
        helper.cancel(login)
        attempt = nil
    }

    func finish(_ login: BrowserLogin) async throws -> AccountSignIn {
        defer { cancel(login) }
        while let current = attempt, current.login.id == login.id {
            try Task.checkCancellation()
            if let proof = try helper.poll(login) {
                let account = try registered(proof.client, selected: current.selected)
                attempt?.selected = account.id
                let (tokens, profile) = try await api.exchange(proof, helper: helper)
                try Task.checkCancellation()
                var latest = try book()
                guard attempt?.login.id == login.id, !signingOut.contains(account.id),
                    let index = latest.accounts.firstIndex(where: { $0.id == account.id }),
                    latest.accounts[index].client == proof.client,
                    latest.accounts[index].credentials == account.credentials
                else { throw CancellationError() }
                if let expected = account.subject, profile.subject != expected {
                    throw BotError("That’s a different ChatGPT account. Choose Add account to use it.")
                }
                let show = !latest.accounts.contains { $0.subject == profile.subject && $0.welcomed }
                latest.accounts[index].subject = profile.subject
                latest.accounts[index].email = profile.email
                latest.accounts[index].credentials = tokens
                latest.accounts[index].welcomed = true
                try vault.replace(latest)
                return AccountSignIn(account: latest.accounts[index].summary, showWelcome: show)
            }
            try await Task.sleep(for: .milliseconds(180))
        }
        throw CancellationError()
    }

    private func registered(_ client: String, selected: UUID?) throws -> OAuthAccountBook.Registration {
        var stored = try book()
        if let selected {
            guard let record = stored.accounts.first(where: { $0.id == selected && $0.client == client })
            else { throw ChatGPTAPI.signInAgain }
            return record
        }
        if stored.accounts.contains(where: { $0.client == client }) {
            throw BotError("This registration is already saved. Reconnect the existing ChatGPT account.")
        }
        // A rejected/expired code is single-use. Keep the issued client ID so
        // retrying this registration does not create yet another client.
        let registration = OAuthAccountBook.Registration(client: client)
        stored.accounts.append(registration)
        try vault.replace(stored)
        return registration
    }

    func models(_ id: UUID) async throws -> [AccountModel] {
        let token = try await access(id)
        try Task.checkCancellation()
        let choices = try await api.models(access: token)
        try requireCurrentSession(id, token: token)
        return choices
    }

    // An awaited refresh or catalog request can resume after sign-out has
    // already finished. Check the saved session even when no sign-out is active.
    private func requireCurrentSession(_ id: UUID, token: String) throws {
        try Task.checkCancellation()
        guard !signingOut.contains(id),
            try book().accounts.contains(where: { $0.id == id && $0.credentials?.access == token })
        else { throw ChatGPTAPI.signInAgain }
    }

    func access(_ id: UUID) async throws -> String {
        try Task.checkCancellation()
        guard !signingOut.contains(id), attempt?.selected != id else { throw ChatGPTAPI.signInAgain }
        if let task = renewing[id] {
            let token = try await task.value
            try requireCurrentSession(id, token: token)
            return token
        }
        guard let record = try book().accounts.first(where: { $0.id == id }),
            record.subject != nil, let old = record.credentials
        else { throw ChatGPTAPI.signInAgain }
        if old.expires.timeIntervalSinceNow > 90 { return old.access }
        // The refresh grant rotates. Cancelling one caller must not interrupt
        // another caller's grant or leave the used token in Keychain.
        let task = Task { try await renew(record, old: old) }
        renewing[id] = task
        defer { renewing[id] = nil }
        let token = try await task.value
        try requireCurrentSession(id, token: token)
        return token
    }

    private func renew(_ account: OAuthAccountBook.Registration, old: OAuthCredentials) async throws -> String {
        let renewed: OAuthCredentials
        do { renewed = try await api.refresh(old, for: account.client) } catch let error as BotError
            where error == ChatGPTAPI.signInAgain || error == ChatGPTAPI.planRequired
        {
            try replaceSession(account.id, matching: old, new: nil)
            throw error
        }
        try replaceSession(account.id, matching: old, new: renewed)
        return renewed.access
    }

    private func replaceSession(_ id: UUID, matching: OAuthCredentials, new: OAuthCredentials?) throws {
        var stored = try book()
        guard let index = stored.accounts.firstIndex(where: { $0.id == id }),
            stored.accounts[index].credentials == matching
        else { throw ChatGPTAPI.signInAgain }
        stored.accounts[index].credentials = new
        try vault.replace(stored)
    }

    // Keep the registration on sign-out unless the user chooses to forget it.
    func signOut(_ id: UUID, forget: Bool = false) async throws -> Bool {
        guard signingOut.insert(id).inserted else { throw BotError("Sign-out is already in progress.") }
        defer { signingOut.remove(id) }
        if let active = attempt, active.selected == id { cancel(active.login) }
        if let task = renewing[id] { _ = try? await task.value }
        guard let record = try book().accounts.first(where: { $0.id == id }) else { return true }
        var confirmed = true
        if let tokens = record.credentials { confirmed = await api.revoke(tokens, for: record.client) }
        var stored = try book()
        guard let index = stored.accounts.firstIndex(where: { $0.id == id }) else { return confirmed }
        if forget { stored.accounts.remove(at: index) } else { stored.accounts[index].credentials = nil }
        try vault.replace(stored)
        return confirmed
    }
}
