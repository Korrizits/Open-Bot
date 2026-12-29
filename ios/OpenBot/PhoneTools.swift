import EventKit
import MessageUI
import SwiftUI

private struct PhoneSheet: Identifiable {
    enum Action {
        case clock(ClockRequest, Draft?)
        case location
        case home(HomeRequest)
        case event(SystemEvent)
        case reminder(ReminderRoute)
        case agenda(PhoneAgenda)
        case contact
        case search(String)
        case details(ContactChoice)
        case mail(String)
        case message(String)
    }
    let id = UUID()
    let action: Action
}

// A phone action always starts with the owner. Tool data is kept separate
// from the editable prompt so a contact name or event title can't act as a
// bot address, website or device command.
struct PhoneTools: View {
    let room: UUID
    var requested: PhoneRequest?
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var store = EKEventStore()
    @State private var problem: String?
    @State private var sheet: PhoneSheet?
    @State private var chosen: ContactChoice?
    @State private var attached = false
    @State private var began = false
    @State private var original: Draft?
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityIdentifier("phone.receipt")
                }
                Section {
                    action("Calendar", "calendar", "agenda") { show(.agenda(PhoneAgenda(source: .calendar))) }
                    action("Reminders", "list.bullet", "reminders") {
                        show(.agenda(PhoneAgenda(source: .reminders)))
                    }
                    action("Choose one contact", "person.crop.circle", "contact") { show(.contact) }
                    action("Search contacts", "person.2", "directory") { show(.search("")) }
                    action("My location", "location", "position") { show(.location) }
                } header: {
                    Text("Choose details")
                } footer: {
                    Text(
                        "Select what you want to add to your draft. Choose one contact works without granting address book access. You can edit the selected details before sending."
                    )
                }
                Section {
                    action("Apple Home", "house", "home") { show(.home(HomeRequest())) }
                    action("Timers & alarms", "timer", "clock") { show(.clock(.defaultTimer, nil)) }
                    action("New calendar event", "calendar.badge.plus", "newEvent") { show(.event(.new())) }
                    action("New reminder", "checklist", "newReminder") { show(.reminder(ReminderRoute())) }
                    if MFMailComposeViewController.canSendMail() {
                        action("Draft in Mail", "envelope", "mail") { show(.mail(composeText)) }
                    }
                    if MFMessageComposeViewController.canSendText() {
                        action("Draft in Messages", "message", "messages") { show(.message(composeText)) }
                    }
                } header: {
                    Text("Actions")
                } footer: {
                    Text(
                        "You review changes on this iPhone. Selected accounts may sync events and reminders. Only the system composer can send a message."
                    )
                }
                Section {
                    NavigationLink {
                        DeviceAccess()
                    } label: {
                        Label("Connected apps", systemImage: "link")
                    }
                }
            }
            .navigationTitle("This iPhone").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } }
            }
            .task {
                guard !began else { return }
                began = true
                guard let current = app.conversation(room, at: thread), !current.isGroup, !current.hidden else {
                    problem = "Choose a private chat first."
                    return
                }
                if requested != nil && PhoneRequest.suggest(current) == requested { original = current.draft }
                if case .times(let request) = requested {
                    guard let original else {
                        problem = "The request changed. Try again in chat."
                        return
                    }
                    do {
                        let options = try await AgendaStore.openings(request, store: store)
                        try Task.checkCancellation()
                        try app.showOpenings(options, in: room, original: original, thread: thread)
                        dismiss()
                    } catch {
                        if !Task.isCancelled { problem = error.localizedDescription }
                    }
                    return
                }
                startRequested()
            }
            .sheet(item: $sheet, onDismiss: finished) { item in
                switch item.action {
                case .clock(let value, let draft):
                    ClockEditor(chat: room, initial: value, original: draft, thread: thread)
                case .home(let request): HomePanel(request: request, receipt: record)
                case .location:
                    LocationEditor { value in
                        do { try attach(value) } catch { problem = error.localizedDescription }
                        sheet = nil
                    }
                case .event(let event): EventEditor(store: store, selection: event, receipt: record)
                case .reminder(let route): ReminderEditor(route: route, receipt: record)
                case .agenda(let agenda): AgendaPicker(agenda, attach: attach, receipt: record)
                case .contact:
                    SingleContactPicker { value in
                        chosen = value
                        sheet = nil
                    }
                case .search(let query): ContactList(search: query, attach: attach)
                case .details(let value): ChooseContactDetails(contact: value, attach: attach)
                case .mail(let text): MailEditor(bodyText: text)
                case .message(let text): MessageEditor(bodyText: text)
                }
            }
            .problem($problem)
        }
    }

    private func action(_ title: String, _ icon: String, _ code: String, run: @escaping () -> Void) -> some View
    {
        Button(action: run) { Label(title, systemImage: icon) }.accessibilityIdentifier("phone." + code)
    }

    private func show(_ value: PhoneSheet.Action) { sheet = PhoneSheet(action: value) }

    private var composeText: String {
        guard let chat = app.conversation(room, at: thread) else { return "" }
        if !chat.draft.text.trimmed.isEmpty { return chat.draft.text }
        guard let item = chat.posts.last, item.role == .bot, item.partOfHistory else { return "" }
        return item.text
    }

    private func startRequested() {
        switch requested {
        case .clock(let value): show(.clock(value, original))
        case .home(let request): show(.home(request))
        case .location: show(.location)
        case .event: show(.event(.new()))
        case .newEvent(let description): show(.event(.new(description)))
        case .today: show(.agenda(PhoneAgenda(source: .calendar)))
        case .reminders: show(.agenda(PhoneAgenda(source: .reminders)))
        case .agenda(let value): show(.agenda(value))
        case .contact: show(.contact)
        case .lookup(let query): show(.search(query))
        case .remind(let text): show(.reminder(ReminderRoute(initial: text)))
        case .mail:
            if MFMailComposeViewController.canSendMail() {
                show(.mail(""))
            } else {
                problem = "Configure Mail on this iPhone first."
            }
        case .textMessage(let text):
            if MFMessageComposeViewController.canSendText() {
                show(.message(text))
            } else {
                problem = "Messages is unavailable on this iPhone."
            }
        case .routine, .times, nil: break
        }
    }

    private func finished() {
        if let chosen {
            self.chosen = nil
            show(.details(chosen))
        } else if attached {
            dismiss()
        } else {
            original = nil
        }
    }

    private func attach(_ value: String) throws {
        guard let current = app.conversation(room, at: thread), !current.isGroup, !current.hidden,
            !current.draft.hasWebSources
        else {
            throw BotError("Use a private chat without web sources to add iPhone details.")
        }
        let updated = try SelectedDetails.adding([value], to: current.draft.phoneData ?? "")
        try app.change { state in state.edit(room) { $0[draftFor: thread].phoneData = updated } }
        attached = true
    }

    private func record(_ text: String) {
        result = text
        do {
            try app.change { state in
                state.edit(room) { chat in
                    guard !chat.isGroup else { return }
                    guard chat.conversation(at: thread) != nil else { return }
                    if let original, chat[draftFor: thread] == original {
                        chat.posts.append(
                            Post(role: .user, text: original.text, privateCommand: true, threadID: thread))
                        chat[draftFor: thread] = Draft()
                    }
                    chat.posts.append(Post(role: .local, text: text, privateCommand: true, threadID: thread))
                    chat.updated = Date()
                }
            }
            original = nil
        } catch {
            result = text + " The chat receipt could not be saved."
        }
    }
}
