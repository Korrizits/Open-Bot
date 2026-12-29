import PhotosUI
import SwiftUI

struct ChatScreen: View {
    let route: ChatRoute
    @Binding var voice: VoiceRequest?
    let navigate: (UUID?, UUID?) -> Void
    let openThread: (UUID) -> Void
    private var thread: UUID? { route.thread }
    private var conversation: Room? { app.conversation(id, at: thread) }
    @State private var showThreads = false
    @State private var selectedThread: UUID?
    @Environment(Workshop.self) private var app
    @State private var showProfile = false
    @State private var showModels = false
    @State private var showFiles = false
    @State private var showLibrary = false
    @State private var showTools = false
    @State private var suggestion: PhoneRequest?
    @State private var phoneAction: PhoneRequest?
    @State private var routineDraft: Routine?
    @State private var showRoutines = false
    @State private var reviewing: Turn?
    @State private var botRequest: DelegationDraft?
    @State private var web: WebIntent?
    @State private var browserSummary: BrowserSessionSummary?
    @State private var savedSource: WebSource?
    @State private var preview: Document?
    @State private var camera = false
    @State private var picker = false
    @State private var importFile = false
    @State private var loading = false
    @State private var image: PhotosPickerItem?
    @State private var problem: String?
    @FocusState private var keyboard: Bool

    private var id: UUID { route.id }
    private var draft: Binding<String> {
        Binding(
            get: { conversation?.draft.text ?? "" },
            set: { next in app.editDraft(id, thread: thread) { $0.text = next } })
    }

    var body: some View {
        if let room = conversation {
            transcript(room)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { header(room) }
                .sheet(
                    isPresented: $showThreads,
                    onDismiss: {
                        if let selectedThread {
                            self.selectedThread = nil
                            openThread(selectedThread)
                        }
                    }
                ) {
                    ThreadIndex(room: room) { selected in
                        selectedThread = selected
                        showThreads = false
                    }
                }
                .sheet(isPresented: $showProfile) {
                    Profile(room, thread: thread, navigate: { navigate($0, nil) })
                }
                .sheet(isPresented: $showModels) { closable($showModels) { ModelList() } }
                .sheet(isPresented: $showLibrary) {
                    closable($showLibrary) { BotLibrary(id: id, thread: thread) }
                }
                .sheet(isPresented: $showFiles) { closable($showFiles) { FileList(id: id, thread: thread) } }
                .sheet(isPresented: $showRoutines) {
                    closable($showRoutines) { Routines(id: id, thread: thread) }
                }
                .sheet(isPresented: $showTools, onDismiss: { phoneAction = nil }) {
                    PhoneTools(room: id, requested: phoneAction, thread: thread)
                }
                .sheet(item: $routineDraft) { item in
                    RoutineEditor(room: id, routine: item, source: room.draft.text, thread: thread)
                }
                .confirmationDialog(
                    "Use this iPhone?", isPresented: .hasValue($suggestion),
                    titleVisibility: .visible, presenting: suggestion
                ) { request in
                    Button(request.title) {
                        if case .routine(let item) = request {
                            routineDraft = item
                        } else {
                            phoneAction = request
                            showTools = true
                        }
                    }
                    Button("Ask the model") { submitMessage() }
                    Button("Cancel", role: .cancel) {}
                } message: { request in
                    Text(request.explanation)
                }
                .sheet(item: $preview) { FilePreview(room: id, file: $0, thread: thread) }
                .sheet(item: $web, onDismiss: { browserSummary = nil }) { intent in
                    WebResearchView(roomID: id, intent: intent, thread: thread) { summary in
                        if web?.id == intent.id { browserSummary = summary }
                    }
                }
                .sheet(item: $savedSource) { SavedSource(item: $0, roomID: id, thread: thread) }
                .sheet(item: $botRequest) { BotRequest($0, in: id) }
                .fileImporter(
                    isPresented: $importFile, allowedContentTypes: LocalFile.types,
                    allowsMultipleSelection: false
                ) { result in
                    do {
                        if let url = try result.get().first { collect { try await LocalFile.read(url) } }
                    } catch { problem = "Couldn’t open this file." }
                }
                .photosPicker(isPresented: $picker, selection: $image, matching: .images)
                .onChange(of: image) { _, value in
                    guard let value else { return }
                    image = nil
                    collect {
                        guard let bytes = try await value.loadTransferable(type: Data.self) else {
                            throw BotError("Can’t open this image.")
                        }
                        return try await LocalFile.photo(bytes)
                    }
                }
                .fullScreenCover(isPresented: $camera) {
                    Camera { bytes in
                        camera = false
                        if let bytes { collect { try await LocalFile.photo(bytes) } }
                    }.ignoresSafeArea()
                }
                .confirmationDialog(
                    "Send to another model?", isPresented: .hasValue($reviewing),
                    titleVisibility: .visible, presenting: reviewing
                ) { turn in
                    if turn.canIncludePhotos {
                        Button("Send text only") { accept(turn, approved: true) }
                            .accessibilityIdentifier("chat.sendText")
                        Button(
                            turn.photos.count == 1
                                ? "Send with 1 photo" : "Send with \(turn.photos.count) photos"
                        ) {
                            accept(turn, approved: true, includingPhotos: true)
                        }.accessibilityIdentifier("chat.sendPhotos")
                    } else {
                        Button(turn.team == nil ? "Send once" : "Send this task") {
                            accept(turn, approved: true)
                        }
                    }
                    Button("Keep editing", role: .cancel) {}
                } message: { turn in
                    let names = turn.remote.map { "\($0.name) · \($0.base)" }.joined(separator: "\n")
                    let collaboration =
                        turn.team == nil
                        ? ""
                        : "\n\nThis task may also share bot names, roles, questions and answers with these connections. Bots can make up to \(BotTeam.limit) exchanges without asking again. Each reply may count toward usage."
                    Text(
                        names
                            + (turn.team?.files.isEmpty == false
                                ? "\n\nThe named bot and the original chat will get the file names and extracted text. Original files and image bytes stay on your phone."
                                : "")
                            + (turn.canIncludePhotos
                                ? "\n\nText includes recognized words and labels. Choose photos to include resized copies for this message only. The model must support images."
                                : "")
                            + (turn.draft.phoneData == nil
                                ? "" : "\n\nYour selected iPhone details will be included.")
                            + "\n\nThese connections may receive the message, recent conversation, instructions, relevant memories, file excerpts and attached web sources. A proxy may forward them. Providers may charge for use."
                            + collaboration
                    )
                }
                .problem($problem)
        } else {
            ContentUnavailableView(
                thread == nil ? "Conversation removed" : "Thread removed", systemImage: "bubble.left")
        }
    }

    private func closable<Content: View>(_ presented: Binding<Bool>, @ViewBuilder _ view: () -> Content)
        -> some View
    {
        NavigationStack {
            view().toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presented.wrappedValue = false }
                }
            }
        }
    }

    @ToolbarContentBuilder private func header(_ room: Room) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                showProfile = true
            } label: {
                HStack(spacing: 8) {
                    Portrait(room: room, size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        if thread != nil { Text("Thread").font(.subheadline.weight(.semibold)) }
                        Text(room.name).font(thread == nil ? .subheadline.weight(.semibold) : .caption)
                            .foregroundStyle(thread == nil ? Color.primary : Color.secondary).lineLimit(1)
                    }
                    .frame(minWidth: 52, maxWidth: 142, alignment: .leading)
                    .layoutPriority(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 42).padding(.leading, 7).padding(.trailing, 14)
                .background(Color(uiColor: .systemBackground), in: .capsule)
                .shadow(color: .black.opacity(0.065), radius: 12, y: 3)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain).labelStyle(.titleAndIcon)
            .accessibilityLabel(thread == nil ? "Details for \(room.name)" : "Thread in \(room.name)")
            .accessibilityIdentifier("chat.details").disabled(web != nil)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if app.running(id) {
                    Button("Stop reply", systemImage: "stop.circle", role: .destructive) { app.stop(id) }
                }
                if thread == nil {
                    Button("Threads", systemImage: "bubble.left.and.bubble.right") { showThreads = true }
                        .accessibilityIdentifier("chat.threads")
                }
                Button {
                    showProfile = true
                } label: {
                    Label(room.isGroup ? "Chat details" : "Bot details", systemImage: "info.circle")
                }
                if !room.isGroup {
                    Menu {
                        Picker("Model", selection: modelBinding) {
                            ModelOptions()
                        }
                        Button("Manage models") { showModels = true }
                    } label: {
                        Label(
                            app.state.model(room.modelID)?.name ?? (room.localModel ?? .automatic).name,
                            systemImage: "cpu")
                    }
                }
                Button {
                    showLibrary = true
                } label: {
                    Label("Library", systemImage: "books.vertical")
                }.accessibilityIdentifier("chat.library")
                Button {
                    showFiles = true
                } label: {
                    Label("Files", systemImage: "folder")
                }
                Button {
                    showRoutines = true
                } label: {
                    Label("Routines", systemImage: "clock")
                }.accessibilityIdentifier("chat.routines")
                Button {
                    do { try app.change { $0.edit(id) { $0.pinned.toggle() } } } catch {
                        problem = error.localizedDescription
                    }
                } label: {
                    Label(room.pinned ? "Unpin" : "Pin", systemImage: room.pinned ? "pin.slash" : "pin")
                }
                ShareLink("Export chat", item: room.exportText())
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Chat actions").accessibilityIdentifier("chat.actions").disabled(web != nil)
        }
    }

    private var modelBinding: Binding<ModelSelection> {
        Binding(
            get: { conversation?.selection ?? .local(.automatic) },
            set: { next in
                do { try app.selectModel(next, for: id) } catch { problem = error.localizedDescription }
            })
    }

    private func transcript(_ room: Room) -> some View {
        // Keep the composer outside the scroll view so the interactive
        // keyboard-dismiss gesture cannot consume touches on Send.
        VStack(spacing: 0) {
            if let request = voice, request.conversation, request.id == id, request.thread == thread {
                VoiceControls(request: request) {
                    if voice?.session == request.session { voice = nil }
                }.id(request.session)
            }
            ThreadView(
                room: thread == nil ? room.mainTranscript : room, startAt: route.message, thread: thread,
                voiceActive: voice != nil, browsing: web != nil,
                browserSummary: web != nil ? browserSummary : nil,
                summaries: thread == nil ? room.threads : [:], openThread: openThread, show: { preview = $0 },
                consult: { openRequest($0) }, navigate: navigate,
                read: { source in
                    keyboard = false
                    web = .revisiting(source)
                },
                reply: { message in
                    app.editDraft(id, thread: thread) { $0.quote = message.id }
                    keyboard = true
                },
                insert: { snippet in
                    let quote = "> " + snippet.replacingOccurrences(of: "\n", with: "\n> ")
                    app.editDraft(id, thread: thread) {
                        $0.text += ($0.text.isEmpty ? "" : "\n\n") + quote + "\n"
                    }
                    keyboard = true
                },
                retry: { post in
                    if post.delegation != nil {
                        openRequest(.retry(post.id))
                        return
                    }
                    guard
                        let source = room.posts.prefix(while: { $0.id != post.id }).last(where: {
                            $0.threadID == thread && $0.role == .user && $0.delegation == nil
                        }
                        )
                    else { return }
                    if room.draft.ready {
                        problem = "Send or clear your draft before retrying."
                        return
                    }
                    app.editDraft(id, thread: thread) {
                        $0 = Draft(
                            text: source.text, attachments: source.attachments, quote: source.quote,
                            webSources: source.webSources, phoneData: source.phoneData)
                    }
                    submit()
                }
            )
            .overlay {
                if room.posts.isEmpty && !keyboard && room.draft.text.isEmpty && web == nil {
                    EmptyChat(room: room) { value in insertTool(value) }
                }
            }
            PendingRequests(chat: id, thread: thread)
            if voice?.conversation != true {
                // Let the keyboard resign before the browser covers the composer.
                // Keeping the same field mounted also preserves the insertion point.
                composer(room)
                    .frame(minHeight: web == nil ? nil : 94)
                    .opacity(web == nil ? 1 : 0)
                    .accessibilityHidden(web != nil)
                    .allowsHitTesting(web == nil)
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private func composer(_ room: Room) -> some View {
        VStack(spacing: 8) {
            if let server = app.state.model(room.modelID) {
                if server.gateway == .chatGPT {
                    HStack(spacing: 12) {
                        Text("Using ChatGPT plan").foregroundStyle(.secondary)
                        Link("Manage usage", destination: GPTSetup.usage)
                    }
                    .font(.caption)
                }
                Button {
                    showProfile = true
                } label: {
                    Label(server.name + " · " + server.host, systemImage: "network")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let quote = room.post(room.draft.quote) {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left")
                    Text(quote.text.isEmpty ? "Attachment" : quote.text).lineLimit(2).font(.subheadline)
                    Spacer()
                    Button {
                        app.editDraft(id, thread: thread) { $0.quote = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel("Cancel reply")
                }
                .foregroundStyle(.secondary).padding(12).background(
                    .regularMaterial, in: .rect(cornerRadius: 18))
            }
            if let sources = room.draft.webSources, !sources.isEmpty { webChips(sources) }
            if let details = room.draft.phoneData {
                PhoneDataCard(text: details) { updated in
                    app.editDraft(id, thread: thread) { $0.phoneData = updated }
                }
            }
            if !room.draft.attachments.isEmpty || loading { draftFiles(room) }
            if room.isGroup {
                mentions(room)
            } else {
                PrivateMentions(room: room) { text in
                    draft.wrappedValue = text
                    keyboard = true
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                attachMenu(room)
                HStack(alignment: .bottom, spacing: 3) {
                    TextField(
                        thread == nil ? "Ask \(room.name)" : "Reply in thread", text: draft, axis: .vertical
                    )
                    .lineLimit(1...7)
                    .focused($keyboard)
                    .padding(.leading, 16).padding(.vertical, 11)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { keyboard = true })
                    .accessibilityIdentifier("chat.prompt")
                    if room.draft.ready {
                        Button {
                            submit()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .resizable().scaledToFit().frame(width: 36, height: 36)
                                .symbolRenderingMode(.monochrome)
                                .foregroundStyle(Color(uiColor: .label))
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain).disabled(loading)
                        .accessibilityLabel("Send").accessibilityIdentifier("chat.send")
                        .zIndex(2)
                    } else if app.running(id) {
                        roundButton("stop.fill", title: "Stop reply") { app.stop(id) }
                    } else {
                        Button {
                            voice = VoiceRequest(id: id, conversation: false, thread: thread)
                        } label: {
                            Image(systemName: "mic.fill").font(.body).foregroundStyle(.secondary)
                                .frame(width: 38, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Start dictation")
                        if !room.isGroup {
                            roundButton("waveform", title: "Start voice chat") {
                                voice = VoiceRequest(id: id, conversation: true, thread: thread)
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
                .background {
                    Color.clear
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
    }

    private func roundButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(Color(uiColor: .label)).frame(width: 35, height: 35)
                .overlay {
                    Image(systemName: symbol).font(.body.weight(.bold)).foregroundStyle(
                        Color(uiColor: .systemBackground))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }

    private func webChips(_ sources: [WebSource]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                    HStack(spacing: 3) {
                        Button {
                            savedSource = source
                        } label: {
                            SourceCard(source: source, index: index + 1).frame(width: 202)
                        }.buttonStyle(.plain).accessibilityIdentifier("web.draft.\(index)")
                        Button {
                            app.editDraft(id, thread: thread) {
                                $0.webSources?.removeAll { $0.id == source.id }
                                if $0.webSources?.isEmpty == true { $0.webSources = nil }
                            }
                        } label: {
                            Label("Remove \(source.title)", systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 34, height: 44)
                        }.accessibilityIdentifier("web.remove.\(index)")
                    }
                }
            }.padding(.horizontal, 14)
        }
    }

    private func attachMenu(_ room: Room) -> some View {
        Menu {
            Section {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        camera = true
                    } label: {
                        Label("Camera", systemImage: "camera")
                    }
                }
                Button {
                    picker = true
                } label: {
                    Label("Photos", systemImage: "photo")
                }
                Button {
                    importFile = true
                } label: {
                    Label("Choose file", systemImage: "folder")
                }
            }
            .disabled(loading || room.draft.attachments.count >= 4)
            Button {
                keyboard = false
                web = WebIntent.suggest(room.draft) ?? WebIntent(address: "", question: room.draft.text)
            } label: {
                Label("Browse the web", systemImage: "globe")
            }
            .disabled(room.draft.phoneData != nil || (room.draft.webSources?.count ?? 0) >= WebSource.maximum)
            .accessibilityIdentifier("chat.web")
            Menu {
                ForEach(OfflineTool.allCases, id: \.rawValue) { item in
                    Button(item.label) { insertTool(item) }
                }
            } label: {
                Label("Offline tools", systemImage: "iphone")
            }
            if !room.isGroup {
                if !room.hidden {
                    Button {
                        openRequest(.compose)
                    } label: {
                        Label("Message another bot", systemImage: "at")
                    }
                    .accessibilityIdentifier("bot.compose")
                }
                Button {
                    showTools = true
                } label: {
                    Label("This iPhone", systemImage: "apps.iphone")
                }
                .accessibilityIdentifier("chat.phone")
                let skills = room.skills.filter(\.enabled)
                if !skills.isEmpty {
                    Menu {
                        ForEach(skills) { item in
                            Button(item.name) {
                                draft.wrappedValue = item.name + " · " + draft.wrappedValue
                                keyboard = true
                            }
                        }
                    } label: {
                        Label("Skills", systemImage: "sparkles")
                    }
                }
            }
            Button {
                showRoutines = true
            } label: {
                Label("Routines", systemImage: "clock")
            }
        } label: {
            Image(systemName: "plus").font(.title3).frame(width: 46, height: 46)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain).accessibilityLabel("Attach or use a tool").accessibilityIdentifier("chat.plus")
    }

    private func insertTool(_ tool: OfflineTool) {
        app.editDraft(id, thread: thread) { $0.text = "/" + tool.rawValue + " " + $0.text }
        keyboard = true
    }

    private func draftFiles(_ room: Room) -> some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(room.draft.attachments.compactMap(room.document)) { file in
                    HStack {
                        Button {
                            preview = file
                        } label: {
                            AttachmentChip(file: file).frame(maxWidth: 180)
                        }
                        Button {
                            app.editDraft(id, thread: thread) { $0.attachments.removeAll { $0 == file.id } }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("Remove \(file.name)")
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
                }
                if loading { ProgressView("Reading on device…") }
            }
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private func mentions(_ room: Room) -> some View {
        let text = room.draft.text
        if let at = text.lastIndex(of: "@"), at == text.startIndex || text[text.index(before: at)].isWhitespace
        {
            let pattern = text[text.index(after: at)...].lowercased()
            let members = (["everyone"] + room.members.compactMap { app.room($0)?.name }).filter {
                $0.lowercased().hasPrefix(pattern)
            }
            if !members.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(members, id: \.self) { name in
                            Button("@" + name) {
                                draft.wrappedValue = String(text[...at]) + name + " "
                                keyboard = true
                            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func collect(_ work: @escaping () async throws -> LocalFile) {
        loading = true
        Task {
            defer { loading = false }
            do {
                let local = try await work()
                try app.attach(local.document, bytes: local.bytes, to: id, thread: thread)
            } catch { problem = (error as? BotError)?.message ?? "Can’t read this file. Try another." }
        }
    }

    private func submit() {
        if let room = conversation, let request = PhoneRequest.suggest(room) {
            keyboard = false
            suggestion = request
        } else {
            submitMessage()
        }
    }

    private func submitMessage() {
        // Named tasks can carry selected file excerpts directly to a teammate. Explicit selection,
        // quoted material and intentionally empty @mentions still open the
        // optional editor to choose the exact excerpt or write a question.
        if let room = conversation {
            do {
                if let request = try BotMention.resolve(room.draft, from: room, in: app.state) {
                    if request.question.isEmpty || room.draft.quote != nil {
                        _ = openRequest(.mention)
                        return
                    }
                    if let assigned = try WebIntent.assigned(request, from: room, in: app.state) {
                        if let issue = assigned.invalidLinks {
                            problem = issue
                            return
                        }
                        keyboard = false
                        web = assigned
                        return
                    }
                }
            } catch {
                problem = error.localizedDescription
                return
            }
        }
        if let room = conversation, let intent = WebIntent.suggest(room.draft) {
            if let issue = intent.invalidLinks {
                problem = issue
                return
            }
            keyboard = false
            web = intent
            return
        }
        do {
            let turn = try app.prepare(id, interactive: true, thread: thread)
            if !turn.remote.isEmpty { reviewing = turn } else { accept(turn, approved: false) }
        } catch { problem = error.localizedDescription }
    }

    // Invalid addresses also consume the action. Never fall through and
    // accidentally submit an intended bot message to this chat's provider.
    @discardableResult private func openRequest(_ start: DelegationStart) -> Bool {
        do {
            guard let request = try app.state.delegation(start, in: id, thread: thread) else { return false }
            keyboard = false
            botRequest = request
        } catch { problem = error.localizedDescription }
        return true
    }

    private func accept(_ turn: Turn, approved: Bool, includingPhotos: Bool = false) {
        do {
            try app.send(turn, approved: approved, includingPhotos: includingPhotos)
            if turn.team != nil { keyboard = false }
            ActivityHub.shared.followReply(app, room: id)
        } catch { problem = error.localizedDescription }
    }
}

private struct EmptyChat: View {
    let room: Room
    let use: (OfflineTool) -> Void
    @State private var unavailable = OnDeviceStatus.reason
    @Environment(\.scenePhase) private var scene
    @Environment(Workshop.self) private var app

    var body: some View {
        VStack(spacing: 12) {
            Portrait(room: room, size: 72)
            Text(room.name).font(.title2.weight(.semibold)).lineLimit(1)
            if room.isGroup {
                Text("Mention a bot with @ or ask everyone.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if let server = app.state.model(room.modelID) {
                Text("Review each message before it goes to \(server.host).")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if room.localModel == .apple, let unavailable {
                Text(unavailable).font(.subheadline).foregroundStyle(.secondary)
                Text("Available offline").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(
                    .top, 6)
                HStack {
                    Button("Notes") { use(.note) }
                    Button("Summarize") { use(.summary) }
                    Button("Tasks") { use(.actions) }
                }
                .controlSize(.small).buttonStyle(.bordered).buttonBorderShape(.capsule)
            } else {
                let local = room.localModel ?? .automatic
                let name =
                    local == .automatic
                    ? (unavailable == nil ? "On this iPhone" : "Qwen 2.5 · Offline") : local.name + " · Offline"
                Label(name, systemImage: "lock.fill").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 315)
        .padding(.horizontal, 20)
        .onChange(of: scene) { _, next in if next == .active { unavailable = OnDeviceStatus.reason } }
    }
}
