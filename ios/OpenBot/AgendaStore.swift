import EventKit
import Foundation

// Snapshot system data while it is visible. Only explicitly selected strings
// are ever copied into a workspace. No EventKit identifier leaves the sheet.
struct AgendaItem: Identifiable, Equatable, Sendable {
    let id: String
    let key: String
    let title: String
    let calendar: String
    let changed: Date?
    let display: String
    let date: Date?
    let editable: Bool
    let completed: Bool

    init(event: EKEvent) {
        key = event.eventIdentifier ?? event.calendarItemIdentifier
        id = key + "/" + String(event.startDate.timeIntervalSinceReferenceDate)
        title = event.title?.trimmed.nonEmptyTitle ?? "Event"
        calendar = event.calendar.title
        changed = event.lastModifiedDate
        date = event.startDate
        editable =
            event.calendar.allowsContentModifications && !event.hasRecurrenceRules
            && !event.isDetached && !event.hasAttendees && event.eventIdentifier != nil
        completed = false
        let day = event.startDate.formatted(date: .abbreviated, time: .omitted)
        display =
            event.isAllDay
            ? day + " · All day"
            : event.startDate.formatted(date: .abbreviated, time: .shortened) + " – "
                + event.endDate.formatted(
                    date: Calendar.current.isDate(event.startDate, inSameDayAs: event.endDate)
                        ? .omitted : .abbreviated, time: .shortened)
    }

    init(reminder: EKReminder) {
        key = reminder.calendarItemIdentifier
        id = key
        title = reminder.title?.trimmed.nonEmptyTitle ?? "Reminder"
        calendar = reminder.calendar.title
        changed = reminder.lastModifiedDate
        editable = reminder.calendar.allowsContentModifications && !reminder.hasRecurrenceRules
        completed = reminder.isCompleted
        if let due = reminder.dueDateComponents, let value = (due.calendar ?? Calendar.current).date(from: due)
        {
            date = value
            display = value.formatted(date: .abbreviated, time: due.hour == nil ? .omitted : .shortened)
        } else {
            date = nil
            display = "No due date"
        }
    }

    var line: String { (completed ? "✓ " : "") + title + " · " + display }
}

extension String {
    fileprivate var nonEmptyTitle: String? { isEmpty ? nil : self }
}

@MainActor enum AgendaStore {
    static func allow(_ source: PhoneAgenda.Source, store: EKEventStore) async throws {
        let accepted: Bool
        if source == .calendar {
            accepted = try await store.requestFullAccessToEvents()
        } else {
            accepted = try await store.requestFullAccessToReminders()
        }
        try Task.checkCancellation()
        guard accepted else {
            throw BotError("Allow access to \(source.rawValue) in iPhone Settings, then try again.")
        }
    }

    static func load(
        _ source: PhoneAgenda.Source, store: EKEventStore, range: AgendaRange,
        date: Date, completed: Bool
    ) async throws -> [AgendaItem] {
        try await allow(source, store: store)
        if source == .calendar {
            let span = try range.span(around: date)
            let predicate = store.predicateForEvents(withStart: span.start, end: span.end, calendars: nil)
            return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map(
                AgendaItem.init(event:))
        }
        let predicate =
            completed
            ? store.predicateForReminders(in: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let items: [AgendaItem] = await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(AgendaItem.init(reminder:)))
            }
        }
        try Task.checkCancellation()
        return items.sorted {
            if $0.completed != $1.completed { return !$0.completed }
            if $0.date != $1.date { return ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    static let changed = BotError("This item has changed or is no longer editable. Reload it and try again.")

    static func calendarEvent(_ item: AgendaItem, in store: EKEventStore) throws -> EKEvent {
        guard item.editable, let event = store.event(withIdentifier: item.key),
            event.refresh(), AgendaItem(event: event) == item
        else { throw changed }
        return event
    }

    static func reminder(_ item: AgendaItem, in store: EKEventStore) throws -> EKReminder {
        guard item.editable, let value = store.calendarItem(withIdentifier: item.key) as? EKReminder,
            value.refresh(), AgendaItem(reminder: value) == item
        else { throw changed }
        return value
    }

    static func remove(_ item: AgendaItem, from source: PhoneAgenda.Source, in store: EKEventStore) throws {
        if source == .calendar {
            try store.remove(calendarEvent(item, in: store), span: .thisEvent, commit: true)
        } else {
            try store.remove(reminder(item, in: store), commit: true)
        }
    }

    static func toggle(_ item: AgendaItem, in store: EKEventStore) throws {
        let record = try reminder(item, in: store)
        record.isCompleted.toggle()
        try store.save(record, commit: true)
    }
}
