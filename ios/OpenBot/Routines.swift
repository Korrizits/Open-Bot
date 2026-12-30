import SwiftUI
import UserNotifications

enum RoutineScheduler {
    static func cancel(_ item: Routine) {
        let ids = (0..<5).map { "\(item.id)-\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func save(_ item: Routine, in room: UUID) async throws {
        if !item.enabled || item.isLocal {
            cancel(item)
            return
        }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw BotError("Enable Open Bot notifications in Settings or save the routine with reminders off.")
        }
        let others = await center.pendingNotificationRequests().filter {
            !$0.identifier.hasPrefix(item.id.uuidString)
        }
        guard others.count + item.dates.count <= 60 else {
            throw BotError("Pause another routine before enabling this reminder.")
        }
        cancel(item)
        do {
            for (offset, date) in item.dates.enumerated() {
                let content = UNMutableNotificationContent()
                content.title = "Routine ready"
                content.body = "Tap to review the prompt in Open Bot."
                content.sound = .default
                content.userInfo = ["room": room.uuidString, "routine": item.id.uuidString]
                let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: true)
                let request = UNNotificationRequest(
                    identifier: "\(item.id)-\(offset)", content: content, trigger: trigger)
                try await center.add(request)
            }
        } catch {
            cancel(item)
            throw BotError("Couldn’t schedule this reminder. Check notification access and try again.")
        }
    }

    @MainActor static func commit(
        _ input: Routine, in id: UUID, app: Workshop, previous: Routine?, source: String? = nil,
        thread: UUID? = nil
    ) async throws {
        guard let room = app.room(id), room.routines.first(where: { $0.id == input.id }) == previous else {
            throw BotError("This routine changed. Reopen it and try again.")
        }
        var item = input
        item.name = try item.name.checked("a name", limit: 80)
        item.prompt = try item.prompt.checked("a prompt", limit: 6000)
        guard item.validSchedule else { throw BotError("Choose a valid time and day.") }
        if item.enabled { try item.validateLocal(in: room, workspace: app.state) }
        item.activate(item.enabled)
        do {
            try await save(item, in: id)
            try app.change { state in
                guard let current = state.room(id),
                    current.routines.first(where: { $0.id == item.id }) == previous
                else {
                    throw BotError("This routine changed. Reopen it and try again.")
                }
                if item.enabled { try item.validateLocal(in: current, workspace: state) }
                state.edit(id) { chat in
                    if let index = chat.routines.firstIndex(where: { $0.id == item.id }) {
                        chat.routines[index] = item
                    } else {
                        chat.routines.append(item)
                    }
                    if let source, chat[draftFor: thread] == Draft(text: source) {
                        chat[draftFor: thread] = Draft()
                    }
                }
            }
            RoutineRefresh.schedule(app.state)
        } catch {
            cancel(item)
            if let current = app.room(id)?.routines.first(where: { $0.id == input.id }) {
                try? await save(current, in: id)
            }
            throw error
        }
    }
}

struct Routines: View {
    let id: UUID
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @State private var editing: Routine?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(app.room(id)?.routines ?? []) { item in
                    NavigationLink {
                        RoutineDetail(route: RoutineRoute(id: item.id, room: id), thread: thread)
                    } label: {
                        HStack(spacing: 12) {
                            Image(
                                systemName: item.enabled ? (item.isLocal ? "iphone" : "bell") : "pause.circle"
                            )
                            .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).font(.headline)
                                Text(summary(item)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("routine.item")
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            do {
                                try app.change { state in
                                    state.edit(id) { $0.routines.removeAll { $0.id == item.id } }
                                }
                                RoutineScheduler.cancel(item)
                                RoutineRefresh.schedule(app.state)
                            } catch { problem = error.localizedDescription }
                        }
                    }
                }
                Button {
                    editing = Routine(name: "", prompt: "")
                } label: {
                    Label("Add routine", systemImage: "plus")
                }.accessibilityIdentifier("routine.add")
            } footer: {
                Text(
                    "Choose a reminder or run a prompt on this iPhone. iOS decides when background refresh is available. Swipe a routine to delete it."
                )
            }
        }
        .navigationTitle("Routines")
        .sheet(item: $editing) { item in RoutineEditor(room: id, routine: item, thread: thread) }
        .problem($problem)
    }

    private func summary(_ item: Routine) -> String {
        item.summary + (item.enabled ? "" : " · Paused")
    }
}

struct RoutineEditor: View {
    let room: UUID
    @State var routine: Routine
    var source: String? = nil
    var thread: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(Workshop.self) private var app
    @State private var saving = false
    @State private var problem: String?
    @State private var zonePicker = false
    @State private var previous: Routine?
    @State private var initialized = false

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: routine.hour, minute: routine.minute, second: 0, of: .now)
                ?? Date()
        } set: { date in
            routine.hour = Calendar.current.component(.hour, from: date)
            routine.minute = Calendar.current.component(.minute, from: date)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Routine name", text: $routine.name).accessibilityIdentifier("routine.name")
                    TextField("What should this bot do?", text: $routine.prompt, axis: .vertical).lineLimit(
                        3...10
                    ).accessibilityIdentifier("routine.prompt")
                }
                Section {
                    Toggle("Active", isOn: $routine.enabled).accessibilityIdentifier("routine.active")
                    Picker(
                        "When due",
                        selection: Binding(get: { routine.isLocal }, set: { routine.runLocally = $0 })
                    ) {
                        Text("Remind me").tag(false)
                        Text("Run on iPhone").tag(true)
                    }.accessibilityIdentifier("routine.delivery")
                } footer: {
                    Text(
                        routine.isLocal
                            ? "Runs on this iPhone while Open Bot is open or when iOS allows background refresh and your data is unlocked. Timing isn’t guaranteed. Only the latest missed run catches up. Other bots, websites and iPhone apps stay out of scheduled runs."
                            : "Tap the notification to open this routine. Your draft stays in chat until you send it."
                    )
                }
                Section {
                    Picker("Repeat", selection: $routine.schedule) {
                        ForEach(Routine.RepeatRule.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                    }
                    if routine.schedule == .weekly {
                        Picker("Day", selection: $routine.weekday) {
                            ForEach(1...7, id: \.self) { day in
                                Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                            }
                        }
                    }
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    Button {
                        zonePicker = true
                    } label: {
                        LabeledContent("Time zone", value: routine.zoneLabel)
                    }
                    if let date = routine.next(after: Date()) {
                        LabeledContent(
                            "Next on this phone", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                Button("Add prompt to chat") {
                    app.editDraft(room, thread: thread) {
                        $0.text += ($0.text.isEmpty ? "" : "\n") + routine.prompt
                    }
                    dismiss()
                }
                .disabled(routine.prompt.trimmed.isEmpty)
            }
            .disabled(saving)
            .navigationTitle("Routine").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || routine.name.trimmed.isEmpty || routine.prompt.trimmed.isEmpty)
                }
            }
            .interactiveDismissDisabled(saving)
            .onAppear {
                guard !initialized else { return }
                initialized = true
                previous = app.room(room)?.routines.first { $0.id == routine.id }
                if previous == nil && routine.timeZoneID == nil {
                    routine.timeZoneID = app.state.region.timeZoneID
                }
            }
            .sheet(isPresented: $zonePicker) { RoutineZone(selection: $routine.timeZoneID) }
            .problem($problem)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await RoutineScheduler.commit(
                routine, in: room, app: app, previous: previous, source: source, thread: thread)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
