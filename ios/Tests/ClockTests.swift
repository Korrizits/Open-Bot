import Foundation
import Testing

@testable import OpenBotCore

@Test func timerLanguageRequiresWholeValidDurations() {
    #expect(ClockRequest.parse("Please start a 12-minute timer.") == .timer(720))
    #expect(ClockRequest.parse("/timer 2h5m10s") == .timer(7510))
    #expect(ClockRequest.parse("set a timer for 35 seconds") == .timer(35))
    #expect(ClockRequest.parse("Start a timer for 24 hours") == .timer(86_400))
    #expect(ClockRequest.interval(7510) == "2:05:10")
    #expect(ClockRequest.interval(303) == "5:03")
    for phrase in [
        "timer", "/timer 0m", "/timer -30s", "start a timer for 10", "/timer 24h1s",
        "set a 3 minute timer and order food", "/timer 50000 min", "What does set a timer mean?",
    ] {
        #expect(ClockRequest.parse(phrase) == nil, "Unexpected clock action for \(phrase)")
    }
}

@Test func alarmLanguageExpandsMeridiemAndRejectsAmbiguity() {
    #expect(ClockRequest.parse("Please wake me up at 7:50 PM") == .alarm(hour: 19, minute: 50))
    #expect(ClockRequest.parse("Set an alarm for 12 am") == .alarm(hour: 0, minute: 0))
    #expect(ClockRequest.parse("/alarm 12 pm") == .alarm(hour: 12, minute: 0))
    #expect(ClockRequest.parse("/alarm 23:15") == .alarm(hour: 23, minute: 15))
    for phrase in [
        "set an alarm at 25:00", "/alarm 12:60", "/alarm 14 am", "/alarm 0 pm",
        "Wake me up at 6 am on Saturday", "Wake me up at sunrise", "/alarm 08:00\nother",
    ] {
        #expect(ClockRequest.parse(phrase) == nil)
    }
}

@Test func clockUsesLocalWallTimeForAlarmsAndElapsedTimeForTimers() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let date = try #require(
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 30)))
    // The local clock skips 02:00 to 02:59, and tomorrow at 02:45 is over 24 hours away.
    #expect(throws: BotError.self) {
        try ClockRequest.alarm(hour: 2, minute: 45).next(after: date, calendar: calendar)
    }
    let expected = date.addingTimeInterval(3600)
    #expect(try ClockRequest.alarm(hour: 3, minute: 30).next(after: date, calendar: calendar) == expected)
    #expect(try ClockRequest.timer(3600).next(after: date, calendar: calendar) == expected)
    #expect(try ClockRequest.timer(86_400).next(after: date) == date.addingTimeInterval(86_400))
    #expect(throws: BotError.self) { try ClockRequest.timer(0).next(after: date) }
    #expect(throws: BotError.self) { try ClockRequest.timer(86_401).next(after: date) }
    #expect(throws: BotError.self) { try ClockRequest.alarm(hour: 30, minute: -1).next(after: date) }
}

@Test func clockAndLocationOnlyOpenFromPrivateUnquotedUserInput() {
    for (command, request) in [
        ("Where am I?", PhoneRequest.location), ("/timer 90s", .clock(.timer(90))),
        ("/alarm 06:30", .clock(.alarm(hour: 6, minute: 30))),
    ] {
        var chat = Room(name: "Scout")
        chat.draft.text = command
        #expect(PhoneRequest.suggest(chat) == request)
        chat.draft.quote = UUID()
        #expect(PhoneRequest.suggest(chat) == nil)
        chat.draft.quote = nil
        chat.isGroup = true
        #expect(PhoneRequest.suggest(chat) == nil)
    }
}

@Test func locationDefaultsCanRoundAndDiscardStaleOrInvalidCoordinates() throws {
    let time = Date()
    let position = try #require(
        Position(
            latitude: 12.34567, longitude: -87.54321,
            accuracy: 44.5, sampled: time, now: time))
    #expect(position.text(rounded: true) == "12.35, -87.54")
    #expect(position.text(rounded: false) == "12.34567, -87.54321")
    #expect(Position(latitude: 91, longitude: 0, accuracy: 1, sampled: time) == nil)
    #expect(Position(latitude: 0, longitude: .nan, accuracy: 1, sampled: time) == nil)
    #expect(Position(latitude: 0, longitude: 0, accuracy: -1, sampled: time) == nil)
    #expect(
        Position(latitude: 0, longitude: 0, accuracy: 1, sampled: time, now: time.addingTimeInterval(100))
            == nil)
}
