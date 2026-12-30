import Foundation

enum LocalModel: Hashable, Codable, Sendable {
    case automatic
    case apple
    case qwen
    case qwen15
    case imported(ImportedModel)

    static let builtInOptions: [Self] = [.automatic, .apple, .qwen, .qwen15]

    // Keep the existing single-string representation for older workspaces.
    // File choices carry their exact identity, so removing and reimporting
    // another file under the same name cannot silently redirect a bot.
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let raw = try? value.decode(String.self) {
            switch raw {
            case "automatic": self = .automatic
            case "apple": self = .apple
            case "qwen": self = .qwen
            case "qwen15": self = .qwen15
            default:
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown model selection.")
            }
        } else {
            self = .imported(try value.decode(ImportedModel.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .automatic: try value.encode("automatic")
        case .apple: try value.encode("apple")
        case .qwen: try value.encode("qwen")
        case .qwen15: try value.encode("qwen15")
        case .imported(let file): try value.encode(file)
        }
    }

    var name: String {
        switch self {
        case .automatic: "On device"
        case .apple: "Apple Intelligence"
        case .qwen: "Qwen 2.5"
        case .qwen15: "Qwen 2.5 1.5B"
        case .imported(let file): file.name
        }
    }

    var detail: String {
        switch self {
        case .automatic:
            "Uses the built-in Qwen model if Apple Intelligence is unavailable or doesn’t start within 20 seconds. Both run on this iPhone."
        case .apple:
            "Only Apple Intelligence will answer. Its on-device model must be ready."
        case .qwen:
            "Qwen 2.5 0.5B runs offline on this iPhone, even with Apple Intelligence turned off. It works best with short requests."
        case .imported(let file):
            "\(file.architecture) · \(file.sizeLabel). Runs the copy you imported on this iPhone. No fallback to another model."
        case .qwen15:
            "The larger Qwen 2.5 Instruct model runs on this iPhone. Download it once in Models. It needs more memory and may answer more slowly."
        }
    }
}

enum ModelSelection: Equatable, Hashable, Sendable {
    case local(LocalModel)
    case connection(UUID)
}

extension Room {
    // A missing field in a previous workspace means the original on-device
    // choice. Local models never acquire an endpoint or a Keychain item.
    var selection: ModelSelection {
        get {
            if let modelID { return .connection(modelID) }
            return .local(localModel ?? .automatic)
        }
        set {
            switch newValue {
            case .local(let model):
                modelID = nil
                localModel = model == .automatic ? nil : model
            case .connection(let id):
                modelID = id
                localModel = nil
            }
        }
    }
}
