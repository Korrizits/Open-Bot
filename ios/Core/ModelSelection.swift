import Foundation

enum LocalModel: String, Codable, Sendable, CaseIterable {
    case automatic
    case apple
    case qwen
    case qwen15

    var name: String {
        switch self {
        case .automatic: "On device"
        case .apple: "Apple Intelligence"
        case .qwen: "Qwen 2.5"
        case .qwen15: "Qwen 2.5 1.5B"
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
