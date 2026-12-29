import ContactsUI
import EventKit
import EventKitUI
import MessageUI
import SwiftUI

private struct ClockEntry: Identifiable {
    let id = UUID()
    let request: ClockRequest
    let original: Draft?
}

// Only explicit menu choices can open a system sheet or request access.
// No model output is parsed as a command. Read results enter an editable draft.
struct PhoneTools: View {
    let room: UUID
    var requested: PhoneRequest?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var store = EKEventStore()
    @State private var working = false
    @State private var problem: String?
    @State private var event = false
    @State private var contact = false
    @State private var mail = false
    @State private var clockEntry: ClockEntry?
    @State private var showLocation = false
    @State private var title = ""
    @State private var due = Date().addingTimeInterval(3600)
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        Task { await calendar() }
                    } label: {
                        Label("Today’s calendar", systemImage: "calendar")
                    }
                    Button {
                        Task { await reminders() }
                    } label: {
                        Label("Open reminders", systemImage: "list.bullet")
                    }
                    Button {
                        contact = true
                    } label: {
                        Label("Choose contact", systemImage: "person.crop.circle")
                    }
                    Button { showLocation = true } label: {
                        Label("My location", systemImage: "location")
                    }
                } header: {
                    Text("Add to draft")
                } footer: {
                    Text(
                        "Choose what to include on this iPhone. You can edit or remove it before sending. These actions never send automatically."
                    )
                }
                Section {
                    Button {
                        clockEntry = ClockEntry(request: .defaultTimer, original: nil)
                    } label: {
                        Label("Timers & alarms", systemImage: "timer")
                    }
                    Button {
                        event = true
                    } label: {
                        Label("New calendar event", systemImage: "calendar.badge.plus")
                    }
                    if MFMailComposeViewController.canSendMail() {
                        Button {
                            mail = true
                        } label: {
                            Label("Draft in Mail", systemImage: "envelope")
                        }
                    }
                } footer: {
                    Text("You’ll review details in the system editor. Your selected account may sync changes.")
                }
                Section("New reminder") {
                    TextField("What should I remember?", text: $title)
                    DatePicker("Due", selection: $due, in: Date()...)
                    Button("Review reminder") { confirm = true }.disabled(title.trimmed.isEmpty)
                }
                if working { ProgressView("Waiting for this iPhone…") }
            }
            .disabled(working)
            .navigationTitle("This iPhone").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } }
            }
            .task {
                switch requested {
                case .clock(let request):
                    clockEntry = ClockEntry(request: request, original: originalClockDraft)
                case .location: showLocation = true
                case .event: event = true
                case .today: await calendar()
                case .reminders: await reminders()
                case .contact: contact = true
                case .remind(let text): title = text
                case .mail:
                    if MFMailComposeViewController.canSendMail() {
                        mail = true
                    } else {
                        problem = "Configure Mail on this iPhone first."
                    }
                case .routine, nil: break
                }
            }
            .sheet(item: $clockEntry) { entry in
                ClockEditor(chat: room, initial: entry.request, original: entry.original)
            }
            .sheet(isPresented: $showLocation) {
                LocationEditor { value in
                    showLocation = false
                    append(value)
                }
            }
            .sheet(isPresented: $event) { EventEditor(store: store) }
            .sheet(isPresented: $mail) {
                let chat = app.room(room)
                let text = requested == .mail ? "" : (chat?.draft.text.trimmed ?? "")
                MailEditor(bodyText: text.isEmpty ? (chat?.posts.last?.text ?? "") : text)
            }
            .sheet(isPresented: $contact) {
                ContactPicker { value in
                    contact = false
                    if let value { append(value) }
                }
            }
            .confirmationDialog("Add to Reminders?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Add reminder") { Task { await addReminder() } }
            } message: {
                Text(title.trimmed + "\n" + due.formatted())
            }
            .problem($problem)
        }
    }

    private var originalClockDraft: Draft? {
        guard case .clock = requested, let current = app.room(room),
            PhoneRequest.suggest(current) == requested else { return nil }
        return current.draft
    }

    private func append(_ text: String) {
        guard app.room(room)?.isGroup == false else { return }
        app.editDraft(room) { $0.text += ($0.text.isEmpty ? "" : "\n\n") + text }
        dismiss()
    }

    private func calendar() async {
        working = true
        defer { working = false }
        do {
            guard try await store.requestFullAccessToEvents() else {
                throw BotError("Allow Calendar access in Settings to add today’s events to a draft.")
            }
            guard let day = Calendar.current.dateInterval(of: .day, for: Date()) else { return }
            let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
            let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
            let list = events.prefix(20).map { value in
                let when =
                    value.isAllDay ? "All day" : value.startDate.formatted(date: .omitted, time: .shortened)
                return "\(when) · \(value.title ?? "Untitled")"
            }
            if list.isEmpty {
                problem = "No events today."
                return
            }
            append("Today’s calendar\n" + list.joined(separator: "\n"))
        } catch { problem = error.localizedDescription }
    }

    private func reminders() async {
        working = true
        defer { working = false }
        do {
            guard try await store.requestFullAccessToReminders() else {
                throw BotError("Allow Reminders access in Settings.")
            }
            let predicate = store.predicateForIncompleteReminders(
                withDueDateStarting: nil, ending: nil, calendars: nil)
            let list: [String] = await withCheckedContinuation { next in
                _ = store.fetchReminders(matching: predicate) { records in
                    next.resume(returning: (records ?? []).prefix(20).compactMap(\.title))
                }
            }
            if list.isEmpty {
                problem = "No open reminders."
                return
            }
            append("Open reminders\n" + list.map { "• " + $0 }.joined(separator: "\n"))
        } catch { problem = error.localizedDescription }
    }

    private func addReminder() async {
        working = true
        defer { working = false }
        do {
            guard try await store.requestFullAccessToReminders() else {
                throw BotError("Allow Reminders access in Settings.")
            }
            guard let calendar = store.defaultCalendarForNewReminders() else {
                throw BotError("Choose a default reminders list first.")
            }
            let reminder = EKReminder(eventStore: store)
            reminder.title = try title.checked("a title", limit: 500)
            reminder.calendar = calendar
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
            try store.save(reminder, commit: true)
            title = ""
            if case .remind = requested, let current = app.room(room),
                PhoneRequest.suggest(current) == requested
            {
                app.editDraft(room) { $0.text = "" }
            }
            problem = "Added to Reminders."
        } catch { problem = error.localizedDescription }
    }
}

private struct ContactPicker: UIViewControllerRepresentable {
    let result: (String?) -> Void
    func makeCoordinator() -> Delegate { Delegate(result) }
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let view = CNContactPickerViewController()
        view.delegate = context.coordinator
        view.displayedPropertyKeys = [CNContactPhoneNumbersKey, CNContactEmailAddressesKey]
        return view
    }
    func updateUIViewController(_ view: CNContactPickerViewController, context: Context) {}
    final class Delegate: NSObject, CNContactPickerDelegate {
        let result: (String?) -> Void
        init(_ result: @escaping (String?) -> Void) { self.result = result }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { result(nil) }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            let full = CNContactFormatter.string(from: contact, style: .fullName) ?? "Contact"
            let phone = contact.phoneNumbers.first?.value.stringValue
            let email = contact.emailAddresses.first?.value as String?
            result([full, phone, email].compactMap { $0 }.joined(separator: "\n"))
        }
    }
}

private struct EventEditor: UIViewControllerRepresentable {
    let store: EKEventStore
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Delegate { Delegate(dismiss) }
    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.editViewDelegate = context.coordinator
        editor.event = EKEvent(eventStore: store)
        return editor
    }
    func updateUIViewController(_ editor: EKEventEditViewController, context: Context) {}
    final class Delegate: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }
        func eventEditViewController(
            _ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction
        ) {
            Task { @MainActor [dismiss] in dismiss() }
        }
    }
}

private struct MailEditor: UIViewControllerRepresentable {
    let bodyText: String
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Delegate { Delegate(dismiss) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let editor = MFMailComposeViewController()
        editor.mailComposeDelegate = context.coordinator
        editor.setMessageBody(bodyText, isHTML: false)
        return editor
    }
    func updateUIViewController(_ editor: MFMailComposeViewController, context: Context) {}
    final class Delegate: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(
            _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
            error: Error?
        ) { Task { @MainActor [dismiss] in dismiss() } }
    }
}
