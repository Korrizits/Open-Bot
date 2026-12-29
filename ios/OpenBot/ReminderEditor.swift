import EventKit
import SwiftUI

struct ReminderRoute: Identifiable {
    let id = UUID()
    var item: AgendaItem?
    var initial = ""
}

struct ReminderEditor: View {
    let route: ReminderRoute
    let receipt: (String) -> Void
    @State private var store = EKEventStore()
    @State private var title = ""
    @State private var due = Date().addingTimeInterval(3600)
    @State private var dated = false
    @State private var timed = false
    @State private var priority = 0
    @State private var list = ""
    @State private var lists: [EKCalendar] = []
    @State private var ready = false
    @State private var reviewing = false
    @State private var problem: String?
    @State private var issue: String?
    @State private var attempt = 0
    @State private var original: DateComponents?
    @State private var changeDue = false
    @State private var alert = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open

    private var selected: EKCalendar? { lists.first { $0.calendarIdentifier == list } }
    private var dueText: String {
        guard dated else { return "No due date" }
        return due.formatted(date: .abbreviated, time: timed ? .shortened : .omitted)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let issue {
                    Text(issue)
                    Button("Try again") { attempt += 1 }
                    Button("Open Settings") {
                        if let link = URL(string: UIApplication.openSettingsURLString) { open(link) }
                    }
                } else if ready {
                    Section {
                        TextField("What should I remember?", text: $title, axis: .vertical).lineLimit(1...6)
                            .accessibilityIdentifier("reminder.title")
                        Picker("List", selection: $list) {
                            ForEach(lists, id: \.calendarIdentifier) { calendar in
                                Text(calendar.title + " · " + calendar.source.title).tag(
                                    calendar.calendarIdentifier)
                            }
                        }.disabled(route.item != nil)
                        Picker("Priority", selection: $priority) {
                            Text("None").tag(0)
                            Text("Low").tag(9)
                            Text("Medium").tag(5)
                            Text("High").tag(1)
                            if ![0, 1, 5, 9].contains(priority) { Text("Current").tag(priority) }
                        }
                    }
                    Section {
                        if route.item != nil {
                            Toggle("Change due date", isOn: $changeDue)
                        }
                        if changeDue || route.item == nil {
                            Toggle("Date", isOn: $dated).accessibilityIdentifier("reminder.dated")
                            if dated {
                                DatePicker("Due", selection: $due, displayedComponents: .date)
                                Toggle("Time", isOn: $timed)
                                if timed {
                                    DatePicker("At", selection: $due, displayedComponents: .hourAndMinute)
                                    if route.item == nil { Toggle("Alert at due time", isOn: $alert) }
                                }
                            }
                        } else {
                            LabeledContent("Due", value: route.item?.display ?? "No due date")
                        }
                    } footer: {
                        Text(
                            route.item == nil
                                ? "The reminder is saved to the list you select. Your account may sync it to your other devices."
                                : "Changes affect this reminder only. Any existing alerts and notes will stay in place."
                        )
                    }
                } else {
                    ProgressView("Opening Reminders…")
                }
            }
            .navigationTitle(route.item == nil ? "New reminder" : "Edit reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review") { reviewing = true }
                        .disabled(!ready || title.trimmed.isEmpty || selected == nil)
                        .accessibilityIdentifier("reminder.review")
                }
            }
            .task(id: attempt) { await load() }
            .alert(route.item == nil ? "Add to Reminders?" : "Save reminder?", isPresented: $reviewing) {
                Button(route.item == nil ? "Add reminder" : "Save changes") { save() }
                    .accessibilityIdentifier("reminder.confirm")
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text(
                    [
                        title.trimmed, selected?.title ?? "",
                        route.item == nil || changeDue ? dueText : route.item?.display ?? "",
                    ].joined(separator: "\n"))
            }
            .problem($problem)
        }
    }

    private func load() async {
        ready = false
        issue = nil
        do {
            try await AgendaStore.allow(.reminders, store: store)
            lists = store.calendars(for: .reminder).filter(\.allowsContentModifications)
            if let item = route.item {
                let reminder = try AgendaStore.reminder(item, in: store)
                title = item.title
                list = reminder.calendar.calendarIdentifier
                priority = reminder.priority
                original = reminder.dueDateComponents
                if let date = item.date {
                    dated = true
                    timed = original?.hour != nil
                    due = date
                }
            } else {
                let suggestion = ScheduledTitle.parse(route.initial)
                title = suggestion.title
                list =
                    store.defaultCalendarForNewReminders()?.calendarIdentifier ?? lists.first?
                    .calendarIdentifier ?? ""
                if let date = suggestion.date {
                    due = date
                    dated = true
                    timed = suggestion.hasTime
                }
            }
            guard selected != nil else { throw BotError("Choose a writable list in Reminders first.") }
            ready = true
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func save() {
        do {
            let checked = try title.checked("a reminder title", limit: 500)
            guard let selected, selected.allowsContentModifications else { throw AgendaStore.changed }
            let changingDate = route.item == nil || changeDue
            var components: DateComponents?
            if changingDate && dated {
                components = Calendar.current.dateComponents(
                    timed ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due)
                components?.calendar = Calendar.current
                if route.item == nil && timed && alert, let components,
                    let moment = Calendar.current.date(from: components), moment <= Date()
                {
                    throw BotError("Choose a future time or turn off the alert.")
                }
            }
            let value: EKReminder
            if let item = route.item {
                value = try AgendaStore.reminder(item, in: store)
                guard value.dueDateComponents == original else { throw AgendaStore.changed }
                if let start = value.startDateComponents, let components,
                    let initial = (start.calendar ?? .current).date(from: start),
                    let revised = Calendar.current.date(from: components), revised < initial
                {
                    throw BotError("Choose a due date after the reminder’s start date.")
                }
            } else {
                value = EKReminder(eventStore: store)
                value.calendar = selected
            }
            value.title = checked
            value.priority = priority
            if changingDate { value.dueDateComponents = components }
            if route.item == nil && dated && timed && alert, let components,
                let time = Calendar.current.date(from: components)
            {
                value.addAlarm(EKAlarm(absoluteDate: time))
            }
            try store.save(value, commit: true)
            receipt(route.item == nil ? "Added to Reminders." : "Updated the reminder.")
            dismiss()
        } catch {
            store.reset()
            problem = error.localizedDescription
            attempt += 1
        }
    }
}
