import Foundation

struct AccountResponse: Sendable {
    var status: Int
    var data: Data
}

protocol AccountTransport: Sendable {
    func send(_ request: URLRequest) async throws -> AccountResponse
}

struct AccountHTTP: AccountTransport {
    let provider: String
    func send(_ request: URLRequest) async throws -> AccountResponse {
        let client = DirectSession().session(timeout: 35)
        defer { client.invalidateAndCancel() }
        do {
            let (bytes, response) = try await client.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else {
                throw BotError("Unexpected \(provider) response.")
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < ModelCatalog.limit else { throw ModelCatalog.tooLarge }
                if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
                data.append(byte)
            }
            try Task.checkCancellation()
            return AccountResponse(status: http.statusCode, data: data)
        } catch let error as BotError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw BotError("Couldn’t reach \(provider). Check your internet connection and try again.")
        }
    }
}

struct AccountModel: Identifiable, Equatable, Sendable {
    let id: String
    let name: String

    static func list(_ data: Data) throws -> [AccountModel] {
        guard data.count <= ModelCatalog.limit else { throw ModelCatalog.tooLarge }
        let empty = BotError("This ChatGPT account has no available models. Check plan access in ChatGPT.")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = root["models"] as? [[String: Any]]
        else { throw empty }
        func valid(_ value: String) -> Bool {
            !value.isEmpty && value.count <= 300 && value.trimmed == value
                && !value.unicodeScalars.contains {
                    $0.properties.isBidiControl || $0.properties.generalCategory == .control
                } && !value.contains(where: \.isNewline)
        }
        var seen = Set<String>()
        var picked: [AccountModel] = []
        for entry in entries where entry["visibility"] as? String == "list" {
            guard let slug = entry["slug"] as? String, valid(slug), seen.insert(slug).inserted else { continue }
            let label = entry["display_name"] as? String ?? ""
            picked.append(AccountModel(id: slug, name: valid(label) ? label : slug))
            guard picked.count <= 4096 else { throw ModelCatalog.tooLarge }
        }
        guard !picked.isEmpty else { throw empty }
        return picked
    }
}

struct OAuthCredentials: Codable, Equatable, Sendable {
    let access: String
    let refresh: String
    let expires: Date
    let scope: String
}

struct ChatGPTAPI: Sendable {
    static let auth = "https://auth.openai.com"
    static let signInAgain = BotError("Reconnect this account in Models → ChatGPT to continue.")
    static let planRequired = BotError(
        "This account hasn’t granted ChatGPT plan access. Check eligibility and consent in ChatGPT.")
    let transport: any AccountTransport

    // These requests cannot be sent to a custom provider, including one that
    // identifies itself as OpenAI. Do not accept endpoint overrides from JSON.
    private enum Endpoint: String {
        case token = "/api/accounts/oauth/token"
        case revoke = "/api/accounts/oauth/revoke"
        case keys = "/.well-known/jwks.json"
    }

    private func request(_ route: Endpoint, fields: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: URL(string: Self.auth + route.rawValue)!, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard !fields.isEmpty else { return request }
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        request.httpBody = Data(
            fields.keys.sorted().map {
                $0 + "=" + (fields[$0]!.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
            }.joined(separator: "&").utf8)
        return request
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String
        let token_type: String
        let expires_in: Int
        let scope: String?
        let id_token: String?
    }

    func exchange(_ proof: LoginProof, helper: any SignInHelper) async throws -> (
        OAuthCredentials, VerifiedProfile
    ) {
        let (credential, id) = try await tokens([
            "grant_type": "authorization_code", "code": proof.code, "code_verifier": proof.verifier,
            "client_id": proof.client, "redirect_uri": proof.redirect, "resource": EmbeddedGateway.provider,
        ])
        guard let id, !id.isEmpty else { throw Self.signInAgain }
        let keys = try await transport.send(request(.keys))
        guard keys.status == 200 else { throw BotError("Couldn’t verify this account. Sign in again.") }
        let profile = try helper.verify(id, access: credential.access, proof: proof, keys: keys.data)
        return (credential, profile)
    }

    func refresh(_ old: OAuthCredentials, for client: String) async throws -> OAuthCredentials {
        try await tokens(
            [
                "grant_type": "refresh_token", "refresh_token": old.refresh, "client_id": client,
                "resource": EmbeddedGateway.provider,
            ], previous: old
        ).0
    }

    private func tokens(_ fields: [String: String], previous: OAuthCredentials? = nil) async throws
        -> (OAuthCredentials, String?)
    {
        let response = try await transport.send(request(.token, fields: fields))
        guard response.status == 200 else {
            if response.status == 400 || response.status == 401 { throw Self.signInAgain }
            throw Self.failure(response.status)
        }
        guard let raw = try? JSONDecoder().decode(TokenResponse.self, from: response.data),
            raw.token_type.lowercased() == "bearer", (1...86_400).contains(raw.expires_in),
            !raw.refresh_token.isEmpty, raw.refresh_token.utf8.count <= 32_768,
            !raw.access_token.isEmpty, try Connection.checkedKey(raw.access_token) == raw.access_token
        else { throw Self.signInAgain }
        let scope = raw.scope ?? previous?.scope ?? ""
        guard scope.split(whereSeparator: \.isWhitespace).contains("chatgpt.tokens.use.direct") else {
            throw Self.planRequired
        }
        let credentials = OAuthCredentials(
            access: raw.access_token, refresh: raw.refresh_token,
            expires: Date().addingTimeInterval(TimeInterval(raw.expires_in)), scope: scope)
        return (credentials, raw.id_token)
    }

    func revoke(_ old: OAuthCredentials, for client: String) async -> Bool {
        let request = request(
            .revoke,
            fields: [
                "client_id": client, "token_type_hint": "refresh_token", "token": old.refresh,
            ])
        for attempt in 0...2 {
            if attempt != 0 {
                do { try await Task.sleep(for: .milliseconds(400 * attempt)) } catch { break }
            }
            if let response = try? await transport.send(request) {
                if response.status == 200 { return true }
                if response.status < 500 { break }
            }
        }
        return false
    }

    func models(access: String) async throws -> [AccountModel] {
        var request = URLRequest(url: URL(string: EmbeddedGateway.provider + "/models")!, timeoutInterval: 20)
        request.setValue("Bearer " + (try Connection.checkedKey(access)), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let response = try await transport.send(request)
        guard response.status == 200 else { throw Self.failure(response.status) }
        return try AccountModel.list(response.data)
    }

    static func failure(_ status: Int) -> BotError {
        switch status {
        case 401: signInAgain
        case 403: planRequired
        case 402, 429:
            BotError(
                "ChatGPT usage is limited. Check your usage in ChatGPT settings, try later or switch to an on-device model."
            )
        default: DirectSession.failure(status)
        }
    }
}
