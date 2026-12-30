import Foundation
import Testing

@testable import OpenBotCore

private func date(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value)!
}
private let friday = date("2026-03-06T12:00:00Z")

@Test func routineCalendarMatchesWeekdaysTimeZoneAndDaylightSaving() throws {
    var item = Routine(
        name: "Plan", prompt: "hello", schedule: .weekdays, hour: 8, minute: 30,
        runLocally: true, timeZoneID: "America/New_York")
    item.activate(true, now: friday)
    #expect(item.next(after: friday) == date("2026-03-06T13:30:00Z"))
    let fridayAfter = date("2026-03-06T14:00:00Z")
    #expect(item.next(after: fridayAfter) == date("2026-03-09T12:30:00Z"))
    #expect(item.due(at: date("2026-03-08T15:31:00Z")) == date("2026-03-06T13:30:00Z"))
    #expect(item.due(at: date("2026-03-10T12:30:00Z")) == date("2026-03-10T12:30:00Z"))
    item.schedule = .weekly
    item.weekday = 2
    #expect(item.next(after: friday) == date("2026-03-09T12:30:00Z"))
    item.activate(false)
    #expect(item.due(at: date("2026-03-12T11:15:00Z")) == nil)
    item.activate(true, now: date("2026-03-12T11:15:00Z"))
    #expect(item.due(at: date("2026-03-13T11:15:00Z")) == nil)
    item.timeZoneID = "not a zone"
    #expect(!item.validSchedule)
    #expect(item.next(after: friday) == nil)
}

@Test func oldRoutinesDoNotGrantPermissionToRun() throws {
    let item = Routine(name: "Hello", prompt: "Summary", enabled: true)
    let original = try JSONEncoder().encode(item)
    let decoded = try JSONDecoder().decode(Routine.self, from: original)
    #expect(!decoded.isLocal)
    #expect(decoded.due(at: Date()) == nil)
}

private struct RoutineEngine: Inference {
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        #expect(model == nil)
        #expect(generation.messages.last?.text.contains("private unfinished") == false)
        await update("On ")
        return "On this phone"
    }
}

@MainActor private struct RoutineFixture {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let draft = Draft(text: "private unfinished", phoneData: "not part of the routine")
    let item: Routine
    let id: UUID
    let app: Workshop

    init(_ prompt: String = "Give me a new writing exercise.") throws {
        var state = Workspace()
        var job = Routine(
            name: "Writing", prompt: prompt, hour: 12, minute: 30, runLocally: true, timeZoneID: "GMT")
        job.activate(true, now: friday)
        item = job
        let bot = Room(name: "Sam", routines: [job], draft: draft)
        id = bot.id
        state.rooms = [bot]
        state.primaryID = bot.id
        try disk.save(state)
        app = try Workshop(disk: disk, engine: RoutineEngine())
    }

    func remove() { try? FileManager.default.removeItem(at: disk.directory) }
}

@MainActor @Test func onDeviceRoutineCatchesUpOnceKeepsDraftAndLinksItsOwnAnswer() async throws {
    let f = try RoutineFixture()
    defer { f.remove() }
    let now = date("2026-03-25T12:31:00Z")
    #expect(try f.app.runDueRoutine(now: friday) == nil)
    #expect(try f.app.runDueRoutine(now: now) == f.id)
    #expect(try f.app.runDueRoutine(now: now) == nil)
    await f.app.operation(f.id)?.value
    let room = try #require(f.app.room(f.id))
    #expect(room.draft == f.draft)
    #expect(room.unread)
    let runs = room.runs(of: f.item.id)
    #expect(runs.count == 1)
    let run = try #require(runs.first)
    #expect(run.receipt.scheduled == date("2026-03-25T12:30:00Z"))
    #expect(run.request.text == f.item.prompt)
    #expect(run.status == .done)
    #expect(run.replies.map(\.text) == ["On this phone"])
    let relaunched = try Workshop(disk: f.disk, engine: RoutineEngine())
    #expect(try relaunched.runDueRoutine(now: now) == nil)
    #expect(relaunched.room(f.id)?.runs(of: f.item.id) == runs)
    #expect(try relaunched.runDueRoutine(now: date("2026-03-26T12:30:00Z")) == f.id)
    await relaunched.operation(f.id)?.value
    #expect(relaunched.room(f.id)?.runs(of: f.item.id).count == 2)
    try relaunched.reset(f.id)
    #expect(relaunched.room(f.id)?.runs(of: f.item.id) == [])
    #expect(try relaunched.runDueRoutine(now: date("2026-03-26T12:30:00Z")) == nil)
}

@MainActor @Test func manualRoutineRunKeepsDraftAndDoesNotAdvanceTheSchedule() throws {
    let f = try RoutineFixture("/stats A B C")
    defer { f.remove() }
    let plan = try f.app.prepareRoutine(f.item, in: f.id)
    try f.app.runRoutine(plan)
    let room = try #require(f.app.room(f.id))
    #expect(room.routines == [f.item])
    #expect(room.draft == f.draft)
    #expect(room.runs(of: f.item.id).first?.status == .done)
    #expect(room.posts.count == 2)
    #expect(room.posts.last?.role == .local)
    try f.app.change { $0.edit(f.id) { $0.routines[0].prompt = "Edited" } }
    #expect(throws: BotError.self) { try f.app.runRoutine(plan) }
    #expect(f.app.room(f.id)?.posts.count == 2)
}

@MainActor @Test func backgroundRefreshAdvancesOneLocalOccurrenceAndPreservesDraft() async throws {
    let f = try RoutineFixture()
    defer { f.remove() }
    let now = date("2026-03-25T12:31:00Z")
    #expect(f.app.state.nextRoutineRefresh(now: friday) == date("2026-03-06T12:30:00Z"))
    #expect(f.app.state.nextRoutineRefresh(now: now) == now)
    let run = try #require(try f.app.beginRoutineRefresh(now: now))
    #expect(run.room == f.id)
    #expect(try f.app.beginRoutineRefresh(now: now) == nil)
    await run.task?.value
    #expect(f.app.refreshStatus(run) == .done)
    #expect(try f.disk.load().room(f.id)?.draft == f.draft)
    #expect(f.app.state.nextRoutineRefresh(now: now) == date("2026-03-26T12:30:00Z"))
    try f.app.change { $0.edit(f.id) { $0.routines[0].activate(false) } }
    #expect(f.app.state.nextRoutineRefresh(now: now) == nil)
}

@MainActor @Test func expiredRefreshStopsOnlyItsOwnWorkAndNeverReplays() async throws {
    let f = try RoutineFixture()
    defer { f.remove() }
    let now = date("2026-03-25T12:31:00Z")
    let run = try #require(try f.app.beginRoutineRefresh(now: now))
    f.app.expireRoutineRefresh(run)
    #expect(!f.app.running(f.id))
    #expect(f.app.refreshStatus(run) == .interrupted)
    #expect(try f.disk.load().room(f.id)?.runs(of: f.item.id).first?.status == .interrupted)
    #expect(try f.app.runDueRoutine(now: now) == nil)
    f.app.editDraft(f.id) { $0 = Draft(text: "Foreground request") }
    try f.app.send(f.app.prepare(f.id))
    f.app.expireRoutineRefresh(run)
    #expect(f.app.running(f.id))
    await f.app.operation(f.id)?.value
    #expect(f.app.room(f.id)?.posts.last?.status == .done)
}

@MainActor @Test func refreshAccountsForInstantLocalCommandsWithoutAnActiveTask() throws {
    let f = try RoutineFixture("/stats A B C")
    defer { f.remove() }
    let run = try #require(try f.app.beginRoutineRefresh(now: date("2026-03-25T12:31:00Z")))
    #expect(run.task == nil)
    #expect(f.app.refreshStatus(run) == .done)
}

@MainActor @Test func automaticRunDoesNotEscalateToPhoneCommandsCloudOrHiddenBots() throws {
    let f = try RoutineFixture()
    defer { f.remove() }
    let now = date("2026-03-25T12:31:00Z")
    for prompt in ["Show my calendar", "Remember my new number", "/note Hi", "Stop", "Look up board games"] {
        try f.app.change { $0.edit(f.id) { $0.routines[0].prompt = prompt } }
        #expect(f.app.state.nextRoutineRefresh(now: now) == nil)
        #expect(try f.app.runDueRoutine(now: now) == nil)
    }
    try f.app.change {
        $0.edit(f.id) {
            $0.routines = [f.item]
            $0.hidden = true
        }
    }
    #expect(try f.app.runDueRoutine(now: now) == nil)
    let model = Connection(name: "Cloud", format: .responses, base: "https://example.org/v1", model: "x")
    try f.app.change { state in
        state.models.append(model)
        state.edit(f.id) {
            $0.hidden = false
            $0.modelID = model.id
        }
    }
    #expect(try f.app.runDueRoutine(now: now) == nil)
    let manual = try f.app.prepareRoutine(f.item, in: f.id)
    #expect(f.app.state.nextRoutineRefresh(now: now) == nil)
    #expect(manual.turn.remote == [model])
    #expect(throws: BotError.self) { try f.app.runRoutine(manual) }
    #expect(f.app.room(f.id)?.posts.isEmpty == true)
    #expect(f.app.room(f.id)?.draft == f.draft)
}
