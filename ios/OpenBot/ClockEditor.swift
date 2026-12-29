import AlarmKit
import SwiftUI

private struct ClockReview: Identifiable {
    let id = UUID()
    let choice: ClockRequest
    let label: String
    let date: Date

    var description: String {
        switch choice {
        case .timer(let seconds): "Start a timer for " + ClockRequest.interval(seconds)
        case .alarm: "Set an alarm for " + date.formatted(date: .abbreviated, time: .shortened)
        }
    }

    @MainActor func schedule() async throws {
        let manager = AlarmManager.shared
        guard try await manager.requestAuthorization() == .authorized else {
            throw BotError("Allow Alarms in iPhone Settings to use timers and alarms.")
        }
        try Task.checkCancellation()
        let title = LocalizedStringResource("\(label)")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title)
        } else {
            alert = AlarmPresentation.Alert(
                title: title,
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
        }
        let metadata = TimerMetadata(title: label)
        let configuration: AlarmManager.AlarmConfiguration<TimerMetadata>
        switch choice {
        case .alarm:
            guard date.timeIntervalSinceNow > 1 else {
                throw BotError("That time passed while you reviewed the alarm. Choose a new time.")
            }
            let attributes = AlarmAttributes(
                presentation: AlarmPresentation(alert: alert), metadata: metadata,
                tintColor: .orange)
            configuration = .alarm(schedule: .fixed(date), attributes: attributes)
        case .timer(let seconds):
            let running = AlarmPresentation.Countdown(
                title: title,
                pauseButton:
                    AlarmButton(text: "Pause", textColor: .white, systemImageName: "pause.fill"))
            let paused = AlarmPresentation.Paused(
                title: title,
                resumeButton:
                    AlarmButton(text: "Resume", textColor: .white, systemImageName: "play.fill"))
            let attributes = AlarmAttributes(
                presentation: AlarmPresentation(alert: alert, countdown: running, paused: paused),
                metadata: metadata, tintColor: .orange)
            configuration = .timer(duration: TimeInterval(seconds), attributes: attributes)
        }
        do {
            _ = try await manager.schedule(id: id, configuration: configuration)
        } catch AlarmManager.AlarmError.maximumLimitReached {
            throw BotError("Your phone has reached its alarm limit. Remove a timer or alarm and try again.")
        } catch {
            throw BotError(
                "This iPhone couldn’t schedule the alert. Check Alarms and Live Activities in Settings.")
        }
    }
}

struct ClockEditor: View {
    let chat: UUID
    let original: Draft?
    let thread: UUID?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open
    @State private var timer: Bool
    @State private var hours = 0
    @State private var minutes = 5
    @State private var seconds = 0
    @State private var time = Date()
    @State private var name = ""
    @State private var active: [Alarm] = []
    @State private var review: ClockReview?
    @State private var cancelling: Alarm?
    @State private var working = false
    @State private var confirmation: String?
    @State private var problem: String?
    @State private var denied = false
    private let manager = AlarmManager.shared

    init(chat: UUID, initial: ClockRequest, original: Draft?, thread: UUID? = nil) {
        self.chat = chat
        self.thread = thread
        self.original = original
        switch initial {
        case .timer(let count):
            _timer = State(initialValue: true)
            _hours = State(initialValue: count / 3600)
            _minutes = State(initialValue: count / 60 % 60)
            _seconds = State(initialValue: count % 60)
            _time = State(initialValue: (try? ClockRequest.defaultAlarm.next(after: Date())) ?? Date())
        case .alarm(let hour, let minute):
            _timer = State(initialValue: false)
            _time = State(
                initialValue: Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())
                    ?? Date())
        }
    }

    private var duration: Int { hours * 3600 + minutes * 60 + seconds }
    private var request: ClockRequest {
        if timer { return .timer(duration) }
        return .alarm(
            hour: Calendar.current.component(.hour, from: time),
            minute: Calendar.current.component(.minute, from: time))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Alert type", selection: $timer) {
                        Text("Timer").tag(true)
                        Text("Alarm").tag(false)
                    }.pickerStyle(.segmented)
                    if timer {
                        HStack(spacing: 0) {
                            picker("hr", value: $hours, until: 25)
                            picker("min", value: $minutes, until: 60)
                            picker("sec", value: $seconds, until: 60)
                        }
                        .frame(height: 155)
                        .onChange(of: hours) { _, value in
                            if value == 24 {
                                minutes = 0
                                seconds = 0
                            }
                        }
                    } else {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                    }
                    TextField(timer ? "Timer name" : "Alarm name", text: $name)
                    Button {
                        prepare()
                    } label: {
                        Label(timer ? "Review timer" : "Review alarm", systemImage: timer ? "timer" : "alarm")
                    }
                    .disabled((timer && !(1...86400).contains(duration)) || denied)
                    .accessibilityIdentifier("clock.review")
                } footer: {
                    Text(
                        timer
                            ? "Set a timer up to 24 hours. Your iPhone keeps counting when you leave the chat."
                            : "Rings once at the next occurrence of this local time, within 24 hours.")
                }
                if denied {
                    Button("Open Settings") { open(URL(string: UIApplication.openSettingsURLString)!) }
                }
                if let confirmation {
                    Label(confirmation, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityIdentifier("clock.saved")
                }
                if !active.isEmpty {
                    Section("Open Bot alarms and timers") {
                        ForEach(active) { alarm in row(alarm) }
                    }
                }
            }
            .disabled(working)
            .navigationTitle("Timers & alarms").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(working)
                }
            }
            .interactiveDismissDisabled(working)
            .task {
                refresh()
                for await alarms in manager.alarmUpdates {
                    if Task.isCancelled { return }
                    active = alarms
                }
            }
            .alert(
                "Schedule on this iPhone?", isPresented: .hasValue($review),
                presenting: review
            ) { item in
                Button(item.description) { schedule(item) }.accessibilityIdentifier("clock.start")
                Button("Keep editing", role: .cancel) {}
            } message: { item in
                Text("\(item.label)\nThe alert can sound in Silent mode and show its label on the Lock Screen.")
            }
            .confirmationDialog(
                "Cancel this alert?", isPresented: .hasValue($cancelling),
                titleVisibility: .visible, presenting: cancelling
            ) { alarm in
                Button("Cancel alert", role: .destructive) { modify { try manager.cancel(id: alarm.id) } }
                    .accessibilityIdentifier("clock.confirmCancel")
            } message: { item in
                Text(describe(item))
            }
            .problem($problem)
        }
    }

    private func picker(_ unit: String, value: Binding<Int>, until count: Int) -> some View {
        Picker(unit, selection: value) {
            ForEach(0..<count, id: \.self) { Text("\($0) \(unit)").tag($0) }
        }
        .pickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity).clipped()
        .disabled(hours == 24 && unit != "hr")
    }

    private func describe(_ item: Alarm) -> String {
        if case .fixed(let date) = item.schedule {
            return "Alarm · " + date.formatted(date: .abbreviated, time: .shortened)
        }
        let seconds = Int(item.countdownDuration?.preAlert ?? 0)
        return "Timer · " + ClockRequest.interval(seconds)
    }

    private func row(_ alarm: Alarm) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: app.state.alertLabels?[alarm.id.uuidString] ?? "Open Bot").font(.headline)
                Text(describe(alarm)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if alarm.state == .countdown {
                Button("Pause") { modify { try manager.pause(id: alarm.id) } }.buttonStyle(.borderless)
            } else if alarm.state == .paused {
                Button("Resume") { modify { try manager.resume(id: alarm.id) } }.buttonStyle(.borderless)
            }
            if alarm.state == .alerting {
                Button("Stop") { modify { try manager.stop(id: alarm.id) } }.buttonStyle(.borderless)
            } else {
                Button(role: .destructive) {
                    cancelling = alarm
                } label: {
                    Label("Cancel alert", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                }.buttonStyle(.borderless).accessibilityIdentifier("clock.cancel")
            }
        }
    }

    private func prepare() {
        do {
            guard app.conversation(chat, at: thread)?.isGroup == false else {
                throw BotError("Return to a private chat.")
            }
            let title =
                name.trimmed.isEmpty
                ? (timer ? "Open Bot timer" : "Open Bot alarm")
                : try name.checked("a label", limit: 72)
            review = ClockReview(choice: request, label: title, date: try request.next(after: Date()))
        } catch { problem = error.localizedDescription }
    }

    private func schedule(_ item: ClockReview) {
        guard !working, app.conversation(chat, at: thread)?.isGroup == false else { return }
        working = true
        confirmation = nil
        Task {
            defer {
                refresh()
                working = false
            }
            do {
                try await item.schedule()
                confirmation = timer ? "Timer started" : "Alarm set"
                do {
                    let label = item.label
                    let receipt =
                        timer
                        ? "Timer started for \(ClockRequest.interval(duration))."
                        : "Alarm set for \(item.date.formatted(date: .abbreviated, time: .shortened))."
                    try app.change { state in
                        var labels = state.alertLabels ?? [:]
                        labels[item.id.uuidString] = label
                        state.alertLabels = labels
                        state.edit(chat) { room in
                            guard room.conversation(at: thread) != nil else { return }
                            if let original, original == room[draftFor: thread] {
                                room[draftFor: thread] = Draft()
                            }
                            room.posts.append(
                                Post(role: .local, text: receipt, privateCommand: true, threadID: thread))
                            room.updated = Date()
                        }
                    }
                } catch {
                    problem = "The alert is scheduled. Its chat receipt couldn’t be saved."
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func modify(_ update: () throws -> Void) {
        do {
            try update()
            confirmation = nil
        } catch { problem = "This alert changed. Check the current list." }
        refresh()
    }

    private func refresh() {
        denied = manager.authorizationState == .denied
        guard manager.authorizationState == .authorized, let latest = try? manager.alarms else { return }
        active = latest
        let remaining = Set(latest.map { $0.id.uuidString })
        if let labels = app.state.alertLabels, !Set(labels.keys).isSubset(of: remaining) {
            do {
                try app.change { state in
                    state.alertLabels = labels.filter { remaining.contains($0.key) }
                }
            } catch { problem = "Couldn’t update saved alert labels." }
        }
    }
}
