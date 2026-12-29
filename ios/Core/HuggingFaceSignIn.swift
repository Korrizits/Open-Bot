import Foundation

/// Device authorization for the developer's own public Hugging Face OAuth
/// app. The browser receives the user code only. No callback host, client
/// secret, refresh token, or private repo permission is required.
struct HubSignIn: Sendable {
    struct Challenge: Sendable {
        fileprivate let client: String
        fileprivate let deviceCode: String
        let userCode: String
        let verification: URL
        let deadline: Date
        let interval: Int
    }

    struct Grant: Sendable {
        let token: String
        let expires: Date?
    }

    private struct StartResponse: Decodable {
        let device_code: String
        let user_code: String
        let verification_uri: String
        let expires_in: Int
        let interval: Int?
    }

    private struct TokenResponse: Decodable {
        let token_type: String
        let access_token: String
        let scope: String?
        let expires_in: Int?
    }

    var transport: any AccountTransport = AccountHTTP(provider: "Hugging Face")
    var delay: @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    private static let invalid = BotError(
        "Hugging Face couldn’t confirm sign-in. Check the public app ID and request another code.")
    private static let expired = BotError("This code expired. Request a new code to sign in.")

    static func validClient(_ value: String) -> Bool {
        (3...256).contains(value.utf8.count) && !value.hasPrefix("hf_")
            && value.utf8.allSatisfy { byte in
                (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                    || [45, 46, 95].contains(byte)
            }
    }

    private func post(_ endpoint: String, _ fields: [String: String]) async throws -> AccountResponse {
        try Task.checkCancellation()
        var request = URLRequest(
            url: URL(string: "https://huggingface.co/oauth/" + endpoint)!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        request.httpBody = Data(
            fields.keys.sorted().map {
                $0 + "=" + (fields[$0]!.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
            }.joined(separator: "&").utf8)
        let response = try await transport.send(request)
        try Task.checkCancellation()
        guard response.data.count <= 65536 else { throw Self.invalid }
        return response
    }

    func start(client: String, now: Date = Date()) async throws -> Challenge {
        guard Self.validClient(client) else {
            throw BotError(
                "Use the client ID for a public Hugging Face OAuth app. Keep the client secret private.")
        }
        let response = try await post("device", ["client_id": client, "scope": "inference-api"])
        guard (200...299).contains(response.status),
            let body = try? JSONDecoder().decode(StartResponse.self, from: response.data),
            let url = URL(string: body.verification_uri, encodingInvalidCharacters: false),
            url.scheme == "https", url.host == "huggingface.co", url.user == nil, url.password == nil,
            url.port == nil, url.fragment == nil, url.query == nil, !url.path.isEmpty,
            body.verification_uri.utf8.count <= 512, !body.verification_uri.contains("\\"),
            (1...3600).contains(body.expires_in), (1...120).contains(body.interval ?? 5),
            (4...32).contains(body.user_code.utf8.count),
            body.user_code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
            (8...4096).contains(body.device_code.utf8.count),
            body.device_code.utf8.allSatisfy({ (33...126).contains($0) }),
            body.device_code != body.user_code, !body.verification_uri.contains(body.device_code)
        else { throw Self.invalid }
        return Challenge(
            client: client, deviceCode: body.device_code, userCode: body.user_code, verification: url,
            deadline: now.addingTimeInterval(Double(body.expires_in)), interval: body.interval ?? 5)
    }

    func wait(_ challenge: Challenge) async throws -> Grant {
        var interval = challenge.interval
        while challenge.deadline > Date() {
            try Task.checkCancellation()
            try await delay(interval)
            try Task.checkCancellation()
            guard challenge.deadline > Date() else { throw Self.expired }
            let response = try await post(
                "token",
                [
                    "client_id": challenge.client, "device_code": challenge.deviceCode,
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
            if (200...299).contains(response.status) { return try Self.grant(response.data) }
            guard [400, 403, 429].contains(response.status),
                let body = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
            else { throw Self.invalid }
            switch body["error"] as? String {
            case "authorization_pending" where response.status != 429: continue
            case "slow_down": interval += 5
            case "access_denied": throw BotError("Sign-in was declined. No model was connected.")
            case "expired_token": throw Self.expired
            default: throw Self.invalid
            }
        }
        throw Self.expired
    }

    private static func grant(_ data: Data) throws -> Grant {
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data),
            response.token_type.lowercased() == "bearer",
            let token = try? Connection.checkedKey(response.access_token),
            !token.isEmpty, token == response.access_token
        else { throw invalid }
        if let scope = response.scope {
            let scopes = Set(scope.split(whereSeparator: \.isWhitespace))
            guard scopes.contains("inference-api"), scopes.isSubset(of: ["inference-api", "openid", "profile"])
            else {
                throw BotError("Choose a public OAuth app limited to inference access.")
            }
        }
        var expiry: Date?
        if let seconds = response.expires_in {
            guard (1...315_360_000).contains(seconds) else { throw expired }
            expiry = Date().addingTimeInterval(Double(seconds))
        }
        return Grant(token: token, expires: expiry)
    }
}
