import Foundation
import Testing

@testable import OpenBotCore

private let conversation = Generation(instructions: "Be brief.", messages: [.init(role: .user, text: "Ready?")])

@Test func newChatRoutesSendKeysOnlyToTheirDocumentedHosts() throws {
    let bases: [PhoneProvider: String] = [
        .vercel: "https://ai-gateway.vercel.sh/v1",
        .kimiChina: "https://api.moonshot.cn/v1",
        .nebius: "https://api.tokenfactory.nebius.com/v1",
        .siliconFlow: "https://api.siliconflow.com/v1",
        .miniMaxChina: "https://api.minimax.cn/v1",
        .zhipu: "https://open.bigmodel.cn/api/paas/v4",
        .qwenUS: "https://dashscope-us.aliyuncs.com/compatible-mode/v1",
        .qwenChina: "https://dashscope.aliyuncs.com/compatible-mode/v1",
    ]
    for (provider, base) in bases {
        let selected = provider.connection(model: "demo")
        let request = try selected.request(key: "local-test", generation: conversation)
        #expect(request.url?.absoluteString == base + "/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer local-test")
        let catalog = try selected.catalogRequest(key: "catalog-test")
        #expect(catalog.url?.absoluteString == base + "/models")
        #expect(
            catalog.value(forHTTPHeaderField: "Authorization")
                == (provider == .vercel ? nil : "Bearer catalog-test"))
        var redirected = selected
        redirected.provider = .qwen
        #expect(throws: BotError.self) { try redirected.request(key: "key", generation: conversation) }
    }
}

@Test(arguments: QwenRegion.allCases)
func dedicatedQwenRouteCombinesOneWorkspaceWithAPresetRegion(_ region: QwenRegion) throws {
    let location = region.location(workspace: "  LLM-example4 ")
    let c = PhoneProvider.qwenWorkspace.connection(model: "demo", location: location)
    let base = "https://llm-example4.\(region.rawValue).maas.aliyuncs.com/compatible-mode/v1"
    let request = try c.request(key: "region-key", generation: conversation)
    #expect(request.url?.absoluteString == base + "/chat/completions")
    #expect(try c.catalogRequest(key: "region-key").url?.absoluteString == base + "/models")
    let saved = try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(c))
    #expect(try saved.checked() == c)
    for workspace in [
        "", "-id", "id-", "llm.org", "llm/path", "a@b", String(repeating: "b", count: 64),
        "w%2Fid", "id?query", "owner:port", "a\u{200b}z", "Ｑwen",
    ] {
        let scope = region.location(workspace: workspace)
        let invalid = PhoneProvider.qwenWorkspace.connection(model: "demo", location: scope)
        #expect(throws: BotError.self) { try invalid.checked() }
        #expect(throws: BotError.self) { try invalid.catalogRequest(key: "key") }
    }
    var altered = c
    altered.location = location + ".example.org"
    #expect(throws: BotError.self) { try altered.request(key: "key", generation: conversation) }
}

@Test func publicCatalogUsesPublishedChatCapabilitiesWithoutFilteringCustomServers() throws {
    func list(_ records: String, _ provider: PhoneProvider? = nil) throws -> [String] {
        try ModelCatalog.identifiers(
            in: Data("{\"data\":[\(records)]}".utf8), format: .chat, provider: provider)
    }

    let mixed = """
        {"id":"write","type":"language","modalities":{"input":["text","image"],"output":["text"]}},
        {"id":"paint","type":"image"},{"id":"index","type":"embedding"},
        {"id":"listen","type":"language","modalities":{"input":["audio"],"output":["text"]}},
        {"id":"speak","type":"language","modalities":{"input":["text"],"output":["audio"]}}
        """
    #expect(try list(mixed, .vercel) == ["write"])
    #expect(try list(mixed) == ["index", "listen", "paint", "speak", "write"])
    let tagged = """
        {"id":"model","metadata":{"tags":["chat","vlm","reasoning"]}},
        {"id":"index","metadata":{"tags":["embed"]}},
        {"id":"speak","metadata":{"tags":["tts"]}},
        {"id":"paint","metadata":{"tags":["image-gen"]}},{"id":"legacy"}
        """
    #expect(try list(tagged, .deepInfra) == ["legacy", "model"])
    let routed = """
        {"id":"special","supported_endpoints":["/v1/decisions"]},
        {"id":"text","supported_endpoints":["/v1/chat/completions"]},{"id":"legacy"}
        """
    #expect(try list(routed, .nvidia) == ["legacy", "text"])
    let output = """
        {"id":"art","architecture":{"output_modalities":["image"]}},
        {"id":"model","architecture":{"output_modalities":["text","image"]}}
        """
    #expect(try list(output, .openRouter) == ["model"])
    #expect(try list(output, .huggingFace) == ["model"])
    let ollama = Data(
        #"{"models":[{"model":"a","capabilities":["completion"]},{"model":"b","capabilities":["embedding"]}]}"#
            .utf8)
    #expect(try ModelCatalog.identifiers(in: ollama, format: .ollama, provider: .ollama) == ["a"])
}
