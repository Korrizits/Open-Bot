import Foundation

// Recognition only. Scheduling requires the user's explicit confirmation in
// AlarmKit's foreground editor, even for an unambiguous command.
enum ClockRequest: Equatable, Sendable {
    case timer(Int)
    case alarm(hour: Int, minute: Int)

    static let defaultTimer = Self.timer(300)
    static let defaultAlarm = Self.alarm(hour: 7, minute: 0)

    static func parse(_ raw: String) -> Self? {
        let value = raw.key.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        guard !value.contains(where: \.isNewline), value.count <= 180 else { return nil }
        let phrase = value.hasPrefix("please ") ? String(value.dropFirst(7)) : value
        if ["/timer", "start a timer", "set a timer"].contains(phrase) { return defaultTimer }
        if ["/alarm", "set an alarm", "new alarm"].contains(phrase) { return defaultAlarm }
        if let parts = match(
            #"^(?:/alarm\s+|(?:set\s+(?:an?\s+)?alarm\s+(?:for\s+|at\s+)?|wake me up at\s+))(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#,
            in: phrase)
        {
            guard var hour = Int(parts[0]), (0...23).contains(hour) else { return nil }
            let minute = Int(parts[1]) ?? 0
            guard (0...59).contains(minute) else { return nil }
            if !parts[2].isEmpty {
                guard (1...12).contains(hour) else { return nil }
                hour = (hour % 12) + (parts[2] == "pm" ? 12 : 0)
            }
            return .alarm(hour: hour, minute: minute)
        }
        let duration: String
        if let values = match(#"^(?:/timer|(?:set|start)\s+(?:a\s+)?timer(?:\s+for)?)\s+(.+)$"#, in: phrase) {
            duration = values[0]
        } else if let values = match(#"^(?:start|set)\s+(?:a\s+)?(.+?)\s+timer$"#, in: phrase) {
            duration = values[0]
        } else {
            return nil
        }
        let expression =
            #"^(?:(\d{1,2})[- ]*(?:hours?|hrs?|h)\s*)?(?:(\d{1,4})[- ]*(?:minutes?|mins?|m)\s*)?(?:(\d{1,5})[- ]*(?:seconds?|secs?|s))?$"#
        guard let components = match(expression, in: duration) else { return nil }
        let values = components.map { Int($0) ?? 0 }
        let seconds = values[0] * 3600 + values[1] * 60 + values[2]
        guard (1...86400).contains(seconds) else { return nil }
        return .timer(seconds)
    }

    private static func match(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (1..<result.numberOfRanges).map {
            guard let range = Range(result.range(at: $0), in: text) else { return "" }
            return String(text[range])
        }
    }

    func next(after now: Date, calendar: Calendar = .current) throws -> Date {
        switch self {
        case .timer(let seconds):
            guard (1...86400).contains(seconds) else { throw BotError("Choose a timer up to 24 hours.") }
            return now.addingTimeInterval(TimeInterval(seconds))
        case .alarm(let hour, let minute):
            guard (0...23).contains(hour), (0...59).contains(minute),
                let date = calendar.nextDate(
                    after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                    matchingPolicy: .strict, repeatedTimePolicy: .first),
                date.timeIntervalSince(now) <= 86_400
            else { throw BotError("Choose a time that occurs within the next 24 hours.") }
            return date
        }
    }

    static func interval(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
