import Foundation
import Testing

@testable import OpenBotCore

@Test func routineDraftUsesLocalTimeAndStartsPaused() throws {
    let am = try #require(Routine.parse("Every weekday at 8:35am, review my plan"))
    #expect(am.schedule == .weekdays)
    #expect(am.hour == 8 && am.minute == 35)
    #expect(am.prompt == "review my plan")
    #expect(!am.enabled)
    let pm = try #require(Routine.parse("Every Saturday at 2 pm send a summary"))
    #expect(pm.schedule == .weekly && pm.weekday == 7 && pm.hour == 14)
    let midnight = try #require(Routine.parse("Daily at 12 am check the calendar"))
    #expect(midnight.hour == 0)
    #expect(Routine.parse("Every day at 24:00 show next steps") == nil)
    #expect(Routine.parse("Every week at 03:90 show next steps") == nil)
    #expect(Routine.parse("Every Friday at 13 PM send a summary") == nil)
}

@Test func phoneSuggestionsRequireBarePersonalMessages() {
    var room = Room(name: "Robin")
    room.draft.text = "What’s on my calendar today?"
    #expect(PhoneRequest.suggest(room) == .today)
    room.draft.text = "Remind me to buy fruit"
    #expect(PhoneRequest.suggest(room) == .remind("buy fruit"))
    room.draft.quote = UUID()
    #expect(PhoneRequest.suggest(room) == nil)
    room.draft.quote = nil
    room.draft.attachments = [UUID()]
    #expect(PhoneRequest.suggest(room) == nil)
    room.draft.attachments = []
    room.isGroup = true
    #expect(PhoneRequest.suggest(room) == nil)
    room.isGroup = false
    room.draft.text = "Show my calendar\nHere are the events."
    #expect(PhoneRequest.suggest(room) == nil)
    room.draft.text = "Can you explain what 'show my calendar' does?"
    #expect(PhoneRequest.suggest(room) == nil)
}
