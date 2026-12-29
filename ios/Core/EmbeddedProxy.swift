import Foundation

#if canImport(OpenBotProxy)
    import OpenBotProxy
#endif

// Authenticated routes are deliberately separate from a user-provided proxy URL.
enum EmbeddedGateway: String, Codable, Sendable {
    case chatGPT, openAIKey
    static let provider = "https://api.openai.com/v1"
    var label: String { self == .chatGPT ? "ChatGPT plan" : "OpenAI API key" }
}

struct BrowserLogin: Identifiable, Sendable {
    let id: String
    let url: URL
}

struct LoginProof: Sendable {
    let client: String
    let code: String
    let verifier: String
    let nonce: String
    let redirect: String
}

struct VerifiedProfile: Sendable {
    let subject: String
    let email: String
}

protocol SignInHelper: Sendable {
    func begin(host: UUID, client: String?) throws -> BrowserLogin
    func poll(_ login: BrowserLogin) throws -> LoginProof?
    func cancel(_ login: BrowserLogin)
    func verify(_ idToken: String, access: String, proof: LoginProof, keys: Data) throws -> VerifiedProfile
}

struct EmbeddedProxy: SignInHelper {
    private static let invalid = BotError("The on-device proxy returned an invalid response.")

    private static func perform(_ arguments: [String: Any]) throws -> [String: Any] {
        #if canImport(OpenBotProxy)
            let input = try JSONSerialization.data(withJSONObject: arguments)
            guard input.count <= 4 * 1024 * 1024 else { throw BotError("Shorten the request to use GPT.") }
            guard let output = input.withUnsafeBytes({ OpenBotProxyCall($0.baseAddress, Int32(input.count)) })
            else { throw invalid }
            defer { free(output) }
            let data = Data(bytes: output, count: strlen(output))
            guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw invalid
            }
            if let failure = result["error"] as? String {
                switch failure {
                case "identity": throw BotError("Couldn’t verify your ChatGPT identity. Sign in again.")
                case "denied": throw BotError("Account access wasn’t approved.")
                case "expired": throw BotError("Sign-in expired. Start a new sign-in.")
                case "busy": throw BotError("Finish the current sign-in first.")
                case "listener": throw BotError("Couldn’t open the local sign-in callback. Try again.")
                case "conversion", "request": throw BotError("CLIProxyAPI couldn’t prepare this message.")
                default: throw invalid
                }
            }
            return result
        #else
            throw BotError("The on-device proxy is included in the iPhone app.")
        #endif
    }

    static func request(model: String, messages: [[String: String]]) throws -> Data {
        let value = try perform([
            "op": "responses", "model": model,
            "body": ["model": model, "messages": messages, "stream": true] as [String: Any],
        ])
        guard let body = value["body"] as? [String: Any], body["model"] as? String == model,
            body["store"] as? Bool == false, body["stream"] as? Bool == true
        else { throw invalid }
        return try JSONSerialization.data(withJSONObject: body)
    }

    static func adapt(format: WireFormat, model: String, messages: [[String: String]], streaming: Bool) throws
        -> Data
    {
        let operation =
            switch format {
            case .responses: "responses-text"
            case .chat: "chat"
            case .messages: "claude"
            case .gemini: "gemini"
            case .ollama: "ollama"
            }
        let result = try perform([
            "op": operation, "model": model,
            "body": ["messages": messages, "stream": streaming] as [String: Any],
        ])
        guard let body = result["body"] as? [String: Any] else { throw invalid }
        if format == .gemini {
            guard body["contents"] is [Any], body["systemInstruction"] != nil else { throw invalid }
        } else {
            guard body["model"] as? String == model, body["stream"] as? Bool == streaming else { throw invalid }
        }
        return try JSONSerialization.data(withJSONObject: body)
    }

    func begin(host: UUID, client: String?) throws -> BrowserLogin {
        let value = try Self.perform(["op": "begin", "host": host.uuidString, "client": client ?? ""])
        guard let handle = value["handle"] as? String, let raw = value["url"] as? String,
            let url = URL(string: raw), url.scheme == "https", url.host == "auth.openai.com",
            url.user == nil, url.password == nil, url.port == nil, url.path == "/api/accounts/authorize"
        else { throw Self.invalid }
        return BrowserLogin(id: handle, url: url)
    }

    func beginOpenRouter() throws -> BrowserLogin {
        let value = try Self.perform(["op": "openrouter-login"])
        guard let handle = value["handle"] as? String, let raw = value["url"] as? String,
            let url = URL(string: raw), url.scheme == "https", url.host == "openrouter.ai",
            url.user == nil, url.password == nil, url.port == nil, url.path == "/auth"
        else { throw Self.invalid }
        return BrowserLogin(id: handle, url: url)
    }

    func poll(_ login: BrowserLogin) throws -> LoginProof? {
        let result = try Self.perform(["op": "poll", "handle": login.id])
        if result["waiting"] as? Bool == true { return nil }
        guard let client = result["client"] as? String, let code = result["code"] as? String,
            let verifier = result["verifier"] as? String, let nonce = result["nonce"] as? String,
            let redirect = result["redirect"] as? String
        else { throw Self.invalid }
        return LoginProof(client: client, code: code, verifier: verifier, nonce: nonce, redirect: redirect)
    }

    func cancel(_ login: BrowserLogin) {
        _ = try? Self.perform(["op": "cancel", "handle": login.id])
    }

    func verify(_ idToken: String, access: String, proof: LoginProof, keys: Data) throws -> VerifiedProfile {
        let result = try Self.perform([
            "op": "verify", "identity": idToken, "access": access, "nonce": proof.nonce,
            "client": proof.client, "keys": try JSONSerialization.jsonObject(with: keys),
        ])
        guard let subject = result["subject"] as? String, !subject.isEmpty else { throw Self.invalid }
        return VerifiedProfile(subject: subject, email: result["email"] as? String ?? "")
    }
}
