import CryptoKit
import Foundation
import Testing

@testable import OpenBotCore

private struct GGUFDirectory {
    let base = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var disk: WorkspaceDisk { WorkspaceDisk(directory: base.appending(path: "Workspace")) }
    var imports: URL { disk.directory.appending(path: "Models/Imported") }
    var source: URL { base.appending(path: "external-source-name.gguf") }
    var bytes: Data { GGUFExample().bytes() }
    var digest: String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }

    init() throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try bytes.write(to: source)
    }
    func clean() { try? FileManager.default.removeItem(at: base) }
    func copies() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: imports.path) }
}

@Test func importedWeightsUseOnlyVerifiedPrivateBytesAndNeverFollowTheOriginal() async throws {
    let f = try GGUFDirectory()
    defer { f.clean() }
    let store = ModelFileStore(disk: f.disk)
    let file = try await store.copy(
        from: f.source, name: "  Field notes  ", expectedChecksum: " \(f.digest.uppercased())\n")
    #expect(file.name == "Field notes")
    #expect(file.digest == f.digest)
    #expect(file.bytes == Int64(f.bytes.count))
    try Data("replacement".utf8).write(to: f.source)
    let copy = try await store.verifiedURL(for: file)
    #expect(copy.lastPathComponent == file.id.uuidString + ".gguf")
    #expect(try Data(contentsOf: copy) == f.bytes)
    var corrupted = f.bytes
    corrupted[corrupted.endIndex - 1] = 12
    try corrupted.write(to: copy)
    await #expect(throws: BotError.self) { try await store.verifiedURL(for: file) }
    try Data().write(to: copy)
    await #expect(throws: BotError.self) { try await store.verifiedURL(for: file) }
    try await store.discard(file)
    await #expect(throws: BotError.self) { try await store.verifiedURL(for: file) }
    #expect(try f.copies().isEmpty)
    #expect(try Data(contentsOf: f.source) == Data("replacement".utf8))
}

@Test func badImportsAndCancellationCleanUpPartialsAndRejectSymlinks() async throws {
    let f = try GGUFDirectory()
    defer { f.clean() }
    let store = ModelFileStore(disk: f.disk)
    let link = f.base.appending(path: "alias.gguf")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.source)
    for candidate in [
        link, URL(string: "https://example.org/file.gguf")!, f.base, f.base.appending(path: "missing.gguf"),
    ] {
        await #expect(throws: BotError.self) { try await store.copy(from: candidate, name: "Model") }
    }
    for checksum in ["not a digest", String(repeating: "z", count: 64), String(repeating: "0", count: 64)] {
        await #expect(throws: BotError.self) {
            try await store.copy(from: f.source, name: "Model", expectedChecksum: checksum)
        }
    }
    for name in ["", "Two\nnames", "Danger\u{202E}123", String(repeating: "a", count: 65)] {
        await #expect(throws: BotError.self) { try await store.copy(from: f.source, name: name) }
    }
    let task = Task {
        try await store.copy(from: f.source, name: "Cancel") { _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    try Data("not a model".utf8).write(to: f.source)
    await #expect(throws: BotError.self) { try await store.copy(from: f.source, name: "Wrong file") }
    #expect(try f.copies().isEmpty)
}

@Test @MainActor func importedModelsStayLocalPerBotAndOutliveRestarts() async throws {
    let f = try GGUFDirectory()
    defer { f.clean() }
    let app = try Workshop(disk: f.disk)
    let first = try #require(app.state.primaryID)
    let other = Room(name: "Trail")
    try app.saveProfile(other, creating: true)
    let file = try await app.importModel(f.source, name: "River")
    #expect(app.room(first)?.selection == .local(.automatic))
    try app.selectModel(.local(.imported(file)), for: first)
    #expect(app.room(first)?.modelID == nil)
    let stale = try #require(app.room(first))
    try app.change { $0.edit(first) { $0.draft.text = "My unfinished message" } }
    let reopened = try Workshop(disk: f.disk)
    #expect(reopened.state.importedModels == [file])
    #expect(reopened.room(first)?.selection == .local(.imported(file)))
    #expect(reopened.room(other.id)?.selection == .local(.automatic))
    #expect(reopened.state.models.isEmpty)
    let json = String(decoding: try JSONEncoder().encode(reopened.state), as: UTF8.self)
    #expect(!json.contains(f.base.path))
    #expect(!json.contains("external-source-name"))
    #expect(!json.contains("tokenizer"))
    await #expect(throws: BotError.self) { try await reopened.importModel(f.source, name: "Same bytes") }
    #expect(try f.copies().count == 1)
    try await reopened.removeImportedModel(file)
    #expect(reopened.room(first)?.selection == .local(.qwen))
    #expect(reopened.room(first)?.draft.text == "My unfinished message")
    #expect(reopened.room(other.id)?.selection == .local(.automatic))
    #expect(try f.copies().isEmpty)
    #expect(try Data(contentsOf: f.source) == f.bytes)
    #expect(throws: BotError.self) { try reopened.saveProfile(stale, creating: false) }
    let fresh = try f.disk.load()
    #expect(fresh.importedModels.isEmpty)
    #expect(fresh.room(first)?.selection == .local(.qwen))
}

@Test @MainActor func modelRemovalDoesNotLoseWeightsWhenWorkspaceCannotBeWritten() async throws {
    let f = try GGUFDirectory()
    defer { f.clean() }
    let app = try Workshop(disk: f.disk)
    let first = try #require(app.state.primaryID)
    let item = try await app.importModel(f.source, name: "River")
    try app.selectModel(.local(.imported(item)), for: first)
    let index = f.disk.directory.appending(path: "workspace.json")
    try FileManager.default.moveItem(at: index, to: f.base.appending(path: "backup.json"))
    try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
    await #expect(throws: (any Error).self) { try await app.removeImportedModel(item) }
    #expect(app.state.importedModels == [item])
    #expect(app.room(first)?.selection == .local(.imported(item)))
    #expect(try f.copies().count == 1)
}

@Test func existingLocalSelectionsRetainTheirOriginalEncoding() throws {
    for (name, model) in zip(["automatic", "apple", "qwen", "qwen15"], LocalModel.builtInOptions) {
        let data = Data("\"\(name)\"".utf8)
        #expect(try JSONDecoder().decode(LocalModel.self, from: data) == model)
        #expect(try JSONEncoder().encode(model) == data)
    }
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(LocalModel.self, from: Data("\"missing\"".utf8))
    }
}

@Test func interruptedModelCopiesAreCleanedUpOnlyInsideTheModelFolder() async throws {
    let f = try GGUFDirectory()
    defer { f.clean() }
    let store = ModelFileStore(disk: f.disk)
    let approved = try await store.copy(from: f.source, name: "Keep")
    _ = try await store.copy(from: f.source, name: "Orphaned")
    let unfinished = f.imports.appending(path: UUID().uuidString + ".part")
    try Data().write(to: unfinished)
    let unrelated = f.imports.appending(path: "Other.gguf")
    try Data().write(to: unrelated)
    store.recover(keeping: [approved])
    #expect(try Set(f.copies()) == Set([approved.id.uuidString + ".gguf", unrelated.lastPathComponent]))
    _ = try await store.verifiedURL(for: approved)
}
