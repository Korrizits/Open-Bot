import SwiftUI

extension Routine {
    var zoneLabel: String { timeZoneID?.replacingOccurrences(of: "_", with: " ") ?? "Automatic" }

    var summary: String {
        guard let date = next(after: Date()) else { return "Choose a time" }
        let day =
            schedule == .weekly ? Calendar.current.weekdaySymbols[weekday - 1] : schedule.rawValue.capitalized
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if let zone = timeZoneID.flatMap(TimeZone.init(identifier:)) { style.timeZone = zone }
        return day + " · " + date.formatted(style)
    }
}

struct RoutineRoute: Identifiable {
    let id: UUID
    let room: UUID
}

struct RoutineSheet: View {
    let route: RoutineRoute
    var thread: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RoutineDetail(route: route, thread: thread)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

struct RoutineDetail: View {
    let route: RoutineRoute
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @State private var editing: Routine?
    @State private var pending: RoutineTurn?
    @State private var changing = false
    @State private var problem: String?

    var body: some View {
        let room = app.room(route.room)
        let item = room?.routines.first { $0.id == route.id }
        let runs = room?.runs(of: route.id, active: app.running(route.room)) ?? []
        List {
            if let item {
                controls(item)
            } else {
                Text("This routine was deleted. Its previous runs are still in the conversation.")
                    .foregroundStyle(.secondary)
            }
            Section("Run history") {
                if runs.isEmpty {
                    Text("No runs yet").foregroundStyle(.secondary)
                }
                ForEach(runs) { run in
                    NavigationLink {
                        RoutineResult(route: route, runID: run.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                status(run.status).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(run.receipt.scheduled == nil ? "Manual" : "Scheduled")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(run.request.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            if let result = run.replies.last, !result.text.isEmpty {
                                Text(verbatim: result.text).lineLimit(2).font(.subheadline)
                            }
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("routine.history")
                }
            }
        }
        .navigationTitle(item?.name ?? runs.first?.receipt.name ?? "Routine")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { RoutineEditor(room: route.room, routine: $0, thread: thread) }
        .confirmationDialog(
            "Run with online models?", isPresented: .hasValue($pending),
            titleVisibility: .visible, presenting: pending
        ) { plan in
            Button("Run once") { run(plan, approved: true) }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            let providers = plan.turn.remote.map { "\($0.name) · \($0.base)" }.joined(separator: "\n")
            Text(
                providers
                    + "\n\nThese connections may receive the prompt, conversation, file excerpts, memories, instructions and bot exchanges. Model providers may charge for replies."
            )
        }
        .problem($problem)
    }

    @ViewBuilder private func controls(_ item: Routine) -> some View {
        Section {
            Toggle(
                "Active",
                isOn: Binding(
                    get: { item.enabled },
                    set: { desired in
                        guard !changing, desired != item.enabled else { return }
                        changing = true
                        var updated = item
                        updated.enabled = desired
                        Task {
                            defer { changing = false }
                            do {
                                try await RoutineScheduler.commit(
                                    updated, in: route.room, app: app, previous: item)
                            } catch { problem = error.localizedDescription }
                        }
                    })
            ).disabled(changing).accessibilityIdentifier("routine.active")
            LabeledContent("Schedule", value: item.summary)
            LabeledContent("Time zone", value: item.zoneLabel)
            LabeledContent("When due", value: item.isLocal ? "Run on iPhone" : "Remind me")
            TimelineView(.periodic(from: .now, by: 30)) { update in
                let next = item.next(after: update.date)
                let due = item.due(at: update.date)
                LabeledContent(
                    "Next run",
                    value: !item.enabled
                        ? "Paused"
                        : due != nil
                            ? "Due now"
                            : next?.formatted(date: .abbreviated, time: .shortened) ?? "Unavailable"
                )
                .accessibilityIdentifier("routine.next")
            }
        } footer: {
            if item.enabled && item.isLocal, let room = app.room(route.room) {
                if let issue = reason(item, in: room) {
                    Text(issue).foregroundStyle(.orange)
                } else {
                    Text(
                        "Runs when Open Bot is open. Times for the next run are shown in your phone’s time zone."
                    )
                }
            }
        }
        Section("Instruction") {
            Text(verbatim: item.prompt).textSelection(.enabled)
            Button {
                do {
                    let plan = try app.prepareRoutine(item, in: route.room)
                    if plan.turn.remote.isEmpty { run(plan) } else { pending = plan }
                } catch { problem = error.localizedDescription }
            } label: {
                Label(app.running(route.room) ? "Bot is working" : "Run now", systemImage: "play.fill")
            }.disabled(changing || app.running(route.room)).accessibilityIdentifier("routine.run")
            Button("Edit routine", systemImage: "pencil") { editing = item }
                .disabled(changing).accessibilityIdentifier("routine.edit")
        }
    }

    private func reason(_ item: Routine, in room: Room) -> String? {
        do {
            try item.validateLocal(in: room, workspace: app.state)
            return nil
        } catch { return error.localizedDescription }
    }

    private func run(_ plan: RoutineTurn, approved: Bool = false) {
        do {
            try app.runRoutine(plan, approved: approved)
            ActivityHub.shared.followReply(app, room: route.room)
        } catch { problem = error.localizedDescription }
    }

    @ViewBuilder private func status(_ state: Post.Status) -> some View {
        switch state {
        case .done: Label("Completed", systemImage: "checkmark.circle")
        case .streaming: Label("Running", systemImage: "ellipsis.circle")
        case .interrupted: Label("Stopped", systemImage: "stop.circle")
        case .failed: Label("Failed", systemImage: "exclamationmark.circle")
        }
    }
}

private struct RoutineResult: View {
    let route: RoutineRoute
    let runID: UUID
    @Environment(Workshop.self) private var app

    var body: some View {
        List {
            if let result = app.room(route.room)?.runs(of: route.id, active: app.running(route.room))
                .first(where: { $0.id == runID })
            {
                Section("Instruction") {
                    Text(verbatim: result.request.text).textSelection(.enabled)
                    LabeledContent("Started", value: result.request.date.formatted())
                    if let target = result.receipt.scheduled {
                        LabeledContent("Scheduled", value: target.formatted())
                    }
                }
                ForEach(result.replies) { message in
                    Section(message.authorName ?? "Result") {
                        if message.status == .streaming && message.text.isEmpty {
                            ProgressView("Working…")
                        } else {
                            Text(verbatim: message.text).textSelection(.enabled)
                        }
                        if !message.text.isEmpty {
                            ShareLink(item: message.text)
                        }
                    }
                }
                if result.active && result.status == .streaming {
                    Button("Stop", role: .destructive) { app.stop(route.room) }
                }
            } else {
                Text("This run is no longer available.")
            }
        }.navigationTitle("Run details").navigationBarTitleDisplayMode(.inline)
    }
}

struct RoutineZone: View {
    @Binding var selection: String?
    @State private var filter = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                row("Set automatically", id: nil)
                ForEach(
                    TimeZone.knownTimeZoneIdentifiers.filter {
                        filter.isEmpty
                            || $0.replacingOccurrences(of: "_", with: " ").localizedStandardContains(filter)
                    }, id: \.self
                ) { id in
                    row(id.replacingOccurrences(of: "_", with: " "), id: id)
                }
            }
            .navigationTitle("Time zone").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter, prompt: "City or region")
        }
    }

    private func row(_ name: String, id: String?) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selection == id { Image(systemName: "checkmark") }
            }.contentShape(.rect)
        }
    }
}
