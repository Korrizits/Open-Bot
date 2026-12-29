import Foundation
import Testing

@testable import OpenBotCore

@Test func cliProxyPresetIsOptInAndNeverCleartextOnLAN() throws {
    let model = try #require(Connection.presets.first { $0.name == "CLIProxyAPI" })
    #expect(model.base == "http://127.0.0.1:8317/v1")
    #expect(Workspace().models.isEmpty)
    #expect(Workspace().bots.allSatisfy { $0.modelID == nil })
    var config = model
    config.model = "example"
    config.base = "http://localhost:8317/v1"
    let valid = try config.checked()
    #expect(valid.base == model.base)
    let generation = Generation(instructions: "Test", messages: [.init(role: .user, text: "Hi")])
    #expect(
        try valid.request(key: "", generation: generation).url?.absoluteString == model.base
            + "/chat/completions")
    for invalid in [
        "http://192.168.1.20:8317", "http://127.0.0.1.evil.invalid", "http://0.0.0.0:8317/v1",
        "http://example.local:8317",
    ] {
        config.base = invalid
        #expect(throws: BotError.self) { try config.checked() }
    }
    config.base = "https://proxy.example.org/v1"
    #expect(try config.checked().host == "proxy.example.org")
}

@Test func localToolsNeedNeitherNetworkNorAppleIntelligence() throws {
    let source = "Friday is clear.\nPlease call Robin.\nAction: Schedule delivery.\nWe won the bid."
    let actions = OfflineTool.actions.calculate(source)
    #expect(actions.contains("call Robin"))
    #expect(actions.contains("Schedule delivery"))
    #expect(!actions.contains("Friday is clear"))
    let highlights = OfflineTool.summary.calculate(source)
    #expect(highlights.contains("Key excerpts"))
    #expect(highlights.split(separator: "\n").dropFirst().count == 3)
    #expect(OfflineTool.stats.calculate("yes or no").contains("3 words"))
}

@Test @MainActor func commandsBypassEveryConnection() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try Workshop(disk: WorkspaceDisk(directory: directory))
    let id = try #require(app.state.primaryID)
    let server = Connection(name: "Example", format: .chat, base: "https://example.org", model: "offline-test")
    let remote = try app.addModel(server, key: "")
    try app.selectModel(remote, for: id)
    for text in ["/note This is local", "/summary Give me a short summary. A second sentence.", "/notes"] {
        app.editDraft(id) { $0.text = text }
        let request = try app.prepare(id)
        #expect(request.remote.isEmpty)
        try app.send(request)
        #expect(app.operation(id) == nil)
    }
    #expect(app.room(id)?.posts.last?.text.contains("This is local") == true)
    #expect(app.room(id)?.posts.allSatisfy { !$0.partOfHistory } == true)
    let file = Document(name: "brief", kind: .text, byteCount: 4, text: "Please call Robin.")
    try app.attach(file, bytes: Data("data".utf8), to: id)
    app.editDraft(id) { $0.text = "/actions" }
    try app.send(app.prepare(id))
    #expect(app.room(id)?.posts.last?.text.contains("call Robin") == true)
}
