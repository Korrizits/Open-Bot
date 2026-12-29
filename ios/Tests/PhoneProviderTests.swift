import Foundation
import Testing

@testable import OpenBotCore

private let sampleChat = Generation(
    instructions: "Read carefully.",
    messages: [
        Exchange(role: .user, text: "Hello"), Exchange(role: .assistant, text: "Hi"),
        Exchange(role: .user, text: "Ready?"),
    ])

@Test(arguments: PhoneProvider.allCases)
func phoneProviderKeepsKeysScopedToExactlyOneDestination(_ provider: PhoneProvider) throws {
    let model = provider.connection(model: "fixture")
    #expect(try model.checked().provider == provider)
    #expect(model.base.hasPrefix("https://"))
    #expect(!model.base.contains("127.0.0.1") && !model.base.contains("localhost"))
    #expect(throws: BotError.self) { try model.request(key: "", generation: sampleChat) }
    let request = try model.request(key: "sample-credential", generation: sampleChat)
    let encoded = try #require(request.httpBody)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("sample-credential"))
    #expect(request.url?.host == URL(string: provider.base)?.host)
    #expect(request.url?.absoluteString.contains("sample-credential") == false)
    let field =
        switch model.format {
        case .gemini: "x-goog-api-key"
        case .messages: "x-api-key"
        default: "Authorization"
        }
    #expect(request.value(forHTTPHeaderField: field)?.hasSuffix("sample-credential") == true)
    if provider.catalog {
        let catalog = try model.catalogRequest(key: "sample-credential")
        #expect(catalog.httpMethod == "GET" && catalog.httpBody == nil)
        #expect(catalog.url?.host == request.url?.host)
        if provider.publicCatalog {
            #expect(catalog.value(forHTTPHeaderField: field) == nil)
            #expect(try model.catalogRequest(key: "").url == catalog.url)
        } else {
            #expect(catalog.value(forHTTPHeaderField: field) == request.value(forHTTPHeaderField: field))
            #expect(throws: BotError.self) { try model.catalogRequest(key: "") }
        }
    } else {
        #expect(throws: BotError.self) { try model.catalogRequest(key: "sample-credential") }
    }
    var altered = model
    altered.base = "https://example.org/v1"
    #expect(throws: BotError.self) { try altered.request(key: "sample-credential", generation: sampleChat) }
    #expect(throws: BotError.self) { try altered.catalogRequest(key: "sample-credential") }
    altered = model
    altered.format = provider.format == .chat ? .messages : .chat
    #expect(throws: BotError.self) { try altered.checked() }
}

@Test func nativeGoogleRequestsKeepModelAndKeyOutOfUserContent() throws {
    let model = PhoneProvider.gemini.connection(model: "models/test-model.123", streams: false)
    let request = try model.request(key: "google-demo", generation: sampleChat)
    #expect(
        request.url?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/test-model.123:generateContent")
    #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "google-demo")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let bytes = try #require(request.httpBody)
    let raw = String(decoding: bytes, as: UTF8.self)
    #expect(raw.contains("systemInstruction"))
    #expect(!raw.contains("test-model") && !raw.contains("google-demo"))
    let vertex = PhoneProvider.vertex.connection(model: "fixture")
    #expect(
        try vertex.request(key: "test", generation: sampleChat).url?.absoluteString
            == "https://aiplatform.googleapis.com/v1/publishers/google/models/fixture:streamGenerateContent?alt=sse"
    )
    for name in ["../private", "models/../path", "/spaces", "bad:method", "model?key=bad", "123", "models/"] {
        #expect(throws: BotError.self) { try PhoneProvider.gemini.connection(model: name).checked() }
    }
}

@Test func googleCatalogAndStreamingExcludeUnsupportedModelsAndThoughts() throws {
    let records = Data(
        #"{"models":[{"name":"models/demo","supportedGenerationMethods":["generateContent"]},{"name":"models/embedding","supportedGenerationMethods":["embedContent"]},{"name":"unexpected"},{"name":"models/a/b"}]}"#
            .utf8)
    #expect(try ModelCatalog.identifiers(in: records, format: .gemini) == ["demo"])
    let parts = [
        #"data: {"candidates":[{"content":{"parts":[{"text":"hidden","thought":true},{"text":"Test "}]}}]}"#,
        #"data: {"candidates":[{"content":{"parts":[{"text":"🧭"}]},"finishReason":"STOP"}]}"#,
    ]
    var decoder = StreamDecoder(contentType: "text/event-stream", streaming: true)
    for b in (parts.joined(separator: "\n\n") + "\n\n").utf8 { try decoder.push(b) }
    #expect(try decoder.finish() == "Test 🧭")
    var blocked = StreamDecoder(contentType: "application/json", streaming: false)
    for b in #"{"promptFeedback":{"blockReason":"SAFETY"}}"#.utf8 { try blocked.push(b) }
    #expect(throws: BotError.self) { try blocked.finish() }
}
