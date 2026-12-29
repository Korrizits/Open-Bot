import EventKit
import SwiftUI

struct AgendaPicker: View {
    let request: PhoneAgenda
    let attach: (String) throws -> Void
    let receipt: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var store = EKEventStore()
    @State private var items: [AgendaItem] = []
    @State private var selected: Set<String> = []
    @State private var range: AgendaRange
    @State private var date: Date
    @State private var search: String
    @State private var completed = false
    @State private var pending: AgendaItem?
    @State private var removal: AgendaItem?
    @State private var editing: SystemEvent?
    @State private var reminder: ReminderRoute?
    @State private var problem: String?
    @State private var unavailable: String?
    @State private var loading = false
    @State private var version = 0

    private struct Refresh: Equatable {
        let date: Date
        let range: AgendaRange
        let completed: Bool
        let version: Int
    }

    init(_ request: PhoneAgenda, attach: @escaping (String) throws -> Void, receipt: @escaping (String) -> Void)
    {
        self.request = request
        self.attach = attach
        self.receipt = receipt
        let span = try? request.range.span(around: Date())
        _date = State(
            initialValue: request.range == .tomorrow || request.range == .nextWeek
                ? (span?.start ?? Date()) : Date())
        _range = State(
            initialValue: request.range == .tomorrow ? .day : request.range == .nextWeek ? .week : request.range
        )
        _search = State(initialValue: request.search)
    }

    private var visible: [AgendaItem] {
        items.filter {
            search.trimmed.isEmpty || $0.title.localizedStandardContains(search.trimmed)
                || $0.calendar.localizedStandardContains(search.trimmed)
        }
    }

    private var chosen: [AgendaItem] { items.filter { selected.contains($0.id) } }
    private var source: PhoneAgenda.Source { request.source }
    private var state: Refresh { Refresh(date: date, range: range, completed: completed, version: version) }

    var body: some View {
        NavigationStack {
            List {
                filters
                if loading {
                    HStack {
                        ProgressView()
                        Text("Reading \(source.rawValue)…").foregroundStyle(.secondary)
                    }
                } else if let unavailable {
                    Section {
                        Text(unavailable)
                        Button("Try again") { version += 1 }
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                } else {
                    Section {
                        if visible.isEmpty {
                            Text(
                                search.trimmed.isEmpty
                                    ? "No items in this view." : "Nothing matches your search."
                            )
                            .foregroundStyle(.secondary)
                        }
                        ForEach(visible) { item in row(item) }
                    } header: {
                        HStack {
                            Text("\(visible.count) shown")
                            Spacer()
                            Button(selected.isEmpty ? "Select shown" : "Deselect all") {
                                selected = selected.isEmpty ? Set(visible.map(\.id)) : []
                            }.disabled(visible.isEmpty && selected.isEmpty)
                        }
                    } footer: {
                        Text(
                            "Only selected titles and times go into your draft. Repeating items, shared meetings and read-only calendars can be viewed here but can’t be changed by Open Bot."
                        )
                    }
                }
            }
            .navigationTitle(source.rawValue).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Title or list")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("New", systemImage: "plus") {
                        if source == .calendar {
                            editing = SystemEvent(start: date)
                        } else {
                            reminder = ReminderRoute()
                        }
                    }.accessibilityIdentifier("agenda.new")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !chosen.isEmpty {
                    Button {
                        do {
                            let content = try SelectedDetails.adding(chosen.map(\.line), to: source.rawValue)
                            try attach(content)
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    } label: {
                        Text("Add \(chosen.count) to draft").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .padding().background(.bar).accessibilityIdentifier("agenda.add")
                }
            }
            .task(id: state) { await load() }
            .sheet(item: $editing, onDismiss: { version += 1 }) { event in
                EventEditor(store: store, selection: event, receipt: receipt)
            }
            .sheet(item: $reminder, onDismiss: { version += 1 }) { route in
                ReminderEditor(route: route, receipt: receipt)
            }
            .alert("Delete from \(source.rawValue)?", isPresented: .hasValue($removal), presenting: removal) {
                item in
                Button("Delete", role: .destructive) { mutate(item, deleting: true) }
                Button("Keep", role: .cancel) {}
            } message: { item in
                Text(
                    item.title + "\n" + item.calendar + " · " + item.display
                        + "\nThis also affects the synced list.")
            }
            .alert("Update reminder?", isPresented: .hasValue($pending), presenting: pending) { item in
                Button(item.completed ? "Mark incomplete" : "Mark complete") { mutate(item, deleting: false) }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(item.title + "\n" + item.calendar)
            }
            .problem($problem)
        }
    }

    @ViewBuilder private var filters: some View {
        Section {
            if source == .calendar {
                Picker("Period", selection: $range) {
                    ForEach([AgendaRange.day, .week, .month], id: \.self) { value in
                        Text(value.rawValue).tag(value)
                    }
                }.pickerStyle(.segmented)
                HStack {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Button("Today") { date = Date() }.buttonStyle(.borderless)
                }
            } else {
                Toggle("Include completed", isOn: $completed)
            }
        } footer: {
            Text(request.instruction)
        }
    }

    private func row(_ item: AgendaItem) -> some View {
        HStack(spacing: 12) {
            Button {
                if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(
                            selected.contains(item.id) ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).font(.body.weight(.medium)).strikethrough(item.completed)
                        Text(item.display).font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: item.calendar).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle()).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityValue(selected.contains(item.id) ? "Selected" : "Not selected")
            .accessibilityIdentifier("agenda.item")
            if item.editable {
                Menu {
                    if source == .reminders {
                        Button(
                            item.completed ? "Mark incomplete" : "Mark complete",
                            systemImage: "checkmark.circle"
                        ) {
                            pending = item
                        }
                    }
                    Button("Edit", systemImage: "pencil") { edit(item) }
                    Button("Delete", systemImage: "trash", role: .destructive) { removal = item }
                } label: {
                    Label("Options for \(item.title)", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly).font(.title3).frame(width: 36, height: 44)
                }.buttonStyle(.borderless).accessibilityIdentifier("agenda.more")
            }
        }
    }

    private func edit(_ item: AgendaItem) {
        if source == .calendar {
            do { editing = SystemEvent(existing: try AgendaStore.calendarEvent(item, in: store)) } catch {
                problem = error.localizedDescription
                version += 1
            }
        } else {
            reminder = ReminderRoute(item: item)
        }
    }

    private func mutate(_ item: AgendaItem, deleting: Bool) {
        do {
            if deleting {
                try AgendaStore.remove(item, from: source, in: store)
                receipt(source == .calendar ? "Deleted the calendar event." : "Deleted the reminder.")
            } else {
                try AgendaStore.toggle(item, in: store)
                receipt(item.completed ? "Reopened the reminder." : "Marked the reminder complete.")
            }
        } catch { problem = error.localizedDescription }
        version += 1
    }

    private func load() async {
        loading = true
        unavailable = nil
        selected = []
        do {
            let results = try await AgendaStore.load(
                source, store: store, range: range, date: date, completed: completed)
            try Task.checkCancellation()
            items = results
        } catch {
            if Task.isCancelled { return }
            items = []
            unavailable = error.localizedDescription
        }
        loading = false
    }
}
