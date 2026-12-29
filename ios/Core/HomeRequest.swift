import Foundation

/// A hint for finding the requested control. A message never selects a
/// specific accessory, authorizes access, or applies a HomeKit change.
struct HomeRequest: Equatable, Sendable {
    enum Category: String, Equatable, Sendable, CaseIterable {
        case light = "Light"
        case fan = "Fan"
        case outlet = "Outlet"
        case toggle = "Switch"
        case thermostat = "Thermostat"
        case blinds = "Blinds"
        case lock = "Lock"
        case garage = "Garage door"
        case security = "Security system"
        case motion = "Motion sensor"
        case contact = "Contact sensor"
        case temperature = "Temperature sensor"
        case humidity = "Humidity sensor"

        var symbol: String {
            switch self {
            case .light: "lightbulb"
            case .fan: "fan"
            case .outlet: "poweroutlet.type.b"
            case .toggle: "switch.2"
            case .thermostat, .temperature: "thermometer.medium"
            case .blinds: "blinds.vertical.closed"
            case .lock: "lock"
            case .garage: "door.garage.closed"
            case .security: "shield"
            case .motion: "sensor"
            case .contact: "door.right.hand.closed"
            case .humidity: "humidity"
            }
        }
    }

    var category: Category?
    var query = ""
    var suggestion: HomeSetting?

    static func parse(_ input: String) -> Self? {
        guard input.count <= 240, !input.contains(where: \.isNewline) else { return nil }
        var text = input.key.trimmingCharacters(in: CharacterSet(charactersIn: "?!., "))
        if text.hasPrefix("please ") { text = String(text.dropFirst(7)) }
        if [
            "/home", "apple home", "show apple home", "open apple home", "show my home accessories",
            "show my smart home devices", "list home accessories", "list my home devices",
        ].contains(text) {
            return HomeRequest()
        }
        if text.hasPrefix("/home ") { return HomeRequest(query: String(text.dropFirst(6)).trimmed) }
        let starts = [
            "turn on ", "turn off ", "switch on ", "switch off ", "set ", "dim ", "show ",
            "check ", "is ", "are ", "what is ", "what's ", "open ", "close ", "lock ", "unlock ",
            "arm ", "disarm ", "turn ",
        ]
        guard let start = starts.first(where: { text.hasPrefix($0) }) else { return nil }
        let groups: [(Category, [String])] = [
            (.garage, ["garage door", "garage doors"]), (.security, ["security system", "home alarm"]),
            (.thermostat, ["thermostat", "thermostats"]),
            (.temperature, ["temperature sensor"]), (.humidity, ["humidity sensor"]),
            (.motion, ["motion sensor"]), (.contact, ["contact sensor"]),
            (.light, ["lights", "light", "lamps", "lamp", "bulb", "bulbs"]),
            (.fan, ["fan", "fans"]), (.blinds, ["blinds", "window shades", "shades"]),
            (.lock, ["door lock", "locks", "lock"]), (.outlet, ["outlet", "plug", "outlets"]),
            (.toggle, ["switch", "switches"]),
        ]
        var words = String(text.dropFirst(start.count)).split(separator: " ").map(String.init)
        guard !words.isEmpty,
            !words.contains(where: {
                ["and", "then", "or", "if", "except", "not", "don't", "never"].contains($0)
            })
        else {
            return nil
        }
        if let last = words.last, ["c", "f", "°c", "°f", "percent", "%"].contains(last), words.count >= 2,
            Double(words[words.count - 2]) != nil
        {
            words.removeLast()
            words[words.count - 1] += last == "percent" ? "%" : last
        }
        var category: Category?
        var suffix: [String] = []
        if ["lock ", "unlock "].contains(start), words.last == "door" {
            category = .lock
            words.removeLast()
        } else {
            findCategory: for (type, names) in groups {
                for name in names {
                    let parts = name.split(separator: " ").map(String.init)
                    guard parts.count <= words.count else { continue }
                    for i in 0...(words.count - parts.count)
                    where words[i..<(i + parts.count)].elementsEqual(parts) {
                        category = type
                        suffix = Array(words.dropFirst(i + parts.count))
                        words.removeSubrange(i..<(i + parts.count))
                        break findCategory
                    }
                }
            }
        }
        guard let category else { return nil }
        // Don't redirect unrelated conversation ("is light a wave?",
        // "turn on light mode", "what is a fan?") into a device prompt.
        if start == "show "
            && (words.contains("photos") || words.contains("pictures") || words.contains("videos")
                || words.contains("examples"))
        {
            return nil
        }
        if suffix == ["set", "to"], category == .thermostat, ["what is ", "what's "].contains(start) {
            words.removeLast(2)
            suffix = []
        }
        if let next = suffix.first,
            ![
                "in", "at", "to", "on", "off", "locked", "unlocked", "closed", "open", "status", "brightness",
                "speed",
            ].contains(next),
            next.first?.isNumber != true
        {
            return nil
        }
        if ["is ", "are ", "what is ", "what's "].contains(start) {
            if ["a", "an"].contains(words.first) || (words.isEmpty && ["what is ", "what's "].contains(start)) {
                return nil
            }
            if ["is ", "are "].contains(start),
                !["on", "off", "locked", "unlocked", "closed", "open"].contains(words.last)
            {
                return nil
            }
        }
        var setting: HomeSetting?
        let end = words.last
        if [.light, .fan, .outlet, .toggle].contains(category) {
            if ["turn on ", "switch on "].contains(start) || (start == "turn " && end == "on") {
                setting = HomeSetting(.power, 1)
            } else if ["turn off ", "switch off "].contains(start) || (start == "turn " && end == "off") {
                setting = HomeSetting(.power, 0)
            }
        }
        if let end, end.hasSuffix("%"), let number = Int(end.dropLast()), (0...100).contains(number),
            start == "dim " || start == "set "
        {
            switch category {
            case .light: setting = HomeSetting(.brightness, Double(number))
            case .fan: setting = HomeSetting(.speed, Double(number))
            case .blinds: setting = HomeSetting(.position, Double(number))
            default: break
            }
            if setting != nil { words.removeLast() }
        }
        if category == .thermostat, let end, start == "set ",
            let unit = end.last, unit == "c" || unit == "f",
            let n = Double(end.dropLast().replacingOccurrences(of: "°", with: "")), n.isFinite
        {
            let celsius = unit == "f" ? (n - 32) * 5 / 9 : n
            if (10...32).contains(celsius) {
                setting = HomeSetting(.setPoint, celsius)
                words.removeLast()
            }
        }
        if category == .blinds && ["open ", "close "].contains(start) {
            setting = HomeSetting(.position, start == "open " ? 100 : 0)
        }
        if ["turn on ", "turn off ", "switch on ", "switch off ", "turn ", "dim ", "set "].contains(start),
            setting == nil
        {
            return nil
        }
        if ["lock ", "unlock "].contains(start) && category != .lock { return nil }
        if ["open ", "close "].contains(start) && ![.garage, .blinds].contains(category) { return nil }
        if ["arm ", "disarm "].contains(start) && category != .security { return nil }
        // Security accessories open a status screen. The user must choose
        // the desired change there and authenticate to iOS.
        let omitted = [
            "the", "my", "all", "in", "at", "to", "on", "off", "open", "closed", "locked", "unlocked", "status",
            "of", "apple", "home", "brightness", "speed",
        ]
        let query = words.filter { !omitted.contains($0) }.joined(separator: " ")
        return HomeRequest(category: category, query: query, suggestion: setting)
    }
}

struct HomeSetting: Equatable, Sendable {
    let property: HomeProperty
    let value: Double
    init(_ property: HomeProperty, _ value: Double) {
        self.property = property
        self.value = value
    }
}

enum HomeProperty: String, Sendable, Equatable {
    case power = "Power"
    case brightness = "Brightness"
    case speed = "Speed"
    case temperature = "Temperature"
    case setPoint = "Target temperature"
    case humidity = "Humidity"
    case position = "Open position"
    case lock = "Lock"
    case garage = "Garage door"
    case security = "Security system"
    case motion = "Motion"
    case contact = "Contact"

    var sensitive: Bool { self == .lock || self == .garage || self == .security }

    var choices: [String]? {
        switch self {
        case .power: ["Off", "On"]
        case .lock: ["Unlocked", "Locked"]
        case .garage: ["Open", "Closed"]
        case .security: ["Stay", "Away", "Night", "Disarmed"]
        default: nil
        }
    }

    var limits: ClosedRange<Double>? {
        if let choices { return 0...Double(choices.count - 1) }
        switch self {
        case .brightness, .speed, .position: return 0...100
        case .setPoint: return 10...32
        default: return nil
        }
    }

    func display(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "Unavailable" }
        if let choices, let index = Int(exactly: value), choices.indices.contains(index) {
            return choices[index]
        }
        switch self {
        case .temperature, .setPoint:
            let celsius = value.formatted(.number.precision(.fractionLength(0...2)))
            let fahrenheit = (value * 9 / 5 + 32).formatted(.number.precision(.fractionLength(0...2)))
            return "\(celsius) °C (\(fahrenheit) °F)"
        case .humidity, .brightness, .speed, .position:
            return value.formatted(.number.precision(.fractionLength(0...2))) + "%"
        case .lock: return value == 2 ? "Jammed" : "Unknown"
        case .garage:
            return value == 2 ? "Opening" : value == 3 ? "Closing" : value == 4 ? "Stopped" : "Unknown"
        case .security: return value == 4 ? "Alarm triggered" : "Unknown"
        case .contact: return value == 0 ? "Closed" : value == 1 ? "Open" : "Unknown"
        case .motion: return value == 1 ? "Detected" : value == 0 ? "Clear" : "Unknown"
        default: return "Unknown"
        }
    }
}
