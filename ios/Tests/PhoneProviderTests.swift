import Foundation
import Testing

@testable import OpenBotCore

private let sampleChat = Generation(
    instructions: "Read carefully.",
    messages: [
        Exchange(role: .user, text: "Hello"), Exchange(role: .assistant, text: "Hi"),
        Exchange(role: .user, text: "Ready?"),
    ])

extension PhoneProvider {
    var sampleLocation: String? {
        switch self {
        case .azure: "sample-resource"
        case .cloudflare: String(repeating: "1", count: 32)
        case .qwenWorkspace: QwenRegion.tokyo.location(workspace: "llm-fixture")
        default: nil
        }
    }
}

@Test(arguments: PhoneProvider.allCases)
func phoneProviderKeepsKeysScopedToExactlyOneDestination(_ provider: PhoneProvider) throws {
    let model = provider.connection(model: "fixture", location: provider.sampleLocation)
    #expect(try model.checked().provider == provider)
    #expect(model.base.hasPrefix("https://"))
    #expect(!model.base.contains("127.0.0.1") && !model.base.contains("localhost"))
    #expect(throws: BotError.self) { try model.request(key: "", generation: sampleChat) }
    let request = try model.request(key: "sample-credential", generation: sampleChat)
    let encoded = try #require(request.httpBody)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("sample-credential"))
    #expect(request.url?.host == URL(string: model.base)?.host)
    #expect(request.url?.absoluteString.contains("sample-credential") == false)
    let field =
        switch provider {
        case .azure: "api-key"
        case .gemini, .vertex: "x-goog-api-key"
        case .anthropic: "x-api-key"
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

@Test func cloudResourceNamesStayInsideThePinnedServiceDomain() throws {
    let amazon = PhoneProvider.aws.connection(model: "demo", location: "eu-west-1")
    let bedrock = try amazon.request(key: "test-only", generation: sampleChat)
    #expect(
        bedrock.url?.absoluteString
            == "https://bedrock-runtime.eu-west-1.amazonaws.com/openai/v1/chat/completions")
    #expect(bedrock.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
    let az = PhoneProvider.azure.connection(model: "deployment", location: "my-test")
    let azure = try az.request(key: "test-only", generation: sampleChat)
    #expect(azure.url?.absoluteString == "https://my-test.openai.azure.com/openai/v1/chat/completions")
    #expect(azure.value(forHTTPHeaderField: "api-key") == "test-only")
    #expect(azure.value(forHTTPHeaderField: "Authorization") == nil)
    for value in [
        "", "-bad", "end-", "abc..com", "user@host", "my.resource", "example.org/path", "q?token",
        "https://evil.test", "ab\\cd", "a%2efake",
    ] {
        for provider in [PhoneProvider.azure, .aws] {
            let model = provider.connection(model: "deployment", location: value)
            #expect(throws: BotError.self) { try model.request(key: "secret", generation: sampleChat) }
        }
    }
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

@Test func workersAIRequiresAnExactAccountAndNeverMovesTheTokenToANewPath() throws {
    let id = String(repeating: "ac01", count: 8)
    let model = PhoneProvider.cloudflare.connection(model: "@cf/model", location: " \(id.uppercased()) ")
    let request = try model.request(key: "example-token", generation: sampleChat)
    #expect(
        request.url?.absoluteString
            == "https://api.cloudflare.com/client/v4/accounts/\(id)/ai/v1/chat/completions")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example-token")
    #expect(model.location == id)
    var edited = model
    edited.location = String(repeating: "7", count: 32)
    #expect(throws: BotError.self) { try edited.request(key: "example", generation: sampleChat) }
    for bad in [
        "", id + "0", String(id.dropFirst()), "x" + String(id.dropLast()),
        "../" + String(id.dropLast(3)), String(repeating: "１", count: 32), id + "/models", id + "?test#",
    ] {
        let choice = PhoneProvider.cloudflare.connection(model: "@cf/model", location: bad)
        #expect(throws: BotError.self) { try choice.checked() }
    }
}

@Test func responsesRoutesAndPublicCatalogsUseTheirOwnService() throws {
    for (provider, endpoint) in [
        (PhoneProvider.kimiCode, "https://api.kimi.ai/coding/v1"),
        (.kimiCodeChina, "https://api.kimi.com/coding/v1"),
        (.perplexityAgent, "https://api.perplexity.ai/v1"),
    ] {
        let connection = provider.connection(model: "demo")
        let request = try connection.request(key: "fixture", generation: sampleChat)
        #expect(connection.format == .responses)
        #expect(request.url?.absoluteString == endpoint + "/responses")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        if provider == .perplexityAgent {
            #expect(try connection.catalogRequest(key: "fixture").url?.absoluteString == endpoint + "/models")
        }
    }
    let choice = PhoneProvider.deepInfra.connection(model: "fixture")
    let catalog = try choice.catalogRequest(key: "never-send")
    #expect(catalog.url?.absoluteString == "https://api.deepinfra.com/v1/openai/models")
    #expect(catalog.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(
        try choice.request(key: "example", generation: sampleChat).url?.absoluteString
            == "https://api.deepinfra.com/v1/openai/chat/completions")
}
