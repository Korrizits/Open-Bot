import Foundation

// Parse just the owner's calendar and reminder requests. These types contain
// no EventKit objects, system identifiers or authorization state. The date
// range is computed when the user opens the sheet, in the phone's calendar.
enum AgendaRange: String, CaseIterable, Equatable, Codable, Sendable {
    case day = "Day"
    case tomorrow = "Tomorrow"
    case week = "Week"
    case nextWeek = "Next week"
    case month = "Month"

    func span(around date: Date, calendar: Calendar = .current) throws -> DateInterval {
        let unit: Calendar.Component =
            switch self {
            case .day, .tomorrow: .day
            case .week, .nextWeek: .weekOfYear
            case .month: .month
            }
        let offset = self == .nextWeek || self == .tomorrow ? 1 : 0
        guard let anchor = calendar.date(byAdding: unit, value: offset, to: date),
            let boundary = calendar.dateInterval(of: unit, for: anchor)
        else {
            throw BotError("Select a different date.")
        }
        return boundary
    }
}

struct PhoneAgenda: Equatable, Sendable {
    enum Source: String, Sendable {
        case calendar = "Calendar"
        case reminders = "Reminders"
    }
    enum Action: Equatable, Sendable { case view, edit, delete, complete }

    let source: Source
    var range: AgendaRange = .day
    var action: Action = .view
    var search: String = ""

    static func parse(_ raw: String) -> Self? {
        let text = raw.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
        guard !text.isEmpty, !text.contains(where: \.isNewline), text.count <= 500 else { return nil }
        let command = text.key.replacingOccurrences(of: "’", with: "'")
        let views = [
            "show my calendar", "what's on my calendar", "what is on my calendar",
            "show my schedule", "what's on my schedule", "what do i have", "/calendar", "list my events",
        ]
        let spans: [(String, AgendaRange)] = [
            ("today", .day), ("tomorrow", .tomorrow),
            ("this week", .week), ("next week", .nextWeek), ("this month", .month),
        ]
        for view in views {
            if command == view && view != "what do i have" { return Self(source: .calendar) }
            for (word, interval) in spans where command == view + " " + word {
                return Self(source: .calendar, range: interval)
            }
        }
        let commands: [(String, Source, Action)] = [
            ("find event", .calendar, .view), ("find calendar event", .calendar, .view),
            ("edit event", .calendar, .edit), ("edit my event", .calendar, .edit),
            ("edit calendar event", .calendar, .edit), ("change my event", .calendar, .edit),
            ("delete event", .calendar, .delete), ("delete calendar event", .calendar, .delete),
            ("delete my event", .calendar, .delete), ("cancel my event", .calendar, .delete),
            ("find reminder", .reminders, .view), ("edit reminder", .reminders, .edit),
            ("change reminder", .reminders, .edit), ("delete reminder", .reminders, .delete),
            ("complete reminder", .reminders, .complete), ("check off reminder", .reminders, .complete),
            ("check off my reminder", .reminders, .complete), ("mark reminder complete", .reminders, .complete),
        ]
        for (prefix, source, action) in commands where command == prefix || command.hasPrefix(prefix + " ") {
            let term = String(text.dropFirst(prefix.count)).trimmed
            return Self(
                source: source, range: source == .calendar ? .month : .day, action: action,
                search: term.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")))
        }
        return nil
    }

    var instruction: String {
        switch action {
        case .view: "Choose the details to add to your draft."
        case .edit: "Choose the item you want to edit."
        case .delete: "Select the item to delete, then review the confirmation."
        case .complete: "Choose an open reminder to mark complete."
        }
    }
}

struct ScheduledTitle: Equatable, Sendable {
    let title: String
    var date: Date?
    var hasTime = false

    // Only strip a scheduling phrase if its complete date is unambiguous.
    // A bare “at 8” stays editable rather than guessing AM or PM.
    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Self {
        let title = raw.trimmed
        let original = Self(title: title)
        guard title.count <= 500, !title.contains(where: \.isNewline) else { return original }
        let pattern = #"^(.+?)(?:\s+(today|tomorrow))?(?:\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
            let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
        else { return original }
        func part(_ i: Int) -> String {
            guard let range = Range(match.range(at: i), in: title) else { return "" }
            return String(title[range]).trimmed
        }
        let name = part(1)
        let day = part(2).key
        guard !name.isEmpty, !day.isEmpty || !part(3).isEmpty,
            var date = calendar.date(
                byAdding: .day, value: day == "tomorrow" ? 1 : 0,
                to: calendar.startOfDay(for: now))
        else { return original }
        if part(3).isEmpty { return Self(title: name, date: date) }
        guard var hour = Int(part(3)), (0...23).contains(hour) else { return original }
        let minute = Int(part(4)) ?? 0
        guard minute < 60 else { return original }
        let meridiem = part(5).key
        if !meridiem.isEmpty {
            guard (1...12).contains(hour) else { return original }
            hour = hour % 12 + (meridiem == "pm" ? 12 : 0)
        } else if hour <= 12 && part(4).isEmpty {
            return original
        }
        func time(on start: Date) -> Date? {
            guard
                let result = calendar.date(
                    bySettingHour: hour, minute: minute, second: 0, of: start,
                    matchingPolicy: .strict, repeatedTimePolicy: .first),
                calendar.isDate(start, inSameDayAs: result)
            else { return nil }
            return result
        }
        if day.isEmpty, let current = time(on: date), current <= now,
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: date)
        {
            date = tomorrow
        }
        guard let due = time(on: date) else { return original }
        return Self(title: name, date: due, hasTime: true)
    }
}

// The draft can contain an unfinished question. Preserve it exactly, leave
// system information out of model history, and copy only selected rows.
enum SelectedDetails {
    static let limit = 8000

    static func adding(_ values: [String], to original: String) throws -> String {
        let lines = values.map(\.trimmed).filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw BotError("Select something to add to your draft.") }
        let result = (original.isEmpty ? "" : original + "\n\n") + lines.joined(separator: "\n")
        guard result.count <= limit else { throw BotError("Choose fewer details or shorten the text.") }
        return result
    }
}
