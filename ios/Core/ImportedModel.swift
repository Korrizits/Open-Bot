import Foundation

/// Only the identity and description enter the workspace. Never persist a
/// security-scoped URL, file bookmark, user path, chat template or raw weights.
struct ImportedModel: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let name: String
    let bytes: Int64
    let digest: String
    let architecture: String
    let parameters: UInt64
    let context: Int

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    static func checkedName(_ input: String) throws -> String {
        let name = try input.checked("a model name", limit: 64)
        guard name.utf8.count <= 256,
            !name.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                    || $0.properties.isBidiControl
            })
        else {
            throw BotError("Use a short, single-line name without control characters.")
        }
        return name
    }

    static func checksum(_ input: String) throws -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return nil }
        guard value.utf8.count == 64,
            value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else {
            throw BotError("Enter the publisher’s 64-digit SHA-256 checksum or leave it blank.")
        }
        return value
    }

    func validate() throws {
        guard try Self.checkedName(name) == name, try Self.checksum(digest) == digest,
            bytes > 0, bytes <= LocalModelInspection.byteLimit,
            LocalModelInspection.architectures.contains(architecture),
            (1...LocalModelInspection.parameterLimit).contains(parameters),
            (4096...4_194_304).contains(context)
        else { throw LocalModelInspection.invalid }
    }
}

extension Workspace {
    var importedModels: [ImportedModel] { localFiles ?? [] }

    func validateModelLibrary() throws {
        let files = importedModels
        guard Set(files.map(\.id)).count == files.count,
            Set(files.map(\.digest)).count == files.count,
            Set(files.map(\.name.key)).count == files.count
        else {
            throw BotError("The on-device model list has conflicting entries.")
        }
        for file in files { try file.validate() }
        for room in rooms {
            if case .imported(let file) = room.localModel, !files.contains(file) {
                throw BotError("A bot references a model outside the on-device model list.")
            }
        }
    }

    mutating func keepModel(_ file: ImportedModel) throws {
        try file.validate()
        if let previous = importedModels.first(where: { $0.digest == file.digest }) {
            throw BotError("You already imported this file as \(previous.name).")
        }
        guard !importedModels.contains(where: { $0.id == file.id || $0.name.key == file.name.key }),
            !LocalModel.builtInOptions.contains(where: { $0.name.key == file.name.key }),
            !models.contains(where: { $0.name.key == file.name.key })
        else {
            throw BotError("Choose a different name so you can tell your models apart.")
        }
        localFiles = importedModels + [file]
    }

    mutating func removeModelFile(_ file: ImportedModel) throws {
        guard importedModels.contains(file) else { throw BotError("This model was already removed.") }
        localFiles?.removeAll { $0.id == file.id }
        if localFiles?.isEmpty == true { localFiles = nil }
        for index in rooms.indices where rooms[index].selection == .local(.imported(file)) {
            rooms[index].selection = .local(.qwen)
        }
    }
}
