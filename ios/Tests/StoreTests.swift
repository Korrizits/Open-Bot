import Foundation
import Testing

@testable import OpenBotCore

@Test func protectionAndRecovery() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let disk = WorkspaceDisk(directory: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    var state = try disk.load()
    let id = try #require(state.primaryID)
    let file = Document(name: "../../secret", kind: .text, byteCount: 2, text: "ok")
    try disk.store(Data("ok".utf8), as: file)
    #expect(
        disk.url(for: file).deletingLastPathComponent().standardizedFileURL.path
            == directory.standardizedFileURL.path)
    try state.edit(id) {
        try $0.attach(file)
        $0.posts.append(Post(role: .bot, text: "Part", status: .streaming))
        $0.draft.text = "Test"
    }
    try disk.save(state)
    let loaded = try disk.load()
    #expect(loaded.room(id)?.posts.last?.status == .interrupted)
    #expect(loaded.room(id)?.posts.last?.partOfHistory == false)
    #expect(loaded.room(id)?.draft == state.room(id)?.draft)
    try disk.discard(file)
    #expect(!FileManager.default.fileExists(atPath: disk.url(for: file).path))
    let path = directory.appendingPathComponent("workspace.json")
    let invalid = Data("bad json".utf8)
    try invalid.write(to: path, options: .atomic)
    #expect(throws: DecodingError.self) { try disk.load() }
    #expect(try Data(contentsOf: path) == invalid)
}

@Test func duplicatePreservesProfileOnly() throws {
    var state = Workspace()
    let id = try #require(state.primaryID)
    state.edit(id) {
        $0.memories = ["I like green"]
        $0.instructions = "Write clearly"
        $0.posts = [Post(role: .user, text: "Personal history")]
        $0.draft.text = "Draft"
        $0.routines = [Routine(name: "Run", prompt: "Plan", enabled: true)]
        $0.skills = [Skill(name: "Hello", instructions: "Say hi")]
        $0.documents = [Document(name: "photo", kind: .image, byteCount: 12, text: "private")]
    }
    let duplicate = try state.duplicate(id)
    try state.saveProfile(duplicate, creating: true)
    let copy = try #require(state.room(duplicate.id))
    #expect(copy.instructions == "Write clearly")
    #expect(copy.memories.isEmpty && copy.posts.isEmpty && copy.documents.isEmpty)
    #expect(!copy.draft.ready)
    #expect(copy.skills.first?.name == "Hello")
    #expect(copy.skills.first?.id != state.room(id)?.skills.first?.id)
    #expect(copy.routines.first?.enabled == false)
    #expect(copy.routines.first?.id != state.room(id)?.routines.first?.id)
}

@Test func staleEditorAndMembership() throws {
    var state = Workspace()
    var first = try #require(state.bots.first)
    var second = Room(name: "Robin")
    try state.saveProfile(second, creating: true)
    let group = Room(name: "Team", isGroup: true, members: [first.id, second.id])
    try state.saveProfile(group, creating: true)
    first.instructions = "Be succinct."
    state.edit(first.id) { $0.posts = [Post(role: .bot, text: "Fresh reply")] }
    try state.saveProfile(first, creating: false)
    #expect(state.room(first.id)?.posts.first?.text == "Fresh reply")
    second.name = first.name.uppercased()
    #expect(throws: BotError.self) { try state.saveProfile(second, creating: false) }
    let invalid = Room(name: "Bad", isGroup: true, members: [first.id, group.id])
    #expect(throws: BotError.self) { try state.saveProfile(invalid, creating: true) }
    state.remove(first.id)
    #expect(state.primaryID == second.id)
    #expect(state.room(group.id)?.members == [second.id])
    #expect(throws: BotError.self) { try state.saveProfile(first, creating: false) }
}

@Test func scheduleCalculations() {
    let weekdays = Routine(name: "Weekdays", prompt: "Hello", schedule: .weekdays, hour: 8, minute: 30)
    #expect(weekdays.dates.compactMap(\.weekday) == [2, 3, 4, 5, 6])
    #expect(weekdays.dates.allSatisfy { $0.hour == 8 && $0.minute == 30 })
    let weekly = Routine(name: "Weekly", prompt: "Hello", schedule: .weekly, weekday: 6)
    #expect(weekly.dates.first?.weekday == 6)
}
@Test @MainActor func coldLaunchKeepsProvidersOptionalAndNeverReplaysDrafts() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = WorkspaceDisk(directory: root)
    let fresh = try Workshop(disk: disk)
    let id = try #require(fresh.state.primaryID)
    #expect(fresh.state.models.isEmpty)
    #expect(fresh.room(id)?.modelID == nil)
    #expect(!fresh.state.welcomed)
    var proxy = Connection.externalProxy
    proxy.model = "fixture"
    let key = try fresh.addModel(proxy, key: "")
    try fresh.change { $0.welcomed = true }
    fresh.editDraft(id) { $0.text = "Do not send this draft." }
    fresh.flush()
    let local = try Workshop(disk: disk)
    #expect(local.state.welcomed)
    #expect(local.state.models.map(\.id) == [key])
    #expect(try local.prepare(id).remote.isEmpty)
    #expect(local.room(id)?.posts.isEmpty == true)
    try local.selectModel(key, for: id)
    let remote = try Workshop(disk: disk)
    #expect(!remote.running(id))
    #expect(remote.room(id)?.draft.text == "Do not send this draft.")
    let request = try remote.prepare(id)
    #expect(request.remote.map(\.id) == [key])
    #expect(throws: BotError.self) { try remote.send(request) }
    #expect(remote.room(id)?.posts.isEmpty == true)
    remote.editDraft(id) { $0.text = "/stats one two three" }
    try remote.send(remote.prepare(id))
    #expect(remote.room(id)?.posts.last?.text == "3 words · 13 characters")
    try remote.removeModel(key)
    let removed = try Workshop(disk: disk)
    #expect(removed.state.models.isEmpty)
    #expect(removed.room(id)?.modelID == nil)
    #expect(removed.room(id)?.posts.count == 2)
}
