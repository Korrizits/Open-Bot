import Foundation
import Testing

@testable import OpenBotCore

private let meetingPrompt = "Book a 30-min intro with Jordan next week. Prefer mornings."
private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 0)!
    c.firstWeekday = 2
    return c
}

@Test func calendarOffersThreeDifferentWeekdaysAndRespectsBusyPeriods() throws {
    let request = try #require(MeetingRequest.parse(meetingPrompt))
    #expect(request.title == "Intro with Jordan")
    #expect(request.length == 30)
    #expect(request.range == .nextWeek && request.window == .morning)
    let now = instant("2026-03-04T17:30:00Z")
    let options = try request.propose(
        around: now,
        busy: [
            DateInterval(start: instant("2026-03-09T08:55:00Z"), end: instant("2026-03-09T09:59:00Z")),
            DateInterval(start: instant("2026-03-09T10:30:00Z"), end: instant("2026-03-09T11:30:00Z")),
            DateInterval(start: instant("2026-03-10T00:00:00Z"), end: instant("2026-03-11T00:00:00Z")),
        ], calendar: utc)
    #expect(
        options.starts == [
            instant("2026-03-09T10:00:00Z"), instant("2026-03-11T09:00:00Z"), instant("2026-03-12T09:00:00Z"),
        ])
    let start = try #require(options.starts.first)
    #expect(try options.appointment(start, now: now, busy: []).duration == 1800)
    let conflict = DateInterval(start: start.addingTimeInterval(30), duration: 600)
    #expect(throws: BotError.self) { try options.appointment(start, now: now, busy: [conflict]) }
    #expect(throws: BotError.self) { try options.appointment(start, now: start, busy: []) }
    #expect(throws: BotError.self) { try options.appointment(now, now: now, busy: []) }
}

@Test func calendarRequiresAnExplicitTimeWindowAndAvoidsOverlap() throws {
    let now = instant("2026-03-04T13:14:00Z")
    let request = try #require(MeetingRequest.parse("Find a 45 minute meeting today afternoon"))
    let options = try request.propose(around: now, busy: [], calendar: utc)
    #expect(
        options.starts == [
            instant("2026-03-04T13:15:00Z"), instant("2026-03-04T14:00:00Z"), instant("2026-03-04T14:45:00Z"),
        ])
    #expect(MeetingRequest.parse("When am I free tomorrow?")?.range == .tomorrow)
    #expect(MeetingRequest.parse("Book a 999-minute intro tomorrow") == nil)
    #expect(MeetingRequest.parse("Book a book tomorrow") == nil)
    #expect(MeetingRequest.parse("Find a meeting next Thursday at 10") == nil)
    #expect(MeetingRequest.parse("Send this: Find a meeting tomorrow") == nil)
    let booked = try request.propose(
        around: now, busy: [DateInterval(start: now, duration: 8 * 3600)], calendar: utc)
    #expect(booked.starts.isEmpty)
    #expect(PhoneRequest.suggest(Room(name: "Group", isGroup: true, draft: Draft(text: meetingPrompt))) == nil)
}

@MainActor @Test func calendarChoicesStayOutOfSubsequentModelHistory() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    let question = Draft(text: meetingPrompt)
    let request = try #require(MeetingRequest.parse(meetingPrompt))
    let times = try request.propose(around: Date(), busy: [])
    #expect(throws: BotError.self) { try app.showOpenings(times, in: id, original: question) }
    app.editDraft(id) { $0 = question }
    try app.showOpenings(times, in: id, original: question)
    let room = try #require(app.room(id))
    #expect(room.posts.count == 2)
    #expect(room.posts.allSatisfy { !$0.partOfHistory })
    #expect(room.draft == Draft())
    let message = try #require(room.posts.last)
    let changed = MeetingOptions(request: times.request, starts: [], saved: true)
    try app.updateOpenings(changed, replacing: times, in: id, post: message.id)
    #expect(throws: BotError.self) { try app.updateOpenings(times, replacing: times, in: id, post: message.id) }
    #expect(try disk.load().room(id)?.posts.last?.meeting == changed)
}
