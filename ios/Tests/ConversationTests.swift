import Foundation
import Testing

@testable import OpenBotCore

private actor RecordingEngine: Inference {
    var calls: [Generation] = []
    var released = false
    var blocked: CheckedContinuation<Void, Never>?
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        calls.append(generation)
        let body = generation.messages.last?.text ?? ""
        await update("Partial")
        if body == "Hold" {
            await withCheckedContinuation { blocked = $0 }
            await update("Late token")
        }
        return "Result \(calls.count)"
    }
    func waitUntilBlocked() async {
        while blocked == nil { await Task.yield() }
    }
    func release() {
        blocked?.resume()
        blocked = nil
    }
}

@MainActor private struct Fixture {
    let engine = RecordingEngine()
    let disk = WorkspaceDisk(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let app: Workshop
    let first: UUID
    init() throws {
        app = try Workshop(disk: disk, engine: engine)
        first = try #require(app.state.primaryID)
    }
    func clean() { try? FileManager.default.removeItem(at: disk.directory) }
    func send(_ text: String, to room: UUID? = nil, quote: UUID? = nil) throws {
        let id = room ?? first
        app.editDraft(id) {
            $0.text = text
            $0.quote = quote
        }
        try app.send(app.prepare(id))
    }
}

@Test @MainActor func directMentionsAndReplies() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let app = fixture.app
    let first = fixture.first
    let sam = Room(name: "Sam")
    let sammy = Room(name: "Sam Lee")
    try app.saveProfile(sam, creating: true)
    try app.saveProfile(sammy, creating: true)
    let group = Room(name: "Together", isGroup: true, members: [first, sam.id, sammy.id])
    try app.saveProfile(group, creating: true)
    let id = group.id
    try fixture.send("@Sam Lee draft. @Open Bot review. @sam lee repeat.", to: id)
    await app.operation(id)?.value
    let team = try #require(app.room(id))
    #expect(team.posts.compactMap(\.author) == [sammy.id, first])
    #expect(await fixture.engine.calls.last?.messages.last?.text == "Sam Lee: Result 1")
    try fixture.send("Continue", to: id, quote: team.posts[1].id)
    await app.operation(id)?.value
    #expect(app.room(id)?.posts.last?.author == sammy.id)
    try fixture.send("Use a@work.example and @everyone", to: id)
    await app.operation(id)?.value
    #expect(app.room(id)?.posts.suffix(3).compactMap(\.author) == [first, sam.id, sammy.id])
    #expect(throws: BotError.self) { try fixture.send("@Unknown reply", to: id) }
    #expect(await fixture.engine.calls.count == 6)
    try app.erase(sammy.id)
    #expect(throws: BotError.self) { try fixture.send("Reply", to: id, quote: team.posts[1].id) }
}

@Test @MainActor func memoryAndSkillsStayScoped() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let app = fixture.app
    let id = fixture.first
    try fixture.send("Remember that Friday is free.")
    try fixture.send("What do you remember about me?")
    #expect(app.room(id)?.posts.last?.text.contains("Friday") == true)
    try fixture.send("Save a skill called Review: Report blockers only.")
    #expect(await fixture.engine.calls.isEmpty)
    let restored = try Workshop(disk: fixture.disk, engine: fixture.engine)
    #expect(restored.room(id)?.memories == ["Friday is free."])
    try fixture.send("Please Review the plan")
    await app.operation(id)?.value
    let personal = try #require(await fixture.engine.calls.last)
    #expect(personal.instructions.contains("Friday is free"))
    #expect(personal.instructions.contains("Report blockers only"))
    #expect(personal.messages.count == 1)
    let other = Room(name: "Private")
    try app.saveProfile(other, creating: true)
    try fixture.send("Review", to: other.id)
    await app.operation(other.id)?.value
    let separate = try #require(await fixture.engine.calls.last)
    #expect(!separate.instructions.contains("Friday"))
    #expect(!separate.instructions.contains("blockers"))
    try fixture.send("Forget Friday")
    try fixture.send("Next")
    await app.operation(id)?.value
    let later = try #require(await fixture.engine.calls.last)
    #expect(!later.instructions.contains("Friday"))
    #expect(!later.messages.contains(where: { $0.text.contains("Friday") }))
    #expect(!later.instructions.contains("Report blockers only"))
    try app.reset(id)
    #expect(app.room(id)?.posts.isEmpty == true)
    #expect(app.room(id)?.skills.first?.name == "Review")
}

@Test @MainActor func stopAndRedirectDiscardLateReplies() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let app = fixture.app
    let id = fixture.first
    try fixture.send("Hold")
    let first = app.operation(id)
    await fixture.engine.waitUntilBlocked()
    #expect(app.room(id)?.posts.last?.text == "Partial")
    app.editDraft(id) { $0.text = "   " }
    #expect(throws: BotError.self) { try app.send(app.prepare(id)) }
    #expect(app.running(id))
    try fixture.send("Second task")
    await app.operation(id)?.value
    await fixture.engine.release()
    await first?.value
    let history = try #require(app.room(id)?.posts)
    #expect(history.count == 4)
    #expect(history[1].status == .interrupted)
    #expect(history.last?.text == "Result 2")
    #expect(await !fixture.engine.calls[1].messages.contains(where: { $0.text.contains("Partial") }))
    try fixture.send("Hold")
    let next = app.operation(id)
    await fixture.engine.waitUntilBlocked()
    try fixture.send("Stop now!")
    await fixture.engine.release()
    await next?.value
    #expect(!app.running(id))
    #expect(app.room(id)?.posts.last?.text == "Stopped.")
    #expect(await fixture.engine.calls.count == 3)
}

@Test @MainActor func remoteApprovalTargetsExactDraft() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let app = fixture.app
    let id = fixture.first
    let model = try app.addModel(
        Connection(name: "Demo", format: .chat, base: "https://example.org", model: "demo"), key: "")
    try app.selectModel(model, for: id)
    app.editDraft(id) { $0.text = "Review this" }
    let planned = try app.prepare(id)
    #expect(throws: BotError.self) { try app.send(planned) }
    #expect(!app.running(id))
    app.editDraft(id) { $0.text = "Edited" }
    #expect(throws: BotError.self) { try app.send(planned, approved: true) }
    try app.send(app.prepare(id), approved: true)
    await app.operation(id)?.value
    #expect(await fixture.engine.calls.count == 1)
    try app.removeModel(model)
    #expect(app.room(id)?.modelID == nil)
}

@Test @MainActor func attachmentDataIsSentOnceAndNeverInQuotes() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let app = fixture.app
    let id = fixture.first
    let file = Document(name: "notes.txt", kind: .text, byteCount: 4, text: "data")
    try app.attach(file, bytes: Data("data".utf8), to: id)
    try fixture.send("Read")
    await app.operation(id)?.value
    #expect(await fixture.engine.calls[0].messages.last?.text.contains("[File: notes.txt]\ndata") == true)
    try fixture.send("Next", quote: app.room(id)?.posts.first?.id)
    await app.operation(id)?.value
    #expect(await !fixture.engine.calls[1].messages.contains(where: { $0.text.contains("notes.txt") }))
    try app.reset(id)
    #expect(app.room(id)?.documents.count == 1)
    try app.erase(id)
    #expect(!FileManager.default.fileExists(atPath: fixture.disk.url(for: file).path))
}
