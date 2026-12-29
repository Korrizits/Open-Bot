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
    case kimi = "Kimi"
    case deepSeek = "DeepSeek"
    case meta = "Meta AI"
    case mistral = "Mistral"
    case groq = "Groq"
    case ollama = "Ollama Cloud"
    case perplexity = "Perplexity"
    case together = "Together AI"
    case fireworks = "Fireworks AI"
    case cerebras = "Cerebras"
    case cohere = "Cohere"
    case xai = "xAI"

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
        case .kimi: "https://api.moonshot.ai/v1"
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
        }
    }

    var format: WireFormat {
        switch self {
        case .grok, .openAI, .meta: .responses
        case .anthropic: .messages
        case .gemini, .vertex: .gemini
        case .ollama: .ollama
        default: .chat
        }
    }

    var catalog: Bool {
        switch self {
        case .vertex, .meta, .cohere: false
        default: true
        }
    }

    var publicCatalog: Bool {
        self == .openRouter || self == .ollama
    }

    func connection(name: String = "", model: String = "", streams: Bool = true) -> Connection {
        Connection(
            name: name.trimmed.isEmpty ? rawValue : name.trimmed, format: format, base: base,
            model: model.trimmed, streams: streams, provider: self)
    }
}
