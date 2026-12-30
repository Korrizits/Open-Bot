import Foundation
import Testing

@testable import OpenBotCore

private let requestText = Generation(
    instructions: "Be concise.",
    messages: [
        Exchange(role: .user, text: "Hello"),
        Exchange(role: .assistant, text: "Hi"),
        Exchange(role: .user, text: "What is 7 plus 4?"),
    ])

private func decode(_ source: String, type: String = "text/event-stream", limit: Int = 4096) throws -> String {
    var parser = StreamDecoder(contentType: type, streaming: true, limit: limit)
    for byte in source.utf8 { try parser.push(byte) }
    return try parser.finish()
}

@Test(arguments: WireFormat.allCases)
func providerRequest(_ format: WireFormat) throws {
    let connection = Connection(
        name: "Example", format: format, base: "https://example.org/v1/" + format.suffix + "/",
        model: "my-test-model", hasKey: true)
    let request = try connection.request(key: "test-key", generation: requestText)
    let suffix = format == .gemini ? "models/my-test-model:streamGenerateContent?alt=sse" : format.suffix
    #expect(request.url?.absoluteString == "https://example.org/v1/" + suffix)
    #expect(request.httpMethod == "POST")
    let body = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    if format == .gemini {
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(json["model"] == nil && json["stream"] == nil)
        let items = try #require(json["contents"] as? [[String: Any]])
        #expect(items.compactMap { $0["role"] as? String } == ["user", "model", "user"])
        #expect((items.last?["parts"] as? [[String: String]])?.first?["text"] == "What is 7 plus 4?")
        return
    }
    #expect(json["model"] as? String == connection.model)
    #expect(json["stream"] as? Bool == true)
    let messages = try #require((json["input"] ?? json["messages"]) as? [[String: String]])
    #expect(messages.last?["content"] == "What is 7 plus 4?")
    if format == .messages {
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(json["system"] as? String == requestText.instructions)
    } else {
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        if format == .responses {
            #expect(json["store"] as? Bool == false)
            #expect(json["instructions"] as? String == requestText.instructions)
        } else {
            #expect(messages.first?["role"] == "system")
        }
    }
    #expect(!String(decoding: try JSONEncoder().encode(connection), as: UTF8.self).contains("test-key"))
}

@Test(arguments: [
    "http://example.org/v1", "file:///x", "https://example.org/a?key=secret",
    "https://example.org/#x", "https://example.org:0",
    "https://example.org:65536", "https://example.org/../dest", "https://example.org/%2E%2E/dest",
    "https://example.org/x\nUser-Agent:", "https://example.org\\@host.net", "https:///",
])
func invalidEndpoints(_ value: String) {
    let model = Connection(name: "test", format: .chat, base: value, model: "demo")
    #expect(throws: BotError.self) { try model.checked() }
}

@Test func invalidKey() {
    #expect(throws: BotError.self) { try Connection.checkedKey("a\r\nX-Extra: injection") }
    #expect(throws: BotError.self) { try Connection.checkedKey(String(repeating: "x", count: 8192)) }
}

@Test func streamingChatUnicodeAndTermination() throws {
    let payload = [
        ": keepalive", "event: message", "data: {\"choices\":[{\"delta\":{\"content\":\"🌅\"}}]}", "",
        "data: {\"choices\":[", "data: {\"delta\":{\"content\":\" dawn\"}}]}", "", "data: [DONE]", "",
        "data: {\"error\":\"ignore after done\"}", "",
    ].joined(separator: "\r\n")
    #expect(try decode(payload) == "🌅 dawn")
}

@Test func allResponseFormats() throws {
    #expect(
        try decode(
            """
            data: {"type":"response.output_text.delta","delta":"Fine"}

            data: {"type":"response.completed","response":{"output":[{"content":[{"type":"output_text","text":"Fine"}]}]}}
            """) == "Fine")
    #expect(
        try decode(
            """
            data: {"type":"content_block_delta","delta":{"thinking":"hidden"}}

            data: {"type":"content_block_delta","delta":{"text":"Hi"}}
            """) == "Hi")
    #expect(
        try decode(
            """
            {"message":{"content":"Hello"},"done":false}
            {"message":{"content":"!"},"done":true}
            """, type: "application/x-ndjson") == "Hello!")
    #expect(
        try decode(
            """
            {"output":[
            {"content":[{"type":"output_text","text":"Hello"}]}
            ]}
            """, type: "application/json") == "Hello")
    #expect(
        try decode(
            #"{"content":[{"type":"thinking","text":"hidden"},{"type":"text","text":"ok"}]}"#,
            type: "application/json") == "ok")
}

@Test(arguments: [
    #"{"choices":[{"message":{"content":"Partial"},"finish_reason":"length"}]}"#,
    #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output_text":"Partial"}"#,
    #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"Partial"}]}"#,
    #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"Partial"}]}}]}"#,
    #"{"message":{"content":"Partial"},"done":true,"done_reason":"length"}"#,
])
func plainTokenLimitRetainsTextButFails(_ payload: String) throws {
    var decoder = StreamDecoder(contentType: "application/json", streaming: false)
    for byte in payload.utf8 { try decoder.push(byte) }
    #expect(throws: BotError("The provider stopped before finishing. Ask for a shorter reply.")) {
        try decoder.finish()
    }
    #expect(decoder.text == "Partial")
    #expect(decoder.ended)
}

@Test(arguments: [
    """
    data: {"choices":[{"delta":{"content":"Part"}}]}

    data: {"choices":[{"delta":{"content":"ial"},"finish_reason":"length"}]}
    """,
    """
    data: {"type":"response.output_text.delta","delta":"Partial"}

    data: {"type":"response.incomplete","response":{"output_text":"Partial","status":"incomplete"}}
    """,
    """
    data: {"type":"content_block_delta","delta":{"text":"Partial"}}

    data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}
    """,
    """
    data: {"candidates":[{"content":{"parts":[{"text":"secret","thought":true},{"text":"Part"}]}}]}

    data: {"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"ial"}]}}]}
    """,
    """
    {"message":{"content":"Partial"},"done":false}
    {"done":true,"done_reason":"length"}
    """,
])
func streamedTokenLimitIsTerminal(_ payload: String) throws {
    var decoder = StreamDecoder(contentType: "text/event-stream", streaming: true)
    for byte in (payload + "\n\n").utf8 { try decoder.push(byte) }
    #expect(decoder.ended)
    for byte in "data: {\"type\":\"response.completed\"}\n\n".utf8 { try decoder.push(byte) }
    #expect(throws: BotError("The provider stopped before finishing. Ask for a shorter reply.")) {
        try decoder.finish(requireCompletion: true)
    }
    #expect(decoder.text == "Partial")
}

@Test(arguments: [
    #"{"status":"incomplete","error":{"message":"secret-key"},"output_text":"private"}"#,
    """
    {"type":"response.incomplete","response":{"error":{"message":"secret-key"},"output_text":"private"}}
    """,
])
func incompleteResponsesNeverExposeErrorDetails(_ payload: String) throws {
    var decoder = StreamDecoder(contentType: "application/json", streaming: false)
    for byte in payload.utf8 { try decoder.push(byte) }
    #expect(throws: BotError("The provider couldn’t finish. Check the input length and model settings.")) {
        try decoder.finish()
    }
    #expect(decoder.text.isEmpty)
}

@Test func filteredResponsesDoNotExposeTheirOutput() throws {
    let payload = """
        {"status":"incomplete","incomplete_details":{"reason":"content_filter"},"output_text":"private"}
        """
    var decoder = StreamDecoder(contentType: "application/json", streaming: false)
    for byte in payload.utf8 { try decoder.push(byte) }
    #expect(throws: BotError("The selected model declined this request.")) { try decoder.finish() }
    #expect(decoder.text.isEmpty)
}

@Test func invalidReplies() throws {
    #expect(throws: BotError.self) { try decode(#"data: {"choices":[]}"#) }
    #expect(throws: BotError.self) { try decode("data: nope") }
    #expect(throws: BotError.self) { try decode(String(repeating: "s", count: 32), limit: 31) }
    do {
        _ = try decode(#"data: {"error":{"message":"secret-key"}}"#)
        Issue.record("Expected a sanitized provider error")
    } catch {
        #expect(!error.localizedDescription.contains("secret-key"))
    }
}

@Test func localHistoryBudget() throws {
    #expect(try requestText.localPrompt().contains("Earlier conversation"))
    #expect(try requestText.localPrompt(historyBudget: 5) == "What is 7 plus 4?")
    let large = Generation(
        instructions: "Test", messages: [.init(role: .user, text: String(repeating: "a", count: 10000))])
    #expect(throws: BotError.self) { try large.localPrompt() }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["OPENBOT_IOS_APPLE"] == "1"))
func liveAppleIntelligence() async throws {
    let prompt = Generation(
        instructions: "Answer in digits only.", messages: [.init(role: .user, text: "What is 7 plus 4?")],
        localModel: .apple)
    let result = try await ModelDriver().complete(prompt, with: nil) { _ in }
    #expect(result.contains("11"))
}

@Test func rejectsEmbeddedCredentials() throws {
    var parts = try #require(URLComponents(string: "https://example.org"))
    parts.user = "sample-user"
    parts.password = "placeholder"
    let address = try #require(parts.string)
    let model = Connection(name: "test", format: .chat, base: address, model: "demo")
    #expect(throws: BotError.self) { try model.checked() }
}
@Test func unavailableModelAssetsAreDistinguishedFromOtherErrors() {
    let missing = NSError(domain: "com.apple.UnifiedAssetFramework", code: 5000)
    let wrapped = NSError(domain: "Fixture", code: 1, userInfo: [NSUnderlyingErrorKey: missing])
    let group = NSError(domain: "Fixture", code: 2, userInfo: [NSMultipleUnderlyingErrorsKey: [wrapped]])
    #expect(OnDeviceStatus.missingAssets(missing))
    #expect(OnDeviceStatus.missingAssets(group))
    let catalog = NSError(domain: "ModelManagerServices.ModelManagerError", code: 1026)
    let generation = NSError(
        domain: "FoundationModels.LanguageModelSession.GenerationError", code: -1,
        userInfo: [NSMultipleUnderlyingErrorsKey: [catalog]])
    #expect(OnDeviceStatus.missingAssets(generation))
    #expect(!OnDeviceStatus.missingAssets(NSError(domain: "Provider", code: 1026)))
    #expect(!OnDeviceStatus.missingAssets(NSError(domain: "Provider", code: 5000)))
    #expect(!OnDeviceStatus.missingAssets(CancellationError()))
    #expect(!OnDeviceStatus.missingAssets(BotError("Arbitrary model error")))
}

@Test func catalogFetchIsExplicitAndHasNoPrompt() throws {
    let initial = Connection.externalProxy
    #expect(initial.model.isEmpty)
    #expect(throws: BotError.self) { try initial.checked() }
    let first = try initial.catalogRequest(key: "local-demo")
    #expect(first.httpMethod == "GET")
    #expect(first.url?.absoluteString == "http://127.0.0.1:8317/v1/models")
    #expect(first.httpBody == nil)
    #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer local-demo")
    var other = Connection(name: "", format: .messages, base: "https://example.org/v1/messages/", model: "")
    let messages = try other.catalogRequest(key: "anthropic-demo")
    #expect(messages.url?.path == "/v1/models")
    #expect(messages.value(forHTTPHeaderField: "x-api-key") == "anthropic-demo")
    #expect(messages.value(forHTTPHeaderField: "Authorization") == nil)
    other.format = .ollama
    other.base = "http://localhost:11434/api/chat"
    #expect(try other.catalogRequest(key: "").url?.absoluteString == "http://127.0.0.1:11434/api/tags")
    other.base = "http://example.org/v1"
    #expect(throws: BotError.self) { try other.catalogRequest(key: "") }
}

@Test func catalogFiltersAndLimitsUntrustedNames() throws {
    let data = Data(
        #"{"data":[{"id":"ok"},{"id":"ok"},{"id":"bad\nline"},{"id":"a\u202eb"},{"id":""},{"id":" test "}],"other":"private"}"#
            .utf8)
    #expect(try ModelCatalog.identifiers(in: data, format: .chat) == ["ok"])
    #expect(throws: BotError.self) { try ModelCatalog.identifiers(in: data, format: .ollama) }
    #expect(throws: BotError.self) {
        try ModelCatalog.identifiers(in: Data(repeating: 0, count: ModelCatalog.limit + 1), format: .chat)
    }
    let tooMany = try JSONSerialization.data(withJSONObject: ["data": (0...4096).map { ["id": "bot-\($0)"] }])
    #expect(throws: BotError.self) { try ModelCatalog.identifiers(in: tooMany, format: .messages) }
}
