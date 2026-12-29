import Foundation
import Testing

@testable import OpenBotCore

private final class TestModelKeys: ModelKeys, @unchecked Sendable {
    private var storage: [KeySlot: String] = [:]
    private var unavailable = false
    private let lock = NSLock()
    var slots: Set<KeySlot> { lock.withLock { Set(storage.keys) } }
    func failRemovals(_ value: Bool) { lock.withLock { unavailable = value } }
    func save(_ key: String, id: KeySlot) throws {
        try lock.withLock {
            guard storage[id] == nil, !key.isEmpty else { throw BotError("Existing credential.") }
            storage[id] = key
        }
    }
    func read(_ id: KeySlot) throws -> String {
        try lock.withLock {
            guard let key = storage[id] else { throw BotError("Missing credential.") }
            return key
        }
    }
    func remove(_ id: KeySlot) throws {
        try lock.withLock {
            if unavailable { throw BotError("Keychain is locked.") }
            storage[id] = nil
        }
    }
}

@MainActor @Test func credentialReplacementKeepsBotAndInvalidatesReviewedSend() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let keys = TestModelKeys()
    let disk = WorkspaceDisk(directory: root)
    let app = try Workshop(disk: disk, secrets: keys)
    let bot = try #require(app.state.primaryID)
    let connection = PhoneProvider.anthropic.connection(name: "Writer", model: "example")
    let id = try app.addModel(connection, key: "starter-secret", assignTo: bot)
    let original = try #require(app.state.model(id))
    #expect(original.keySlot.account == id.uuidString)
    app.editDraft(bot) { $0.text = "Keep this unsent." }
    let previous = try app.prepare(bot)
    let current = try app.replaceKey(for: original, with: "another-secret")
    #expect(current.id == id)
    #expect(current.keySlot != original.keySlot)
    #expect(current.base == original.base)
    #expect(current.model == original.model)
    #expect(keys.slots == Set([current.keySlot]))
    #expect(try keys.read(current.keySlot) == "another-secret")
    #expect(throws: BotError.self) { try app.send(previous, approved: true) }
    #expect(app.room(bot)?.draft.text == "Keep this unsent.")
    #expect(app.room(bot)?.posts.isEmpty == true)
    #expect(app.room(bot)?.modelID == id)
    #expect(throws: BotError.self) { _ = try app.replaceKey(for: original, with: "invalid") }
    #expect(throws: BotError.self) { _ = try app.replaceKey(for: current, with: "invalid key") }
    #expect(throws: BotError.self) {
        _ = try app.replaceKey(for: current, with: "invalid", until: .distantFuture)
    }
    let json = try String(contentsOf: root.appendingPathComponent("workspace.json"), encoding: .utf8)
    #expect(!json.contains("starter-secret") && !json.contains("another-secret"))
    let loaded = try Workshop(disk: disk, secrets: keys)
    #expect(loaded.state.model(id) == current)
    #expect(loaded.room(bot)?.modelID == id)
    try loaded.removeModel(id)
    #expect(keys.slots.isEmpty)
    #expect(loaded.room(bot)?.modelID == nil)
}

@MainActor @Test func credentialChangeRollsBackStagingWhenTheWorkspaceDoesNotSave() throws {
    let parent = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: parent) }
    let disk = WorkspaceDisk(directory: parent.appendingPathComponent("app"))
    let keys = TestModelKeys()
    let app = try Workshop(disk: disk, secrets: keys)
    let id = try app.addModel(PhoneProvider.openAI.connection(model: "sample"), key: "old")
    let current = try #require(app.state.model(id))
    let archive = parent.appendingPathComponent("original")
    try FileManager.default.moveItem(at: disk.directory, to: archive)
    try Data("block".utf8).write(to: disk.directory)
    #expect(throws: (any Error).self) { _ = try app.replaceKey(for: current, with: "new") }
    #expect(throws: (any Error).self) { try app.removeModel(id) }
    #expect(app.state.model(id) == current)
    #expect(keys.slots == Set([current.keySlot]))
    #expect(try keys.read(current.keySlot) == "old")
}

@MainActor @Test func credentialCleanupCanRetryWhenKeychainIsUnlocked() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = WorkspaceDisk(directory: root)
    let keys = TestModelKeys()
    let app = try Workshop(disk: disk, secrets: keys)
    let id = try app.addModel(PhoneProvider.grok.connection(model: "sample"), key: "before")
    let prior = try #require(app.state.model(id))
    keys.failRemovals(true)
    let updated = try app.replaceKey(for: prior, with: "after")
    #expect(app.error != nil)
    #expect(keys.slots == Set([prior.keySlot, updated.keySlot]))
    #expect(app.state.retiredKeys == [prior.keySlot])
    // A damaged cleanup queue must not be able to remove the active key.
    try app.change { $0.retiredKeys?.append(updated.keySlot) }
    keys.failRemovals(false)
    let recovered = try Workshop(disk: disk, secrets: keys)
    #expect(recovered.state.retiredKeys == nil)
    #expect(keys.slots == Set([updated.keySlot]))
    #expect(try keys.read(updated.keySlot) == "after")
}

@Test func credentialExpiryPreventsAnAuthenticatedInferenceButKeepsThePublicListUsable() throws {
    var route = PhoneProvider.huggingFace.connection(model: "sample")
    route.keyExpiration = .distantPast
    #expect(throws: BotError.self) {
        _ = try route.request(key: "expired", generation: ConnectionCheck.request)
    }
    let catalog = try route.catalogRequest(key: "expired")
    #expect(catalog.value(forHTTPHeaderField: "Authorization") == nil)
    route.keyExpiration = .distantFuture
    let request = try route.request(key: "valid", generation: ConnectionCheck.request)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer valid")
    #expect(request.url?.host == "router.huggingface.co")
}
