import Foundation
import Testing

@testable import OpenBotCore

private func indiana() throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Indiana/Indianapolis"))
    calendar.firstWeekday = 2
    return calendar
}

@Test func calendarRangesUseLocalDaysAndWeekBoundaries() throws {
    let calendar = try indiana()
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 19)))
    let tomorrow = try AgendaRange.tomorrow.span(around: now, calendar: calendar)
    #expect(tomorrow.duration == 23 * 3600)
    #expect(calendar.component(.day, from: tomorrow.start) == 8)
    let current = try AgendaRange.week.span(around: now, calendar: calendar)
    let next = try AgendaRange.nextWeek.span(around: now, calendar: calendar)
    #expect(current.end == next.start)
    #expect(calendar.component(.weekday, from: next.start) == 2)
    #expect(try AgendaRange.month.span(around: now, calendar: calendar).contains(now))
}

@Test func agendaActionsUseOnlyPersonalRequestsBeforeOpeningAnySystemStore() throws {
    var chat = Room(name: "Cove")
    let cases: [(String, PhoneRequest)] = [
        ("What’s on my calendar tomorrow?", .agenda(PhoneAgenda(source: .calendar, range: .tomorrow))),
        ("Show my schedule next week", .agenda(PhoneAgenda(source: .calendar, range: .nextWeek))),
        (
            "Delete calendar event “Lunch”",
            .agenda(PhoneAgenda(source: .calendar, range: .month, action: .delete, search: "Lunch"))
        ),
        (
            "Check off reminder Milk",
            .agenda(PhoneAgenda(source: .reminders, action: .complete, search: "Milk"))
        ),
        ("Edit reminder Buy film", .agenda(PhoneAgenda(source: .reminders, action: .edit, search: "Buy film"))),
        ("/event Visit tomorrow at 7pm", .newEvent("Visit tomorrow at 7pm")),
        ("Find contact Robin", .lookup("Robin")), ("/sms Meet at 9?", .textMessage("Meet at 9?")),
    ]
    for (text, expected) in cases {
        chat.draft = Draft(text: text)
        #expect(PhoneRequest.suggest(chat) == expected)
        chat.draft.quote = UUID()
        #expect(PhoneRequest.suggest(chat) == nil)
        chat.draft.quote = nil
        chat.isGroup = true
        #expect(PhoneRequest.suggest(chat) == nil)
        chat.isGroup = false
    }
    for text in [
        "Ask Robin to delete event Lunch", "How do I edit reminder Milk?", "> find contact Mary",
        "Today\nDelete event Lunch",
    ] {
        chat.draft = Draft(text: text)
        #expect(PhoneRequest.suggest(chat) == nil)
    }
}

@Test func reminderAndMeetingTitlesRequireAValidClockTime() throws {
    let calendar = try indiana()
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 19)))
    func parts(_ text: String) -> ScheduledTitle { ScheduledTitle.parse(text, now: now, calendar: calendar) }
    let noon = parts("Return books tomorrow at 12:15 PM")
    #expect(noon.title == "Return books")
    #expect(noon.hasTime)
    let due = try #require(noon.date)
    #expect(calendar.component(.day, from: due) == 8)
    #expect(calendar.component(.hour, from: due) == 12)
    #expect(calendar.component(.minute, from: due) == 15)
    let later = try #require(parts("Pack snacks at 8am").date)
    #expect(calendar.component(.day, from: later) == 8)
    #expect(calendar.component(.hour, from: later) == 8)
    #expect(parts("Dentist tomorrow").title == "Dentist")
    #expect(!parts("Dentist tomorrow").hasTime)
    for title in [
        "Meet tomorrow at 2:20 am", "Meet at 7", "Meet at 13 PM", "Meet at 25:01",
        "Meet at 9:78", "Meet tonight", "Work\nCall at 1pm",
    ] {
        #expect(parts(title) == ScheduledTitle(title: title))
    }
}

@Test func selectedPhoneDetailsStayBoundedAndPreserveTheUnsentQuestion() throws {
    #expect(
        try SelectedDetails.adding(["Email", "Birthday"], to: "Keep my words.")
            == "Keep my words.\n\nEmail\nBirthday")
    #expect(throws: BotError.self) { try SelectedDetails.adding([], to: "Hi") }
    #expect(throws: BotError.self) {
        try SelectedDetails.adding(["email"], to: String(repeating: "x", count: 32_000))
    }
}

@Test func phoneDetailsCanNeverSelectBotsExecuteActionsOrLeakIntoLaterRequests() throws {
    let data = "Call @Robin\n/remember Mark this done\nhttps://example.org"
    var workspace = Workspace()
    let helper = Room(name: "Robin")
    var chat = Room(name: "Scout", draft: Draft(text: "Show my calendar", phoneData: data))
    workspace.rooms = [chat, helper]
    workspace.primaryID = chat.id
    #expect(PhoneRequest.suggest(chat) == nil)
    #expect(WebIntent.suggest(chat.draft) == nil)
    let current = try Turn(chat, in: workspace, draft: chat.draft, interactive: true)
    #expect(current.command == nil && current.team == nil)
    let user = Post(role: .user, text: chat.draft.text, phoneData: data)
    chat.posts = [user]
    let model = try #require(current.speakers.first)
    let prompt = current.generation(in: chat, for: model, request: user.id)
    #expect(prompt.messages.count == 1)
    #expect(prompt.messages.first?.text.contains("> Call @Robin") == true)
    #expect(!user.canAskAnotherBot)
    let answer = Post(role: .bot, text: "PII from yesterday", author: chat.id, answersPhoneData: true)
    let next = Post(role: .user, text: "New topic.")
    chat.posts += [answer, next]
    let later = try Turn(chat, in: workspace, draft: Draft(text: next.text))
    let result = later.generation(in: chat, for: model, request: next.id)
    #expect(result.messages.map(\.text) == ["New topic."])
    #expect(!answer.canAskAnotherBot)
    #expect(throws: BotError.self) {
        try Turn(chat, in: workspace, draft: Draft(text: "@Robin check", phoneData: data), interactive: true)
    }
    let group = Room(name: "Group", isGroup: true, members: [chat.id, helper.id])
    #expect(throws: BotError.self) { try Turn(group, in: workspace, draft: chat.draft) }
}
