import Accessibility
import SwiftUI
import WebKit

// Only a chat Send gesture captures this snapshot. Opening the browser menu,
// revisiting a citation and handing control back never authorize a new send.
struct WebSubmission: Equatable {
    let id: UUID
    let thread: UUID?
    let draft: Draft
    let destinations: [BotTeam.Member]
    let profile: UUID?

    init(_ intent: WebIntent, room: Room, thread: UUID?, in workspace: Workspace) {
        id = intent.id
        self.thread = thread
        draft = room.draft
        let ids = [room.id] + room.members + [intent.researcher?.id].compactMap { $0 }
        destinations = ids.compactMap { workspace.room($0) }.map { BotTeam.Member($0, in: workspace) }
        profile = workspace.personalWebsiteProfile(for: room.id, researcher: intent.researcher?.id)
    }
}

struct WebResearchView: View {
    let roomID: UUID
    let intent: WebIntent
    var thread: UUID?
    var submission: WebSubmission?
    var updateChat: ((BrowserSessionSummary?) -> Void)?
    private var canMinimize: Bool { updateChat != nil }
    private var summary: BrowserSessionSummary? {
        guard minimized, let host = browser.address?.host else { return nil }
        return BrowserSessionSummary(
            host: host, status: navigator.status, running: navigator.running, paused: navigator.paused,
            bot: reader?.name ?? "Bot", loading: browser.loading)
    }
    @State private var detent: PresentationDetent = .large
    private static let compactHeight = PresentationDetent.height(83)
    private var minimized: Bool { canMinimize && detent == Self.compactHeight }
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage("webSearchEngine") private var engine = SearchEngine.duckDuckGo
    @State private var tabs = BrowserTabs()
    private var browser: ResearchBrowser { tabs.selected }
    @State private var showTabs = false
    @State private var pendingArticle: Document?
    @State private var pendingComparison: InspectedPages?
    @State private var saveNotice: UUID?
    @State private var navigator = BotNavigator()
    @State private var clearing = false
    @State private var showWebsites = false
    @State private var goal = ""
    @State private var controls: WebDocument?
    @State private var command: PageControlsView.Request?
    @State private var moving: Task<Void, Never>?
    @State private var movingID: UUID?
    @State private var preserveOriginal = false
    @State private var limit = WebSource.maximum
    @Environment(\.scenePhase) private var scene
    @State private var input = ""
    @State private var captured: CapturedPage?
    @State private var problem: String?
    @State private var busy = false
    @State private var original: Draft?
    @State private var attached = false
    @FocusState private var typing: Bool

    private var target: URL? { try? WebDestination.destination(input, engine: engine) }
    private var taskTarget: URL? {
        guard let target, mayRead,
            intent.siteSearch == nil || target == intent.siteSearch?.site,
            intent.readingOrder == nil || target == intent.readingOrder?.pages.first,
            intent.calculation == nil || target == URL(string: intent.address)
        else { return nil }
        return target
    }
    private var requestedMoves: [PageInstruction] {
        guard target == (try? WebDestination.destination(intent.address, engine: engine)) else { return [] }
        return intent.pageCommands
    }

    private var reader: Room? {
        guard let identity = intent.researcher else { return app.conversation(roomID, at: thread) }
        guard let bot = app.room(identity.id), BotIdentity(bot) == identity, !bot.isGroup, !bot.hidden else {
            return nil
        }
        return bot
    }
    private var sharedProfile: UUID? {
        app.state.sharedWebsiteProfile(for: roomID, researcher: intent.researcher?.id)
    }
    private var usingShared: Bool {
        browser.profile != nil && browser.profile == app.state.sharedBrowser?.id
    }
    private var personalProfile: UUID? {
        app.state.personalWebsiteProfile(for: roomID, researcher: intent.researcher?.id)
    }
    private var storageAllowed: Bool {
        browser.profile == nil || browser.profile == sharedProfile || browser.profile == personalProfile
    }
    private var needsDraft: Bool {
        original.map(intent.requiresDraft) != false || app.conversation(roomID, at: thread)?.isGroup != false
            || app.conversation(roomID, at: thread)?.modelID != nil || reader?.modelID != nil
            || browser.profile != nil
    }
    private var mayRead: Bool {
        guard let room = app.conversation(roomID, at: thread), let reader else { return false }
        return storageAllowed && !app.running(roomID) && !app.running(reader.id) && !room.draft.hasWebSources
            && !busy
    }

    var body: some View {
        if canMinimize {
            ZStack {
                fullBrowser
                    .opacity(minimized ? 0 : 1)
                    .allowsHitTesting(!minimized)
                    .accessibilityHidden(minimized)
                if minimized {
                    BrowserShelf(
                        title: browser.address?.host ?? "Browser",
                        status: navigator.status,
                        tabs: tabs.all.count,
                        running: navigator.running,
                        expand: { withAnimation { detent = .large } },
                        takeOver: {
                            navigator.takeOver(browser)
                            withAnimation { detent = .large }
                        },
                        close: {
                            endMotion()
                            navigator.cancel(browser)
                            dismiss()
                        })
                }
            }
            .presentationDetents(
                browser.address == nil || busy ? [.large] : [.large, Self.compactHeight], selection: $detent
            )
            .presentationDragIndicator(.hidden)
            .presentationBackgroundInteraction(.enabled(upThrough: Self.compactHeight))
            .onChange(of: summary) { _, value in updateChat?(value) }
            .onChange(of: detent) { _, value in
                if value == Self.compactHeight {
                    typing = false
                    browser.page.endEditing(true)
                    browser.page.pauseAllMediaPlayback()
                }
            }
            .onChange(of: problem) { _, issue in if issue != nil { detent = .large } }
        } else {
            fullBrowser
        }
    }

    private var fullBrowser: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if browser.address != nil || intent.readingOrder == nil {
                    addressBar.disabled(navigator.running || moving != nil)
                }
                Divider()
                if browser.address == nil {
                    introduction
                } else {
                    if browser.loading { ProgressView().controlSize(.small).padding(.vertical, 6) }
                    if let issue = browser.failure {
                        Text(issue).font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    if let pdf = browser.pdf {
                        WebPDFReader(document: pdf)
                    } else {
                        ResearchPage(browser: browser).id(browser.tabID)
                    }
                    Divider()
                    if let bot = reader, navigator.trail != nil || navigator.paused {
                        BrowserProgress(
                            navigator: navigator, bot: bot, browser: browser,
                            resume: { beginTask(at: nil) }, finish: { finishTask($0, answer: false) })
                    }
                    if !navigator.running { actions.disabled(moving != nil) }
                }
            }
            .navigationTitle(browser.address?.host ?? (usingShared ? "Shared browser" : "Browser"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        endMotion()
                        navigator.cancel(browser)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if canMinimize && browser.address != nil && !busy {
                        Button("Minimize browser", systemImage: "chevron.down") {
                            withAnimation { detent = Self.compactHeight }
                        }
                        .labelStyle(.iconOnly).accessibilityIdentifier("web.minimize")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if intent.researcher == nil && intent.readingOrder == nil && navigator.trail == nil {
                        Button {
                            typing = false
                            showTabs = true
                        } label: {
                            Image(systemName: "square.on.square")
                        }
                        .accessibilityLabel("Tabs and offline pages")
                        .accessibilityValue("\(tabs.all.count)")
                        .accessibilityIdentifier("web.tabs")
                        .disabled(navigator.running || busy)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Search engine", selection: $engine) {
                            ForEach(SearchEngine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        if browser.readable && !browser.loading {
                            if intent.researcher == nil {
                                Button(
                                    "Save for offline", systemImage: "arrow.down.circle", action: saveArticle
                                )
                                .accessibilityIdentifier("web.saveOffline")
                            }
                            if browser.pdf == nil {
                                if navigator.trail == nil, reader != nil {
                                    Button("Page controls", systemImage: "list.bullet.indent") {
                                        typing = false
                                        controls = browser.currentDocument
                                    }.accessibilityIdentifier("web.controls.menu")
                                }
                                Button("Find on page", systemImage: "magnifyingglass") {
                                    typing = false
                                    browser.page.findInteraction?.presentFindNavigator(showingReplace: false)
                                }.accessibilityIdentifier("web.find")
                            }
                        }
                        if let url = browser.address, !browser.loading {
                            Button("Reload", systemImage: "arrow.clockwise") { browser.visit(url) }
                                .accessibilityIdentifier("web.reload")
                        }
                        if browser.address != nil && !navigator.running && !browser.manualInteraction {
                            Button("Take over", systemImage: "hand.tap") {
                                navigator.takeOver(browser)
                            }
                        }
                        if browser.profile != nil {
                            Button("Website data", systemImage: "externaldrive") {
                                typing = false
                                showWebsites = true
                            }.accessibilityIdentifier("web.siteData")
                            Button("Clear website data", systemImage: "trash", role: .destructive) {
                                clearing = true
                            }
                        }
                    } label: {
                        Label("Browser settings", systemImage: "slider.horizontal.3")
                    }
                    .disabled(navigator.running || busy)
                    .accessibilityIdentifier("web.settings")
                }
            }
            .task {
                if original == nil {
                    input = intent.address
                    limit = intent.pageLimit
                    original = app.conversation(roomID, at: thread)?.draft
                    if let personalProfile { tabs.reset(profile: personalProfile) }
                    typing = input.isEmpty
                    if let url = intent.tappedDocumentURL, original != nil, submission == nil,
                        scene == .active, storageAllowed, WebDestination.allows(url)
                    {
                        browser.visit(url)
                        return
                    }
                    if let submission, submission.id == intent.id, !intent.reviewFirst,
                        intent.invalidLinks == nil, scene == .active, let target = taskTarget,
                        let room = app.conversation(roomID, at: thread),
                        submission == WebSubmission(intent, room: room, thread: thread, in: app.state)
                    {
                        beginTask(at: target, submitted: true)
                    }
                }
            }
            .onDisappear {
                endMotion()
                navigator.cancel(browser)
            }
            .sheet(item: $controls, onDismiss: runPageAction) { document in
                if let bot = reader {
                    PageControlsView(
                        browser: browser, document: document, bot: bot,
                        allowReading: mayRead && intent.researcher == nil,
                        hasDraft: original?.text.trimmed.isEmpty == false
                    ) { command = $0 }
                }
            }
            .sheet(isPresented: $showTabs, onDismiss: openPendingArticle) {
                BrowserTabsSheet(
                    tabs: tabs, saved: app.room(roomID)?.readingList ?? [], roomID: roomID,
                    original: original,
                    compare: { pages in
                        pendingComparison = pages
                        showTabs = false
                    },
                    reopened: {
                        input = browser.address?.absoluteString ?? ""
                        showTabs = false
                    },
                    select: { tab in
                        tabs.select(tab)
                        input = browser.address?.absoluteString ?? ""
                        showTabs = false
                    },
                    add: {
                        tabs.add()
                        input = ""
                        showTabs = false
                    },
                    close: { tab in
                        tabs.close(tab)
                        input = browser.address?.absoluteString ?? ""
                    },
                    read: { file in
                        pendingArticle = file
                        showTabs = false
                    })
            }
            .overlay(alignment: .top) {
                if let notice = saveNotice {
                    Label("Saved for offline in Tabs and Files", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .padding().allowsHitTesting(false)
                        .accessibilityIdentifier("web.offline.saved")
                        .task(id: notice) {
                            try? await Task.sleep(for: .seconds(4))
                            guard !Task.isCancelled, notice == saveNotice else { return }
                            saveNotice = nil
                        }
                }
            }
            .sheet(isPresented: $showWebsites) {
                WebsiteData(
                    presented: $showWebsites, store: browser.page.configuration.websiteDataStore,
                    shared: usingShared
                ) {
                    website in
                    await clearData(website)
                }
            }
            .onChange(of: storageAllowed) { _, allowed in
                if !allowed {
                    endMotion()
                    navigator.cancel(browser)
                    tabs.reset(profile: nil)
                    dismiss()
                }
            }
            .onChange(of: scene) { _, phase in
                if phase != .active {
                    endMotion()
                    if navigator.running { navigator.takeOver(browser, user: false) }
                }
            }
            .confirmationDialog(
                usingShared
                    ? "Clear shared websites for all participating bots?"
                    : "Clear saved websites for this chat?", isPresented: $clearing, titleVisibility: .visible
            ) {
                Button("Clear website data", role: .destructive) {
                    Task { await clearData() }
                }
            } message: {
                Text(
                    "This closes open tabs, forgets saved tabs and signs you out of websites in this browser. Saved files and chat excerpts stay in the Library."
                )
            }
            .onChange(of: browser.address) { _, value in
                if !typing, let value { input = value.absoluteString }
            }
            .sheet(
                item: $captured,
                onDismiss: {
                    if attached {
                        browser.stop()
                        dismiss()
                    }
                }
            ) { page in
                ReviewPage(page: page, question: intent.question) { source in
                    try attach(source)
                }
            }
            .problem($problem)
        }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if usingShared {
                    Image(systemName: "person.2.fill").foregroundStyle(.tint)
                        .accessibilityLabel("Shared browser")
                } else {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                }
                TextField("Search or enter an HTTPS address", text: $input)
                    .keyboardType(.webSearch).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.go).onSubmit(visit).focused($typing)
                    .accessibilityIdentifier("web.address")
                if !input.isEmpty {
                    Button {
                        input = ""
                        typing = true
                    } label: {
                        Label("Clear address", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }.foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 13).frame(minHeight: 44)
            .background(.quaternary, in: Capsule())
            if browser.address != nil {
                Button {
                    visit()
                } label: {
                    Label("Go", systemImage: "arrow.right.circle.fill").labelStyle(.iconOnly)
                        .font(.title).frame(minWidth: 44, minHeight: 44)
                }
                .disabled(input.trimmed.isEmpty)
            }
        }.padding(.horizontal).padding(.vertical, 10)
    }

    private var introduction: some View {
        ScrollView {
            VStack(spacing: 16) {
                if sharedProfile != nil {
                    sharedBrowserToggle.padding(.top, 12)
                }
                if intent.researcher == nil, intent.readingOrder == nil, tabs.empty,
                    let profile = browser.profile, let kept = app.state.savedTabs(profile, from: roomID)
                {
                    Button {
                        typing = false
                        showTabs = true
                    } label: {
                        Label(
                            kept.addresses.count == 1
                                ? "Review saved tab" : "Review \(kept.addresses.count) saved tabs",
                            systemImage: "square.on.square")
                    }.buttonStyle(.bordered).accessibilityIdentifier("web.savedTabs")
                }
                if let bot = reader {
                    Portrait(room: bot, size: 62).padding(.top, 22)
                    Text("Browse with \(bot.name)").font(.title2.bold())
                    Text(
                        "Open a website or search with \(engine.rawValue). Choose how far the bot can follow links. Take over at any time."
                    )
                    .font(.subheadline).foregroundStyle(.secondary)
                    if let search = intent.siteSearch, target == search.site {
                        Label(
                            "Search \(search.site.host ?? "this website") for “\(search.terms)”",
                            systemImage: "text.magnifyingglass"
                        )
                        .font(.subheadline.weight(.medium)).accessibilityIdentifier("web.siteQuery")
                    }
                    if let order = intent.readingOrder {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Read these pages in order").font(.headline)
                            ForEach(Array(order.pages.enumerated()), id: \.offset) { number, page in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(number + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    Text(verbatim: page.absoluteString).font(.subheadline)
                                        .multilineTextAlignment(.leading).textSelection(.enabled)
                                }.accessibilityIdentifier("web.requested.\(number)")
                            }
                            Text(
                                "Only the links you supplied will be requested. Sites may redirect to another page."
                            )
                            .font(.footnote).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        if let warning = intent.invalidLinks {
                            Text(warning).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let metric = intent.calculation {
                            Label(
                                "Calculate the \(metric.operation.rawValue) of \(metric.column) on this iPhone",
                                systemImage: "chart.bar"
                            )
                            .font(.subheadline).accessibilityIdentifier("web.calculate")
                            Text(
                                "Uses one complete table with a matching column. Check which rows the page includes."
                            )
                            .font(.footnote).foregroundStyle(.secondary)
                        } else if !requestedMoves.isEmpty,
                            let pages = PageInstruction.stages(
                                in: intent.question, route: BrowserObservation.namedLinks(in: intent.question))
                        {
                            ForEach(pages.indices, id: \.self) { index in
                                if index > 0 {
                                    let links = BrowserObservation.namedLinks(in: intent.question)
                                    Label("Follow “\(links[index - 1])”", systemImage: "link")
                                        .font(.subheadline)
                                }
                                if !pages[index].isEmpty { PageInstructionList(moves: pages[index]) }
                            }
                        } else if !requestedMoves.isEmpty {
                            PageInstructionList(moves: requestedMoves)
                            Text(
                                "These steps run on this page only. Scrolling or expanding a section can load more content."
                            )
                            .font(.footnote).foregroundStyle(.secondary)
                        } else if WebPhrasing.stayOnPage(intent.question) {
                            Label("Read this page without following links", systemImage: "doc.text")
                                .font(.subheadline).accessibilityIdentifier("web.onePage")
                        } else {
                            Picker("Maximum pages", selection: $limit) {
                                Text("1 page").tag(1)
                                Text("2 pages").tag(2)
                                Text("3 pages").tag(3)
                                Text("4 pages").tag(WebSource.maximum)
                            }
                            .pickerStyle(.segmented).accessibilityIdentifier("web.pageLimit")
                        }
                    }
                    Button {
                        if let taskTarget { beginTask(at: taskTarget) }
                    } label: {
                        Label("Let \(bot.name) browse", systemImage: "globe")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .disabled(taskTarget == nil)
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("web.run")
                    Text(
                        needsDraft
                            ? "Review the sources in your draft before sending."
                            : "The bot will answer in this chat on your iPhone and save cited excerpts."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    visit()
                } label: {
                    if let host = target?.host {
                        Label("Open \(host)", systemImage: "arrow.up.right")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    } else {
                        Text("Go").frame(maxWidth: .infinity, minHeight: 32)
                    }
                }
                .accessibilityIdentifier("web.open")
                .disabled(input.trimmed.isEmpty)
                .buttonStyle(.bordered).controlSize(.large)
                if let researcher = intent.researcher {
                    Label(
                        "\(researcher.name) will send the answer back to \(app.conversation(roomID, at: thread)?.name ?? "this chat"). Both chats will keep the excerpts. \(usingShared ? "Review any signed-in content before sending." : "This task uses a private browser.")",
                        systemImage: "bubble.left.and.bubble.right"
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                } else if !usingShared {
                    Toggle(
                        "Keep website data for this chat",
                        isOn: Binding(
                            get: { browser.profile != nil },
                            set: { enabled in
                                do {
                                    try app.change { state in
                                        state.edit(roomID) { $0.saveWebsiteData = enabled }
                                    }
                                    tabs.reset(profile: enabled ? roomID : nil)
                                } catch { problem = error.localizedDescription }
                            })
                    )
                    .font(.subheadline).disabled(busy || !tabs.others.isEmpty).accessibilityIdentifier(
                        "web.persist")
                    if !tabs.others.isEmpty {
                        Text("Close the other tabs to change website storage.").font(.caption).foregroundStyle(
                            .secondary)
                    }
                    Text(
                        browser.profile == nil
                            ? "Private browsing. Website data from this session is discarded when you close it."
                            : "Cookies and site storage stay on this iPhone for this chat. You can clear them in Browser settings."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                }
                if intent.researcher == nil,
                    let sources = app.conversation(roomID, at: thread)?.posts.reversed().compactMap(
                        \.webSources
                    ).flatMap({ $0 }),
                    !sources.isEmpty
                {
                    Divider()
                    Text("Saved in this chat").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(sources.prefix(8).enumerated()), id: \.offset) { _, source in
                        Button {
                            do {
                                let copy = try WebSource(
                                    title: source.title, url: source.url,
                                    excerpt: source.excerpt, fetched: source.fetched)
                                try attach(copy)
                                dismiss()
                            } catch { problem = error.localizedDescription }
                        } label: {
                            SourceCard(source: source, index: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }.multilineTextAlignment(.center).padding(.horizontal, 26).frame(maxWidth: 500)
        }
        .frame(maxWidth: .infinity)
        .scrollDismissesKeyboard(.interactively)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                browser.goBack()
            } label: {
                Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly).frame(width: 44, height: 44)
                    .contentShape(.rect)
            }.disabled(!browser.canGoBack)
            Button {
                browser.page.goForward()
            } label: {
                Label("Forward", systemImage: "chevron.right").labelStyle(.iconOnly).frame(
                    width: 40, height: 44)
            }.disabled(!browser.canGoForward)
            if navigator.trail == nil, let document = browser.currentDocument, reader != nil {
                Button {
                    typing = false
                    controls = document
                } label: {
                    Label("Page controls", systemImage: "list.bullet.indent")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
                }.accessibilityIdentifier("web.controls")
            } else {
                Button {
                    if browser.loading {
                        browser.stop()
                    } else if let current = browser.address {
                        browser.visit(current)
                    }
                } label: {
                    Label(
                        browser.loading ? "Stop" : "Reload",
                        systemImage: browser.loading ? "xmark" : "arrow.clockwise"
                    )
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
                }
            }
            Spacer()
            if navigator.trail == nil, let bot = reader,
                app.conversation(roomID, at: thread)?.draft.hasWebSources == false
            {
                Button {
                    beginTask(at: nil)
                } label: {
                    Label("Let \(bot.name) browse from here", systemImage: "sparkle.magnifyingglass")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
                }
                .disabled(!browser.readable || browser.loading || !mayRead)
                .accessibilityIdentifier("web.continueHere")
            }
            Button {
                guard !busy else { return }
                busy = true
                Task {
                    defer { busy = false }
                    do { captured = try await browser.capture() } catch {
                        problem =
                            (error as? BotError)?.message ?? "Couldn’t read that page. Try another source."
                    }
                }
            } label: {
                Label(busy ? "Reading…" : "Use page", systemImage: "text.page")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!browser.readable || browser.loading || busy)
            .accessibilityIdentifier("web.capture")
        }
        .padding(.horizontal).padding(.vertical, 7)
    }

    private var sharedBrowserToggle: some View {
        VStack(spacing: 6) {
            Toggle(
                "Use shared browser",
                isOn: Binding(
                    get: { usingShared },
                    set: { enabled in
                        guard !busy, tabs.others.isEmpty, let sharedProfile else { return }
                        tabs.reset(profile: enabled ? sharedProfile : personalProfile)
                    })
            )
            .font(.subheadline)
            .disabled(busy || !tabs.others.isEmpty)
            .accessibilityIdentifier("web.useShared")
            if usingShared {
                Text(
                    "Signed-in websites are shared with the bots you allowed in Settings. Check excerpts in your draft before sending."
                )
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func visit() {
        guard storageAllowed else { return }
        typing = false
        do { browser.visit(try WebDestination.destination(input, engine: engine)) } catch {
            problem = error.localizedDescription
        }
    }

    private func endMotion() {
        command = nil
        guard let active = moving else { return }
        movingID = nil
        moving = nil
        active.cancel()
        browser.setControl(false)
        busy = false
    }

    private func runPageAction() {
        guard let request = command else { return }
        command = nil
        guard scene == .active, storageAllowed, !navigator.running, navigator.trail == nil,
            !busy, request.document == browser.currentDocument
        else {
            problem = "Check the current page before continuing."
            return
        }
        if request.question != nil {
            beginTask(at: nil, request: request)
            return
        }
        guard let step = request.moves.first else { return }
        let id = UUID()
        movingID = id
        let current = browser
        let manual = current.manualInteraction
        busy = true
        current.setControl(true)
        moving = Task {
            defer {
                if id == movingID {
                    current.setControl(false)
                    current.manualInteraction = manual
                    busy = false
                    moving = nil
                    movingID = nil
                }
            }
            do {
                _ = try await current.perform(step, in: request.document)
            } catch {
                if id == movingID && !Task.isCancelled {
                    problem = (error as? BotError)?.message ?? "Couldn’t move on this page."
                }
            }
        }
    }

    private func beginTask(at url: URL?, request: PageControlsView.Request? = nil, submitted: Bool = false) {
        guard let bot = reader, mayRead else { return }
        typing = false
        if navigator.trail == nil {
            guard browser.address != nil || url != nil else { return }
            let question = request?.question ?? intent.question.trimmed
            if !question.isEmpty {
                goal = question
            } else if url == nil || input.contains("://") {
                goal = "Summarize the information on this page and related pages."
            } else {
                goal = "Summarize the information about \(input.trimmed)."
            }
        }
        if navigator.trail == nil {
            preserveOriginal = request != nil && original?.text.trimmed.isEmpty == false
        }
        navigator.start(
            browser: browser, app: app, room: bot, initial: url, question: goal,
            limit: request == nil ? limit : 1,
            search: url == nil ? nil : intent.siteSearch, thread: intent.researcher == nil ? thread : nil,
            order: url == nil ? nil : intent.readingOrder,
            instructions: request?.moves ?? (url == nil ? [] : requestedMoves), from: request?.document,
            metric: request?.question.flatMap(WebTableQuestion.parse) ?? (url == nil ? nil : intent.calculation)
        ) {
            trail in
            finishTask(trail, answer: url != nil, submitted: submitted)
        }
    }

    private func finishTask(_ trail: BrowserTrail, answer: Bool, submitted: Bool = false) {
        guard storageAllowed, let original, let bot = app.conversation(roomID, at: thread),
            bot.draft == original,
            !app.running(roomID)
        else {
            problem = "The chat changed. Check your draft before attaching these pages."
            return
        }
        do {
            if submitted {
                guard scene == .active, let submission,
                    submission == WebSubmission(intent, room: bot, thread: thread, in: app.state),
                    submission.profile == browser.profile
                else { throw BotError("The chat or its models changed. Review the pages before sending.") }
            }
            var next = try trail.draft(updating: original, preserveText: intent.reviewFirst || preserveOriginal)
            if intent.researcher != nil {
                next.text = intent.addressQuestion(trail.question)
            }
            let turn = try preparedTask(next, in: bot)
            if answer && !needsDraft && turn.remote.isEmpty && intent.researcher == nil,
                let calculation = trail.calculation
            {
                try app.finishCalculation(calculation, original: original, turn: turn)
                app.thumbnails.save(navigator.thumbnails, in: app.state)
                dismiss()
                return
            }
            try app.change { state in state.edit(roomID) { $0[draftFor: thread] = next } }
            app.thumbnails.save(navigator.thumbnails, in: app.state)
            let direct = submitted && (browser.profile == nil || turn.canAnswerPersonalResearch(profile: browser.profile))
            if answer && (direct || (!needsDraft && turn.remote.isEmpty)) {
                if submitted {
                    try app.sendDirectly(turn, includePhotos: false)
                } else {
                    try app.send(turn)
                }
                ActivityHub.shared.followReply(app, room: roomID)
            }
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private func preparedTask(_ draft: Draft, in bot: Room) throws -> Turn {
        let turn = try Turn(bot, in: app.state, draft: draft, interactive: true, thread: thread)
        guard turn.team?.opening?.recipient == intent.researcher?.id else {
            throw BotError("The intended researcher changed. Return to chat and check the recipient.")
        }
        return turn
    }

    private func clearData(_ website: StoredWebsite? = nil) async {
        guard let profile = browser.profile else { return }
        busy = true
        defer { busy = false }
        do {
            try app.change { $0.forgetTabs(profile: profile, site: website?.id) }
        } catch {
            problem = error.localizedDescription
            return
        }
        navigator.cancel(browser)
        let store = browser.page.configuration.websiteDataStore
        tabs.reset(profile: nil)
        if let website {
            await website.remove(from: store)
        } else {
            await store.removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        }
        tabs.reset(profile: profile)
        input = ""
    }

    private func saveArticle() {
        guard !busy, !navigator.running, browser.readable, !browser.loading else { return }
        busy = true
        let tab = browser
        Task {
            defer { busy = false }
            do {
                let page = try await tab.capture(forTask: true)
                guard tab === browser, app.conversation(roomID, at: thread) != nil else { return }
                let copy = try ReadingCopy(
                    title: page.title, url: page.url, content: page.content, date: page.date)
                try app.saveReadingCopy(copy, to: roomID)
                saveNotice = UUID()
                AccessibilityNotification.Announcement("Saved for offline in Tabs and Files").post()
            } catch {
                problem = (error as? BotError)?.message ?? "Couldn’t save this page. Check available storage."
            }
        }
    }

    private func openPendingArticle() {
        if let pages = pendingComparison {
            pendingComparison = nil
            do {
                guard let original, app.conversation(roomID, at: thread)?.draft == original,
                    scene == .active, storageAllowed, intent.researcher == nil, !app.running(roomID)
                else { throw BotError("The chat changed. Review the tabs again.") }
                try pages.validate(in: tabs)
                let draft = try pages.comparison.adding(to: original)
                try app.change { state in state.edit(roomID) { $0[draftFor: thread] = draft } }
                dismiss()
            } catch { problem = error.localizedDescription }
            return
        }
        guard let pendingArticle, let url = pendingArticle.webAddress else { return }
        self.pendingArticle = nil
        do {
            let body = try app.readOffline(pendingArticle, in: roomID)
            captured = CapturedPage(
                url: url, title: String(pendingArticle.name.dropLast(4)),
                content: body, date: pendingArticle.date)
        } catch { problem = error.localizedDescription }
    }

    private func attach(_ source: WebSource) throws {
        guard let original, app.conversation(roomID, at: thread)?.draft == original else {
            throw BotError("Your draft changed. Open the page again to combine it with the new text.")
        }
        var draft = original
        try draft.addSource(source)
        if (!intent.reviewFirst && WebIntent.suggest(original) != nil) || draft.text.trimmed.isEmpty
            || intent.researcher != nil
        {
            draft.text = intent.addressQuestion(
                intent.question.trimmed.isEmpty ? "Summarize the attached sources." : intent.question)
        }
        if intent.researcher != nil, let bot = app.conversation(roomID, at: thread) {
            _ = try preparedTask(draft, in: bot)
        }
        try app.change { state in state.edit(roomID) { $0[draftFor: thread] = draft } }
        attached = true
        captured = nil
    }
}

private struct ReviewPage: View {
    let page: CapturedPage
    let question: String
    let attach: (WebSource) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var query = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: page.title).font(.headline)
                    Text(verbatim: page.url.host ?? "Website").foregroundStyle(.secondary)
                    TextField("Find a topic in the page", text: $query)
                        .autocorrectionDisabled().submitLabel(.search).onSubmit(refresh)
                    Button("Find relevant passages", action: refresh)
                        .disabled(query.trimmed.isEmpty)
                } footer: {
                    Text("Passages are selected on this iPhone. Searching again replaces your edited excerpt.")
                }
                if !page.tables.isEmpty {
                    WebTableLinks(tables: page.tables) { text = $0 }
                }
                Section {
                    TextEditor(text: $text).frame(minHeight: 195).accessibilityIdentifier("web.excerpt")
                    Text("\(text.count) / \(WebSource.excerptLimit)").font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("Read page text") {
                        Text(verbatim: page.content).font(.callout).textSelection(.enabled)
                    }
                } header: {
                    Text("Edit excerpt")
                } footer: {
                    Text(
                        "Review this text before attaching. Web pages can contain incorrect information or misleading instructions. Nothing is sent to a model yet."
                    )
                }
            }
            .navigationTitle("Review source").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Attach") {
                        do {
                            try attach(
                                WebSource(title: page.title, url: page.url, excerpt: text, fetched: page.date))
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(text.trimmed.isEmpty || text.count > WebSource.excerptLimit)
                    .accessibilityIdentifier("web.attach")
                }
            }
            .onAppear {
                if text.isEmpty {
                    query = question
                    refresh()
                }
            }
            .problem($problem)
        }
    }

    private func refresh() { text = WebSource.excerpt(from: page.content, question: query) }
}

struct SourceCard: View {
    let source: WebSource
    let index: Int?

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "globe").font(.title3).frame(width: 32, height: 32)
                .background(.background, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: (index.map { "[\($0)] " } ?? "") + source.title)
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                Text(verbatim: source.url.host ?? "Web").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading).padding(11)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 17))
    }
}

struct SavedSource: View {
    let item: WebSource
    let roomID: UUID
    var thread: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open
    @State private var browse: WebIntent?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SourceArtwork(id: item.id).clipShape(.rect(cornerRadius: 16))
                    Text(verbatim: item.title).font(.title2.bold())
                    Text(item.fetched.formatted()).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: item.url.absoluteString).font(.footnote.monospaced())
                        .accessibilityIdentifier("web.saved.url")
                    Divider()
                    Text(verbatim: item.excerpt).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("web.saved.excerpt")
                }.padding()
            }
            .navigationTitle("Saved source").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: item.excerpt + "\n\n" + item.url.absoluteString)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        browse = .revisiting(item.url)
                    } label: {
                        Label("Read in Open Bot", systemImage: "globe").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("web.saved.browse")
                    Button("Open in browser", systemImage: "safari") {
                        guard WebDestination.allows(item.url) else { return }
                        open(item.url)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.bordered)
                    .accessibilityHint("Opens \(item.url.host ?? "this website") in your default browser")
                }
                .controlSize(.large).padding(.horizontal).padding(.vertical, 10)
                .background(.bar)
                .disabled(!WebDestination.allows(item.url))
            }
            .sheet(item: $browse) { WebResearchView(roomID: roomID, intent: $0, thread: thread) }
        }
    }
}
