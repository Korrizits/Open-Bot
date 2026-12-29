import SwiftUI
import UserNotifications

enum RoutineScheduler {
    static func cancel(_ item: Routine) {
        let ids = (0..<5).map { "\(item.id)-\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func save(_ item: Routine, in room: UUID) async throws {
        if !item.enabled {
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
}

struct Routines: View {
    let id: UUID
    @Environment(Workshop.self) private var app
    @State private var editing: Routine?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(app.room(id)?.routines ?? []) { item in
                    Button {
                        editing = item
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.enabled ? "bell" : "bell.slash")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).font(.headline)
                                Text(summary(item)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            do {
                                try app.change { state in
                                    state.edit(id) { $0.routines.removeAll { $0.id == item.id } }
                                }
                                RoutineScheduler.cancel(item)
                            } catch { problem = error.localizedDescription }
                        }
                    }
                }
                Button {
                    editing = Routine(name: "", prompt: "")
                } label: {
                    Label("New routine", systemImage: "plus")
                }
            } footer: {
                Text(
                    "Your iPhone can remind you when a prompt is ready. Tap the reminder to review and send it. Nothing runs on a background server."
                )
            }
        }
        .navigationTitle("Routines")
        .sheet(item: $editing) { item in RoutineEditor(room: id, routine: item) }
        .problem($problem)
    }

    private func summary(_ item: Routine) -> String {
        let time =
            Calendar.current.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: .now) ?? Date()
        let schedule =
            item.schedule == .weekly
            ? Calendar.current.weekdaySymbols[item.weekday - 1] : item.schedule.rawValue.capitalized
        return schedule + " · " + time.formatted(date: .omitted, time: .shortened)
            + (item.enabled ? "" : " · Off")
    }
}

struct RoutineEditor: View {
    let room: UUID
    @State var routine: Routine
    var source: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(Workshop.self) private var app
    @State private var saving = false
    @State private var problem: String?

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
                    TextField("Routine name", text: $routine.name)
                    TextField("What should this bot do?", text: $routine.prompt, axis: .vertical).lineLimit(
                        3...10)
                }
                Section {
                    Toggle("Remind me", isOn: $routine.enabled)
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
                }
                Button("Add prompt to chat") {
                    app.editDraft(room) { $0.text += ($0.text.isEmpty ? "" : "\n") + routine.prompt }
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
            .problem($problem)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let previous = app.room(room)?.routines.first { $0.id == routine.id }
        do {
            routine.name = try routine.name.checked("a name", limit: 80)
            routine.prompt = try routine.prompt.checked("a prompt", limit: 6000)
            try await RoutineScheduler.save(routine, in: room)
            guard app.room(room) != nil else {
                RoutineScheduler.cancel(routine)
                throw BotError("This conversation is gone.")
            }
            try app.change { state in
                state.edit(room) {
                    $0.routines.removeAll { $0.id == routine.id }
                    $0.routines.append(routine)
                    if $0.draft.text == source { $0.draft.text = "" }
                }
            }
            dismiss()
        } catch {
            RoutineScheduler.cancel(routine)
            if let previous, app.room(room) != nil { try? await RoutineScheduler.save(previous, in: room) }
            problem = error.localizedDescription
        }
    }
}
