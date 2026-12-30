import SwiftUI

struct ChatRoute: Hashable {
    var id: UUID
    var message: UUID?
    var thread: UUID?
}

private struct Editor: Identifiable {
    var room: Room
    var creating: Bool
    var id: UUID { room.id }
}

struct WorkspaceHome: View {
    @Environment(Workshop.self) private var app
    @State private var path: [ChatRoute] = []
    @State private var query = ""
    @State private var editor: Editor?
    @State private var adding = false
    @State private var shares = SharedItems()
    @Environment(\.scenePhase) private var phase
    @State private var settings = false
    @State private var updates = PhoneUpdates()
    @AppStorage(PhoneUpdates.enabledKey) private var automaticUpdates = false
    @State private var models = false
    @FocusState private var search: Bool
    @State private var problem: String?
    @State private var voice: VoiceRequest?
    @State private var scheduled: RoutineRoute?
    @State private var launcher = LaunchCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dictation: Binding<VoiceRequest?> {
        Binding(
            get: { voice?.conversation == false ? voice : nil },
            set: { value in if voice?.conversation == false { voice = value } })
    }

    var body: some View {
        // Keep one stack mounted before and after onboarding. A chat
        // opened on the first tap needs a real root to pop back to.
        NavigationStack(path: $path) {
            Group {
                if app.state.welcomed {
                    conversations
                } else {
                    WelcomeView {
                        begin(models: false)
                    } connect: {
                        begin(models: true)
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
            .navigationDestination(for: ChatRoute.self) { route in
                ChatScreen(route: route, voice: $voice, navigate: open) { root in
                    path.append(ChatRoute(id: route.id, thread: root))
                }
            }
        }
        .sheet(item: $launcher.incoming) { document in
            IncomingDocumentView(document: document) { id in
                launcher.incoming = nil
                open(id)
            }
        }
        .sheet(isPresented: $shares.showing) {
            SharedItemsView(shares: shares) { id in open(id) }
        }
        .sheet(item: $editor) { item in
            Profile(item.room, creating: item.creating) { id in
                if let id { path = [ChatRoute(id: id)] } else { path = [] }
            }
        }
        .sheet(isPresented: $settings) { Preferences(open: open, updates: updates) }
        .task(id: phase == .active && automaticUpdates) {
            if phase == .active && automaticUpdates { await updates.check() }
        }
        .sheet(isPresented: $models) {
            NavigationStack {
                ModelList().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { models = false } }
                }
            }
        }
        .sheet(item: dictation) { request in
            VoiceControls(request: request) {
                if voice?.session == request.session { voice = nil }
            }.interactiveDismissDisabled()
        }
        .sheet(item: $scheduled) { RoutineSheet(route: $0) }
        .onChange(of: app.state.shareRecipients, initial: true) { _, recipients in
            shares.publish(recipients)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await shares.receive(in: app) { id in open(id) }
        }
        .onChange(of: path.last?.id, initial: true) { _, id in app.focus(id) }
        .onChange(of: launcher.request, initial: true) { _, request in
            guard let request else { return }
            handle(request)
            launcher.request = nil
        }
        .onChange(of: app.error) { _, message in
            if let message {
                problem = message
                app.error = nil
            }
        }
        .problem($problem)
        #if DEBUG && targetEnvironment(simulator)
            .task { await SimulatorChecks.launch(app) }
        #endif
    }

    private var conversations: some View {
        VStack(spacing: 0) {
            List {
                if automaticUpdates, query.trimmed.isEmpty, let release = updates.available {
                    PhoneUpdateBanner(release: release)
                }
                if !shares.pending.isEmpty {
                    Button {
                        shares.showing = true
                    } label: {
                        Label("Shared items (\(shares.pending.count))", systemImage: "tray")
                    }.accessibilityIdentifier("home.shares")
                }
                if query.trimmed.isEmpty {
                    let rooms = app.state.visible
                    let pinned = rooms.filter(\.pinned)
                    if !pinned.isEmpty { pins(pinned) }
                    ForEach(rooms.filter { !$0.pinned }) { room in row(room) }
                } else {
                    SearchResults(query: query.trimmed, open: open)
                }
            }
            .overlay {
                if app.state.visible.isEmpty && query.trimmed.isEmpty {
                    ContentUnavailableView {
                        Label("No visible chats", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Create a bot or find a hidden conversation in Settings.")
                    } actions: {
                        Button("New Bot") { newRoom(false) }.buttonStyle(.bordered)
                    }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            queryField
        }
        .navigationTitle("Bots")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    settings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings").accessibilityIdentifier("home.settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New chat").accessibilityIdentifier("home.add")
                .confirmationDialog("New chat", isPresented: $adding) {
                    Button("New Bot") { newRoom(false) }
                    Button("New group chat") { newRoom(true) }
                    Button("Shared items") { shares.showing = true }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    // Keep search in a stable bottom row. A collapsing system search bar can
    // repeatedly invalidate the list's offsets while popping back from a chat.
    private var queryField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search bots, messages, and files", text: $query)
                    .focused($search).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onSubmit { search = false }
                    .accessibilityIdentifier("home.search")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 46)
            .glassEffect(.regular, in: .capsule)
            if search {
                Button("Cancel") {
                    query = ""
                    search = false
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
    }

    private func begin(models: Bool) {
        do {
            try app.change { $0.welcomed = true }
            if models {
                self.models = true
            } else if let id = app.state.primaryID {
                path = [ChatRoute(id: id)]
            }
        } catch { problem = error.localizedDescription }
    }

    private func open(_ id: UUID?, _ message: UUID? = nil) {
        search = false
        query = ""
        guard let id else {
            path = []
            return
        }
        if let root = app.room(id)?.post(message)?.threadID {
            path = [ChatRoute(id: id, message: root), ChatRoute(id: id, message: message, thread: root)]
        } else {
            path = [ChatRoute(id: id, message: message)]
        }
    }

    private func newRoom(_ group: Bool) {
        if group && app.state.bots.count < 2 {
            problem = "Add a second bot before creating a group."
            return
        }
        let count = app.state.rooms.count
        let avatar = Avatar(
            tone: Tone.allCases[(count + 2) % Tone.allCases.count],
            shape: AvatarShape.allCases[count % AvatarShape.allCases.count])
        editor = Editor(room: Room(name: "", avatar: avatar, isGroup: group), creating: true)
    }

    private func handle(_ request: Launch) {
        // Pressing the Action Button again hangs up without navigating out
        // of a thread or touching an unrelated bot's unsent draft.
        if let voice, request.action == .talk || request.action == .dictate {
            ActivityHub.shared.cancelCurrentVoice()
            if self.voice?.session == voice.session { self.voice = nil }
            return
        }
        if request.action == .open, let voice, request.room == voice.id { return }
        guard let room = app.room(request.room ?? app.state.primaryID) else {
            problem = "Choose an available primary bot first."
            return
        }
        do {
            if !app.state.welcomed { try app.change { $0.welcomed = true } }
            open(room.id)
            switch request.action {
            case .open: break
            case .send(let message):
                let canSend =
                    !room.draft.ready && room.draft.quote == nil && !app.running(room.id) && room.modelID == nil
                app.editDraft(room.id) { $0.text += ($0.text.isEmpty ? "" : "\n") + message }
                if canSend {
                    try app.send(app.prepare(room.id))
                    ActivityHub.shared.followReply(app, room: room.id)
                } else {
                    problem = "Review the message in this draft before sending."
                }
            case .routine(let id):
                guard let item = room.routines.first(where: { $0.id == id }), item.enabled else { return }
                scheduled = RoutineRoute(id: item.id, room: room.id)
            case .dictate, .talk:
                voice = VoiceRequest(id: room.id, conversation: request.action == .talk)
            }
        } catch { problem = error.localizedDescription }
    }

    private func pins(_ items: [Room]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(items) { room in
                    Button {
                        open(room.id)
                    } label: {
                        VStack(spacing: 7) {
                            Portrait(room: room, size: 62)
                                .overlay(alignment: .topTrailing) {
                                    if room.unread { Circle().fill(.blue).frame(width: 10, height: 10) }
                                }
                            Text(room.name).font(.caption).lineLimit(1)
                        }
                        .frame(width: 78)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { actions(room) }
                }
            }
        }
        .scrollIndicators(.hidden).listRowSeparator(.hidden)
    }

    private func row(_ room: Room) -> some View {
        Button {
            open(room.id)
        } label: {
            HStack(spacing: 13) {
                Portrait(room: room, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(room.name).font(.body.weight(.semibold)).lineLimit(1)
                        Spacer()
                        if room.unread {
                            Circle().fill(.blue).frame(width: 9, height: 9).accessibilityLabel("Unread")
                        }
                        Text(
                            room.updated,
                            format: Calendar.current.isDateInToday(room.updated)
                                ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day()
                        )
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                    if app.running(room.id) {
                        Text("Working…").foregroundStyle(.secondary).font(.subheadline)
                    } else {
                        Text(room.lastPreview).font(.subheadline).foregroundStyle(.secondary).lineLimit(
                            2, reservesSpace: true
                        )
                        .multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { actions(room) }
        .swipeActions(edge: .leading) {
            Button {
                toggle(room, \.unread)
            } label: {
                Label(
                    room.unread ? "Read" : "Unread",
                    systemImage: room.unread ? "envelope.open" : "envelope.badge")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing) {
            Button {
                toggle(room, \.pinned)
            } label: {
                Label("Pin", systemImage: "pin")
            }.tint(.orange)
            Button {
                toggle(room, \.hidden)
            } label: {
                Label("Hide", systemImage: "eye.slash")
            }
        }
    }

    @ViewBuilder private func actions(_ room: Room) -> some View {
        Button {
            editor = Editor(room: room, creating: false)
        } label: {
            Label(room.isGroup ? "Edit group" : "Edit bot", systemImage: "pencil")
        }
        Button {
            toggle(room, \.pinned)
        } label: {
            Label(room.pinned ? "Unpin" : "Pin", systemImage: room.pinned ? "pin.slash" : "pin")
        }
        Button {
            toggle(room, \.unread)
        } label: {
            Label(room.unread ? "Mark as read" : "Mark as unread", systemImage: "envelope")
        }
        Button {
            toggle(room, \.hidden)
        } label: {
            Label("Hide", systemImage: "eye.slash")
        }
        if !room.isGroup {
            Button {
                do { editor = Editor(room: try app.state.duplicate(room.id), creating: true) } catch {
                    problem = error.localizedDescription
                }
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
        }
    }

    private func toggle(_ room: Room, _ key: WritableKeyPath<Room, Bool>) {
        do {
            try withAnimation(reduceMotion ? nil : .snappy) {
                try app.change { state in state.edit(room.id) { $0[keyPath: key].toggle() } }
            }
        } catch { problem = error.localizedDescription }
    }
}

private struct SearchResults: View {
    let query: String
    let open: (UUID?, UUID?) -> Void
    @Environment(Workshop.self) private var app
    @State private var selected: Scope = .all
    @State private var libraryPage: Result?
    enum Scope: String, CaseIterable { case all, bots, groups, messages, files, pages, routines }
    struct Result: Identifiable {
        let scope: Scope
        let room: Room
        let detail: String
        var message: UUID?
        var page: BotPage?
        var id = UUID()
    }

    private var matches: [Result] {
        var results: [Result] = []
        for room in app.state.rooms.sorted(by: { $0.updated > $1.updated }) {
            let scope: Scope = room.isGroup ? .groups : .bots
            if (selected == .all || selected == scope) && room.name.localizedStandardContains(query) {
                results.append(Result(scope: scope, room: room, detail: room.lastPreview))
            }
            if selected == .files || selected == .all {
                for file in room.documents where file.name.localizedStandardContains(query) {
                    let message = room.posts.last(where: { $0.attachments.contains(file.id) })
                    results.append(Result(scope: .files, room: room, detail: file.name, message: message?.id))
                }
            }
            if selected == .pages || selected == .all {
                for page in room.savedPages
                where page.current.title.localizedStandardContains(query)
                    || page.current.text.localizedStandardContains(query)
                {
                    results.append(Result(scope: .pages, room: room, detail: page.current.title, page: page))
                }
            }
            if selected == .routines || selected == .all {
                for item in room.routines
                where item.name.localizedStandardContains(query) || item.prompt.localizedStandardContains(query)
                {
                    results.append(Result(scope: .routines, room: room, detail: item.name))
                }
            }
            if selected == .messages || selected == .all {
                for item in room.posts.reversed() where item.text.localizedStandardContains(query) {
                    results.append(Result(scope: .messages, room: room, detail: item.text, message: item.id))
                    if results.count >= 150 { break }
                }
            }
            if results.count >= 150 { break }
        }
        return results
    }

    var body: some View {
        let hits = matches
        Picker("Search in", selection: $selected) {
            ForEach(Scope.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }
        .sheet(item: $libraryPage) { result in
            PageViewer(chat: result.room.id, route: PageRoute(page: result.page))
        }
        if hits.isEmpty { ContentUnavailableView.search(text: query) }
        ForEach(Scope.allCases.dropFirst(), id: \.self) { scope in
            let rows = hits.filter { $0.scope == scope }
            if !rows.isEmpty {
                Section(scope.rawValue.capitalized) {
                    ForEach(rows) { item in
                        Button {
                            if item.page != nil { libraryPage = item } else { open(item.room.id, item.message) }
                        } label: {
                            HStack {
                                Portrait(room: item.room, size: 34)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.room.name).font(.headline)
                                    Text(item.detail).foregroundStyle(.secondary).font(.subheadline).lineLimit(
                                        2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
