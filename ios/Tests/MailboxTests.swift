import Foundation
import Testing

@testable import OpenBotCore

private actor PausedBot: Inference {
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var inputs: [String] = []

    func complete(_ request: Generation, with connection: Connection?, update: Snapshot) async throws -> String
    {
        let text = request.messages.last?.text ?? ""
        inputs.append(text)
        if text == "Busy" {
            await update("Working on something else")
            await withCheckedContinuation { gate = $0 }
            return "First task finished"
        }
        return "Delivered"
    }

    func waitForFirstTask() async throws {
        for _ in 0..<300 {
            if gate != nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw BotError("The first model never started.")
    }

    func finish() {
        gate?.resume()
        gate = nil
    }
}

@MainActor private struct QueueFixture {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let engine = PausedBot()
    let app: Workshop
    let lead = Room(name: "Scout")
    let other = Room(name: "Atlas")
    let helper = Room(name: "Robin")

    init() throws {
        var workspace = Workspace()
        workspace.rooms = [lead, other, helper]
        workspace.primaryID = lead.id
        try disk.save(workspace)
        app = try Workshop(disk: disk, engine: engine)
    }

    func start(_ prompt: String, as owner: Room) throws {
        app.editDraft(owner.id) { $0.text = prompt }
        try app.send(app.prepare(owner.id, interactive: true))
    }

    func pending(_ count: Int) async throws {
        for _ in 0..<300 {
            if app.mailbox.waiting.count == count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw BotError("Queued requests didn’t reach the expected count.")
    }

    func close() {
        for bot in [helper, lead, other] { app.stop(bot.id) }
        let engine = engine
        Task { await engine.finish() }
        try? FileManager.default.removeItem(at: disk.directory)
    }
}

@Test @MainActor func mailboxWaitsForBusyBotThenDeliversTwoQuestionsInOrder() async throws {
    let f = try QueueFixture()
    defer { f.close() }
    try f.start("Busy", as: f.helper)
    try await f.engine.waitForFirstTask()
    f.app.editDraft(f.helper.id) { $0.text = "Still writing" }
    try f.start("Ask Robin to review the first draft", as: f.lead)
    try await f.pending(1)
    try f.start("Ask Robin to review the second draft", as: f.other)
    try await f.pending(2)
    #expect(f.app.mailbox.waiting.map(\.sender.id) == [f.lead.id, f.other.id])
    #expect(await f.engine.inputs == ["Busy"])
    #expect(f.app.room(f.helper.id)?.posts.count == 2)
    let first = f.app.operation(f.lead.id)
    let second = f.app.operation(f.other.id)
    await f.engine.finish()
    await first?.value
    await second?.value
    #expect(f.app.active.isEmpty && f.app.mailbox.waiting.isEmpty)
    let helper = try #require(f.app.room(f.helper.id))
    #expect(
        helper.posts.map(\.text) == [
            "Busy", "First task finished", "review the first draft", "Delivered",
            "review the second draft", "Delivered",
        ])
    #expect(helper.draft.text == "Still writing")
    #expect(f.app.room(f.lead.id)?.posts.last?.status == .done)
    #expect(f.app.room(f.other.id)?.posts.last?.status == .done)
}

@Test @MainActor func mailboxRecipientCancelsOnlyIncomingRequestAndNoDeliveryHappensOnRestart() async throws {
    let f = try QueueFixture()
    defer { f.close() }
    try f.start("Busy", as: f.helper)
    try await f.engine.waitForFirstTask()
    try f.start("Ask Robin to check the map", as: f.lead)
    try await f.pending(1)
    f.app.flush()
    let restart = try Workshop(disk: f.disk, engine: f.engine)
    #expect(restart.mailbox.waiting.isEmpty && restart.active.isEmpty)
    #expect(restart.room(f.lead.id)?.posts.last?.status == .interrupted)
    #expect(restart.room(f.helper.id)?.posts.count == 2)
    let incoming = try #require(f.app.mailbox.waiting.first)
    f.app.mailbox.stop(incoming, in: f.app)
    #expect(!f.app.running(f.lead.id) && f.app.running(f.helper.id))
    #expect(f.app.mailbox.waiting.isEmpty)
    await f.engine.finish()
    await f.app.operation(f.helper.id)?.value
    #expect(f.app.room(f.helper.id)?.posts.last?.text == "First task finished")
    #expect(f.app.room(f.lead.id)?.posts.last?.status == .interrupted)
    #expect(await f.engine.inputs == ["Busy"])
}

@Test @MainActor func mailboxReciprocalRequestsCannotDeadlock() async throws {
    let f = try QueueFixture()
    defer { f.close() }
    // Both tasks are registered on the main actor before either gets to run.
    try f.start("Ask Robin to review the map", as: f.lead)
    try f.start("Ask Scout to check the bridge", as: f.helper)
    for _ in 0..<300 {
        if f.app.active.isEmpty { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(f.app.active.isEmpty && f.app.mailbox.waiting.isEmpty)
    let errors = f.app.state.rooms.flatMap(\.posts).filter { $0.status == .failed }
    #expect(errors.count == 1)
    #expect(errors.first?.text.contains("waiting") == true)
    #expect(await f.engine.inputs.count == 2)
}

@Test @MainActor func mailboxResetsAndModelChangesCancelUndeliveredWork() async throws {
    for reset in [true, false] {
        let f = try QueueFixture()
        defer { f.close() }
        try f.start("Busy", as: f.helper)
        try await f.engine.waitForFirstTask()
        try f.start("Ask Robin to read a memo", as: f.lead)
        try await f.pending(1)
        if reset {
            try f.app.reset(f.helper.id)
        } else {
            try f.app.selectModel(.local(.qwen), for: f.helper.id)
        }
        await f.engine.finish()
        #expect(f.app.active.isEmpty && f.app.mailbox.waiting.isEmpty)
        #expect(f.app.room(f.lead.id)?.posts.last?.status == .interrupted)
        #expect(f.app.room(f.helper.id)?.posts.filter { $0.delegation != nil }.isEmpty == true)
        #expect(await f.engine.inputs == ["Busy"])
    }
}
