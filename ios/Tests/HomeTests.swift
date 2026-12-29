import Foundation
import Testing

@testable import OpenBotCore

private func accessory(_ category: HomeRequest.Category = .light, room: String = "Office") -> HomeItem {
    HomeItem(
        id: .init(home: UUID(), accessory: UUID(), service: UUID()), category: category,
        home: "My House", room: room, accessory: "Desk", name: category.rawValue)
}

@Test func homeRecognizesSingleDeviceRequestsFromPrivateChatsOnly() throws {
    var room = Room(name: "Test")
    room.draft.text = "Please turn on the desk lamp in my office."
    let request = HomeRequest(category: .light, query: "desk office", suggestion: HomeSetting(.power, 1))
    #expect(PhoneRequest.suggest(room) == .home(request))
    #expect(accessory().matches(request.query, category: request.category))
    #expect(!accessory(.fan).matches(request.query, category: request.category))
    #expect(!accessory(room: "Bedroom").matches(request.query, category: request.category))
    room.isGroup = true
    #expect(PhoneRequest.suggest(room) == nil)
    room.isGroup = false
    room.draft.phoneData = "Turn on the fan"
    #expect(PhoneRequest.suggest(room) == nil)
    #expect(HomeRequest.parse("/home") == HomeRequest())
    #expect(HomeRequest.parse("/home coffee")?.query == "coffee")
    #expect(HomeRequest.parse("What is my thermostat set to?")?.category == .thermostat)
    #expect(HomeRequest.parse("Check the front door lock")?.category == .lock)
    #expect(HomeRequest.parse("Turn the hallway light off")?.suggestion == HomeSetting(.power, 0))
    #expect(HomeRequest.parse("Dim the study lights to 30%")?.suggestion == HomeSetting(.brightness, 30))
    #expect(HomeRequest.parse("Set the fan to 50 percent")?.suggestion == HomeSetting(.speed, 50))
    #expect(HomeRequest.parse("Set the blinds to 55%")?.suggestion == HomeSetting(.position, 55))
    #expect(HomeRequest.parse("Close the blinds")?.suggestion == HomeSetting(.position, 0))
    #expect(HomeRequest.parse("Set the thermostat to 68 °F")?.suggestion == HomeSetting(.setPoint, 20))
    #expect(HomeRequest.parse("Set the thermostat to 23C")?.suggestion == HomeSetting(.setPoint, 23))
    for input in [
        "unlock the front door", "lock the back door", "open the garage door", "disarm the security system",
    ] {
        let security = try #require(HomeRequest.parse(input))
        #expect(security.suggestion == nil)
    }
}

@Test func homeDoesNotCaptureInstructionsInsideOtherRequestsOrUnsafeValues() {
    for input in [
        "Is light a wave?", "Turn on light mode", "What is a fan?", "I want you to open the garage door",
        "dim lights to -1%", "dim lights to 400%", "set thermostat to 95F", "set thermostat to 80",
        "Is the light from the sun blue?", "tell me about locks", "turn off notifications",
        "Don't open the blinds", "Turn off the lights and open the blinds", "Open the garage door\nconfirm",
        "If it gets dark, turn on the light", "set the fan speed to infinity",
        "show me photos of lights in Paris",
    ] {
        #expect(HomeRequest.parse(input) == nil, "\(input)")
    }
}

@Test func homeChangesRespectBothDeviceMetadataAndLocalLimits() throws {
    let control = try #require(HomeControl(id: UUID(), property: .setPoint, minimum: 3.5, maximum: 38, step: 2))
    #expect(control.values == [11.5, 13.5, 15.5, 17.5, 19.5, 21.5, 23.5, 25.5, 27.5, 29.5, 31.5])
    #expect(control.closest(to: 19.3) == 19.5)
    #expect(control.closest(to: .nan) == nil)
    let steps = try #require(
        HomeControl(id: UUID(), property: .speed, step: 10, allowed: [-10, 0, 15, 30, 90, 150]))
    #expect(steps.values == [0, 30, 90])
    #expect(HomeControl(id: UUID(), property: .temperature) == nil)
    #expect(HomeControl(id: UUID(), property: .power, minimum: 8) == nil)
    #expect(HomeControl(id: UUID(), property: .brightness, step: 0) == nil)
    #expect(HomeControl(id: UUID(), property: .brightness, step: .infinity) == nil)
    #expect(HomeControl(id: UUID(), property: .speed, maximum: .nan) == nil)
    #expect(HomeControl(id: UUID(), property: .setPoint, minimum: -1e120) == nil)
    #expect(HomeControl(id: UUID(), property: .security, allowed: []) == nil)
    let reading = HomeReading(id: UUID(), property: .speed, value: 0, control: steps)
    let fan = accessory(.fan)
    #expect(throws: BotError.self) { _ = try reading.change(to: 15, for: fan) }
    #expect(throws: BotError.self) { _ = try reading.change(to: 0, for: fan) }
    let change = try reading.change(to: 30, for: fan)
    try change.validate(for: fan, reading: reading, authenticated: false)
    #expect(throws: BotError.self) {
        try change.validate(for: accessory(.fan), reading: reading, authenticated: true)
    }
}

@Test func homeRequiresFreshStateAndOwnerAuthenticationForEachSecurityChange() throws {
    for (kind, property, blocked) in [
        (HomeRequest.Category.lock, HomeProperty.lock, 2.0), (.garage, .garage, 3.0),
        (.security, .security, 4.0),
    ] {
        let item = accessory(kind)
        let reader = UUID()
        let choices = try #require(HomeControl(id: UUID(), property: property))
        func value(_ state: Double?) -> HomeReading {
            HomeReading(id: reader, property: property, value: state, control: choices)
        }
        let request = try value(0).change(to: 1, for: item)
        try request.validate(for: item, reading: value(0), authenticated: true)
        #expect(request.receipt(after: [value(0)]).contains("accepted the request"))
        #expect(request.receipt(after: []).contains("latest status"))
        #expect(!request.receipt(after: [value(1)]).contains("accepted the request"))
        #expect(throws: BotError.self) {
            try request.validate(for: item, reading: value(0), authenticated: false)
        }
        #expect(throws: BotError.self) {
            try request.validate(for: item, reading: value(1), authenticated: true)
        }
        #expect(throws: BotError.self) { _ = try value(blocked).change(to: 1, for: item) }
        #expect(throws: BotError.self) { _ = try value(nil).change(to: 1, for: item) }
        let different = HomeReading(
            id: reader, property: property, value: 0, control: HomeControl(id: UUID(), property: property))
        #expect(throws: BotError.self) {
            try request.validate(for: item, reading: different, authenticated: true)
        }
    }
    #expect(HomeProperty.temperature.display(20).contains("68 °F"))
    #expect(HomeProperty.lock.display(2) == "Jammed")
    #expect(HomeProperty.security.display(4) == "Alarm triggered")
    #expect(HomeProperty.garage.display(2) == "Opening")
    #expect(HomeProperty.contact.display(1) == "Open")
    #expect(HomeProperty.motion.display(1) == "Detected")
    #expect(HomeProperty.temperature.display(.nan) == "Unavailable")
}
