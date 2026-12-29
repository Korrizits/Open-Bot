import Foundation

// Each built-in is a direct route, never a search path or a fallback. The
// choice is frozen before a credential is saved. In the iPhone app the
// statically linked CLIProxyAPI library converts one common text envelope to
// the selected wire protocol. URLSession alone attaches the credential.
enum PhoneProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case grok = "Grok"
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case gemini = "Gemini"
    case vertex = "Vertex AI Express"
    case openRouter = "OpenRouter"
    case vercel = "Vercel AI Gateway"
    case kimi = "Kimi"
    case kimiChina = "Kimi (China)"
    case kimiCode = "Kimi Code"
    case kimiCodeChina = "Kimi Code (China)"
    case deepSeek = "DeepSeek"
    case deepInfra = "DeepInfra"
    case nebius = "Nebius Token Factory"
    case siliconFlow = "SiliconFlow"
    case meta = "Meta AI"
    case mistral = "Mistral"
    case groq = "Groq"
    case ollama = "Ollama Cloud"
    case perplexity = "Perplexity"
    case perplexityAgent = "Perplexity Agent"
    case together = "Together AI"
    case fireworks = "Fireworks AI"
    case cerebras = "Cerebras"
    case cohere = "Cohere"
    case xai = "xAI"
    case huggingFace = "Hugging Face"
    case nvidia = "NVIDIA NIM"
    case sambaNova = "SambaNova"
    case miniMax = "MiniMax"
    case miniMaxChina = "MiniMax (China)"
    case zhipu = "Zhipu AI (China)"
    case zAI = "Z.AI"
    case qwen = "Alibaba Qwen"
    case qwenChina = "Alibaba Qwen (Beijing)"
    case qwenUS = "Alibaba Qwen (Virginia)"
    case qwenWorkspace = "Alibaba Qwen Workspace"
    case aws = "Amazon Bedrock"
    case azure = "Azure OpenAI"
    case cloudflare = "Cloudflare Workers AI"

    var id: Self { self }

    var base: String {
        switch self {
        case .grok: "https://api.grok.com/v1"
        case .xai: "https://api.x.ai/v1"
        case .openAI: EmbeddedGateway.provider
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .vertex: "https://aiplatform.googleapis.com/v1/publishers/google"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .vercel: "https://ai-gateway.vercel.sh/v1"
        case .kimi: "https://api.moonshot.ai/v1"
        case .kimiChina: "https://api.moonshot.cn/v1"
        case .nebius: "https://api.tokenfactory.nebius.com/v1"
        case .siliconFlow: "https://api.siliconflow.com/v1"
        case .kimiCode: "https://api.kimi.ai/coding/v1"
        case .kimiCodeChina: "https://api.kimi.com/coding/v1"
        case .deepInfra: "https://api.deepinfra.com/v1/openai"
        case .perplexityAgent: "https://api.perplexity.ai/v1"
        case .cloudflare: "https://api.cloudflare.com/client/v4/accounts"
        case .deepSeek: "https://api.deepseek.com"
        case .meta: "https://api.meta.ai/v1"
        case .mistral: "https://api.mistral.ai/v1"
        case .groq: "https://api.groq.com/openai/v1"
        case .ollama: "https://ollama.com"
        case .perplexity: "https://api.perplexity.ai/orchestrator/v1"
        case .together: "https://api.together.ai/v1"
        case .fireworks: "https://api.fireworks.ai/inference/v1"
        case .cerebras: "https://api.cerebras.ai/v1"
        case .cohere: "https://api.cohere.ai/compatibility/v1"
        case .huggingFace: "https://router.huggingface.co/v1"
        case .nvidia: "https://integrate.api.nvidia.com/v1"
        case .sambaNova: "https://api.sambanova.ai/v1"
        case .miniMax: "https://api.minimax.io/v1"
        case .miniMaxChina: "https://api.minimax.cn/v1"
        case .zhipu: "https://open.bigmodel.cn/api/paas/v4"
        case .qwenChina: "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .qwenUS: "https://dashscope-us.aliyuncs.com/compatible-mode/v1"
        case .qwenWorkspace: "https://maas.aliyuncs.com/compatible-mode/v1"
        case .zAI: "https://api.z.ai/api/paas/v4"
        case .qwen: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
        case .aws: "https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1"
        case .azure: "https://openai.azure.com/openai/v1"
        }
    }

    var format: WireFormat {
        switch self {
        case .grok, .openAI, .meta, .kimiCode, .kimiCodeChina, .perplexityAgent: .responses
        case .anthropic: .messages
        case .gemini, .vertex: .gemini
        case .ollama: .ollama
        default: .chat
        }
    }

    var catalog: Bool {
        switch self {
        case .vertex, .meta, .cohere, .aws, .azure, .cloudflare, .kimiCode, .kimiCodeChina: false
        default: true
        }
    }

    var publicCatalog: Bool {
        [.openRouter, .ollama, .huggingFace, .nvidia, .sambaNova, .deepInfra, .vercel].contains(self)
    }

    var locationLabel: String? {
        switch self {
        case .aws: "AWS region"
        case .azure: "Azure resource name"
        case .cloudflare: "Cloudflare account ID"
        case .qwenWorkspace: "Workspace ID"
        default: nil
        }
    }

    var locationDefault: String { self == .aws ? "us-east-1" : "" }

    // Validate user-supplied fields before constructing a service URL. The
    // remaining path and service domain always come from the preset.
    func endpoint(location: String?) -> String? {
        guard locationLabel != nil else { return location == nil ? base : nil }
        let value = location ?? locationDefault
        if self == .qwenWorkspace { return QwenRegion.endpoint(value) }
        if self == .cloudflare {
            guard value.utf8.count == 32,
                value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { return nil }
            return base + "/" + value + "/ai/v1"
        }
        guard (2...63).contains(value.count), value.first != "-", value.last != "-",
            value.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") })
        else { return nil }
        if self == .azure { return "https://\(value).openai.azure.com/openai/v1" }
        guard value.range(of: #"^[a-z]{2}(-[a-z]+){1,3}-[0-9]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return "https://bedrock-runtime.\(value).amazonaws.com/openai/v1"
    }

    func connection(name: String = "", model: String = "", streams: Bool = true, location: String? = nil)
        -> Connection
    {
        let suffix = locationLabel == nil ? nil : (location?.trimmed.lowercased() ?? locationDefault)
        return Connection(
            name: name.trimmed.isEmpty ? rawValue : name.trimmed, format: format,
            base: endpoint(location: suffix) ?? base, model: model.trimmed, streams: streams,
            provider: self, location: suffix)
    }
}
