import Foundation
import Testing

@testable import OpenBotCore

@Test func cliProxyPresetIsOptInAndNeverCleartextOnLAN() throws {
    let model = Connection.externalProxy
    #expect(Connection.presets.first?.base == "")
    #expect(Connection.presets.first?.format == .chat)
    #expect(Connection.presets.last == model)
    #expect(Connection.presets.filter { $0.base.contains("127.0.0.1") } == [model])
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

@Test @MainActor func localModelsArePerBotAndNeverNeedApproval() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let disk = WorkspaceDisk(directory: directory)
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    #expect(app.room(id)?.selection == .local(.automatic))
    app.editDraft(id) { $0.text = "A short message" }
    let previous = try app.prepare(id)
    try app.selectModel(.local(.qwen), for: id)
    #expect(throws: BotError.self) { try app.send(previous) }
    let local = try app.prepare(id)
    #expect(local.remote.isEmpty)
    #expect(local.speakers.first?.localModel == .qwen)
    #expect(try disk.load().room(id)?.selection == .local(.qwen))
    let state = app.state
    #expect(try state.duplicate(id).selection == .local(.qwen))
    let provider = try app.addModel(
        Connection(name: "Example", format: .chat, base: "https://example.org", model: "test"), key: "")
    try app.selectModel(.connection(provider), for: id)
    #expect(app.room(id)?.localModel == nil)
    let external = try app.prepare(id)
    #expect(external.remote.map(\.id) == [provider])
    #expect(throws: BotError.self) { try app.send(external) }
    try app.selectModel(.local(.apple), for: id)
    #expect(throws: BotError.self) { try app.send(external, approved: true) }
    let apple = try app.prepare(id)
    #expect(apple.remote.isEmpty)
    #expect(apple.speakers.first?.localModel == .apple)
    #expect(try disk.load().room(id)?.modelID == nil)
}

@Test func groupKeepsLocalSelectionsSeparate() throws {
    var state = Workspace()
    let id = try #require(state.primaryID)
    state.edit(id) { $0.selection = .local(.qwen) }
    let bot = Room(name: "Second", localModel: .apple)
    try state.saveProfile(bot, creating: true)
    let room = Room(name: "Both", isGroup: true, members: [id, bot.id])
    let request = try Turn(room, in: state, draft: Draft(text: "Say hello"))
    #expect(request.remote.isEmpty)
    #expect(request.speakers.map(\.localModel) == [.qwen, .apple])
    for speaker in request.speakers {
        #expect(request.generation(in: room, for: speaker, request: UUID()).localModel == speaker.localModel)
    }
}

@Test func oldProfileDefaultsToLocal() throws {
    let data = try JSONEncoder().encode(Room(name: "My bot"))
    #expect(!String(decoding: data, as: UTF8.self).contains("localModel"))
    let profile = try JSONDecoder().decode(Room.self, from: data)
    #expect(profile.selection == .local(.automatic))
}

@Test func emptySnapshotsDoNotMaskStalledStartup() async {
    let stream = LocalResponse.snapshots(startWithin: .milliseconds(30)) { emit in
        emit("")
        try await Task.sleep(for: .seconds(15))
        emit("late")
    }
    await #expect(throws: LocalResponse.StartupTimeout.self) {
        for try await _ in stream { Issue.record("A late or empty update reached a timed-out reply.") }
    }
}

@Test func startupLimitEndsAtTheFirstToken() async throws {
    let stream = LocalResponse.snapshots(startWithin: .milliseconds(250)) { emit in
        emit("First")
        try await Task.sleep(for: .milliseconds(320))
        emit("First and last")
    }
    var result = ""
    for try await text in stream { result = text }
    #expect(result == "First and last")
}

@Test func localErrorsStayDistinctFromStartupTimeouts() async {
    let stream = LocalResponse.snapshots(startWithin: .seconds(1)) { _ in
        throw BotError("declined")
    }
    await #expect(throws: BotError("declined")) {
        for try await _ in stream { Issue.record("A declined response must not produce text.") }
    }
}
