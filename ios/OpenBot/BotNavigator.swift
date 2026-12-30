import SwiftUI
import WebKit

/// One visible browsing task. Page selection stays on this phone even if
/// the chat normally uses a hosted model. Each step is limited to links the
/// pages in this task actually offered. Moving control to the owner invalidates
/// late WebKit and model callbacks as well as cancelling the underlying task.
@MainActor @Observable final class BotNavigator {
    private(set) var trail: BrowserTrail?
    private(set) var status = ""
    private(set) var running = false
    private(set) var paused = false
    private(set) var step: Int = 0
    private var pageMoves: PageMoveProgress<WebDocument>?
    private var stages: [[PageInstruction]] = []
    @ObservationIgnored private var moveHost: String?
    @ObservationIgnored private var current: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private var readingOrder: ReadingOrder?
    @ObservationIgnored private var calculation: WebTableQuestion?
    @ObservationIgnored private(set) var thumbnails: [UUID: Data] = [:]

    func start(
        browser: ResearchBrowser, app: Workshop, room: Room, initial: URL?, question: String, limit: Int,
        search: WebsiteSearch? = nil, thread: UUID? = nil, order: ReadingOrder? = nil,
        instructions: [PageInstruction] = [], from document: WebDocument? = nil,
        metric: WebTableQuestion? = nil,
        complete: @escaping @MainActor (BrowserTrail) -> Void
    ) {
        guard !running, !app.running(room.id) else {
            status = "Wait for this chat to finish or stop its reply first."
            return
        }
        if trail == nil {
            guard instructions.count <= 3,
                instructions.isEmpty
                    || (search == nil && order == nil
                        && ((initial != nil && document == nil)
                            || (document != nil && document == browser.currentDocument)))
            else {
                status = "Check this page and try again."
                return
            }
            if let order {
                guard initial == order.pages.first, order.pages.count == limit else {
                    status = "Return to chat and review the links again."
                    return
                }
            }
            calculation = metric
            readingOrder = order
            let route = BrowserObservation.namedLinks(in: question)
            if !instructions.isEmpty, initial != nil, !route.isEmpty {
                guard metric == nil, let pages = PageInstruction.stages(in: question, route: route),
                    pages.flatMap({ $0 }) == instructions, pages.count <= limit
                else {
                    status = "Check the link order and page limit before continuing."
                    return
                }
                stages = pages
                prepareStage(0, at: initial)
            } else if !instructions.isEmpty || document != nil {
                pageMoves = PageMoveProgress(instructions, document: document)
                moveHost = initial?.host?.lowercased()
            }
            trail = BrowserTrail(
                question: question, limit: (instructions.isEmpty || !stages.isEmpty) && metric == nil ? limit : 1,
                useNamedLinks: order == nil && search == nil && initial != nil)
        } else if let pageMoves, initial != nil || !pageMoves.canResume(on: browser.currentDocument) {
            status = "Cancel and start again to review the page controls."
            return
        }
        let token = UUID()
        runID = token
        paused = false
        running = true
        browser.setControl(true)
        if let initial {
            status = "Opening " + (initial.host ?? "site")
            browser.visit(initial)
        } else {
            status = "Reading this page"
        }
        let localModel = room.localModel ?? .automatic
        current = Task { [weak self, weak browser, weak app] in
            guard let self, let app, let browser else { return }
            defer {
                if self.runID == token {
                    self.running = false
                    self.current = nil
                    browser.setControl(false)
                }
            }
            do {
                var resuming = initial == nil
                if let search, let initial, initial == search.site {
                    try await browser.waitUntilReadable()
                    try self.validate(token, app: app, room: room, thread: thread)
                    let results = try await browser.findSearch(search)
                    try self.validate(token, app: app, room: room, thread: thread)
                    self.status = "Searching " + (initial.host ?? "site")
                    browser.visit(results)
                }
                while var progress = self.trail, !progress.full {
                    try await browser.waitUntilReadable()
                    try self.validate(token, app: app, room: room, thread: thread)
                    if self.pageMoves != nil {
                        guard let current = browser.currentDocument,
                            self.moveHost == nil || current.url.host?.lowercased() == self.moveHost,
                            self.pageMoves?.bind(current) == true
                        else {
                            throw BotError("The site changed. Review the new page before continuing.")
                        }
                        while let move = self.pageMoves?.next() {
                            self.status = move.title
                            let label: String?
                            do {
                                label = try await browser.perform(move, in: current)
                            } catch {
                                if self.runID == token && !Task.isCancelled {
                                    self.pageMoves?.retry(move)
                                }
                                throw error
                            }
                            try self.validate(token, app: app, room: room, thread: thread)
                            self.pageMoves?.finish(focus: label)
                        }
                    }
                    self.status = "Reading " + (browser.address?.host ?? "page")
                    let page = try await browser.capture(
                        forTask: true, includeImage: initial != nil && app.state.allowsSourceThumbnails)
                    try self.validate(token, app: app, room: room, thread: thread)
                    let numbers = try self.calculation?.calculate(page.tables)
                    let observation = try progress.add(
                        page: page.url, title: page.title,
                        text: page.content, anchors: self.readingOrder == nil ? page.links : [],
                        resuming: resuming, focus: self.pageMoves?.focus, result: numbers)
                    if let image = page.preview { self.thumbnails[observation.source.id] = image }
                    resuming = false
                    self.trail = progress
                    self.step = progress.observations.count
                    if let order = self.readingOrder {
                        guard !progress.full, let next = order.next(after: self.step) else { break }
                        self.status = "Opening source \(self.step + 1) of \(order.pages.count)"
                        browser.visit(next)
                        continue
                    }
                    if progress.full || WebPhrasing.stayOnPage(question) {
                        break
                    }
                    let choice: String
                    if !progress.route.isEmpty {
                        guard observation.options.count == 1 else {
                            throw BotError(
                                "No unique matching link on this page. Take over or use the pages read so far.")
                        }
                        choice = "1"
                    } else if observation.options.isEmpty {
                        break
                    } else {
                        self.status = "Checking links on this iPhone"
                        let prompt = try observation.navigationPrompt(goal: question, localModel: localModel)
                        let proposed = try await app.engine.complete(prompt, with: nil) { _ in }
                        choice = observation.checkedChoice(proposed, for: question)
                    }
                    try self.validate(token, app: app, room: room, thread: thread)
                    guard !browser.loading, browser.currentURL == page.url else {
                        throw BotError(
                            "The site changed while the bot was reading. Take over and check the page.")
                    }
                    guard let link = progress.follow(choice, from: observation) else { break }
                    self.trail = progress
                    self.status = "Following “" + String(link.name.prefix(60)) + "”"
                    self.prepareStage(self.step, at: link.url)
                    browser.visit(link.url, userDestination: false)
                }
                try self.validate(token, app: app, room: room, thread: thread)
                if let trail = self.trail, !trail.sources.isEmpty {
                    self.status = self.step == 1 ? "Read one page" : "Read \(self.step) pages"
                    complete(trail)
                }
            } catch {
                if self.runID == token, !Task.isCancelled {
                    self.paused = true
                    self.status = (error as? BotError)?.message ?? "The bot paused. Check the page to continue."
                }
            }
        }
    }

    private func prepareStage(_ index: Int, at url: URL?) {
        guard stages.indices.contains(index) else { return }
        pageMoves = PageMoveProgress(stages[index], document: nil)
        moveHost = url?.host?.lowercased()
    }

    private func validate(_ token: UUID, app: Workshop, room: Room, thread: UUID?) throws {
        try Task.checkCancellation()
        guard runID == token else { throw CancellationError() }
        guard let latest = app.conversation(room.id, at: thread), latest.selection == room.selection,
            latest.draft == room.draft, latest.members == room.members, !app.running(room.id)
        else { throw BotError("The chat changed. Review these sources before using them.") }
    }

    func takeOver(_ browser: ResearchBrowser, user: Bool = true) {
        // The page can already be readable during the initial settling delay.
        // Bind before the owner can navigate, never on a later handback.
        if running, let host = moveHost, let current = browser.currentDocument,
            current.url.host?.lowercased() == host
        {
            _ = pageMoves?.bind(current)
        }
        runID = UUID()
        current?.cancel()
        current = nil
        running = false
        paused = true
        browser.setControl(false)
        browser.manualInteraction = user
        if user { thumbnails = [:] }
        status = user ? "You’re in control" : "Task paused"
    }

    func cancel(_ browser: ResearchBrowser) {
        takeOver(browser, user: false)
        browser.stop()
        trail = nil
        readingOrder = nil
        calculation = nil
        pageMoves = nil
        stages = []
        moveHost = nil
        thumbnails = [:]
        paused = false
        status = ""
        step = 0
    }

    func canResume(in browser: ResearchBrowser) -> Bool {
        pageMoves?.canResume(on: browser.currentDocument) ?? true
    }
}

struct BrowserProgress: View {
    let navigator: BotNavigator
    let bot: Room
    let browser: ResearchBrowser
    let resume: () -> Void
    let finish: (BrowserTrail) -> Void

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Portrait(room: bot, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: navigator.running ? "\(bot.name) is browsing" : navigator.status)
                        .font(.subheadline.weight(.semibold)).lineLimit(3)
                    if navigator.running {
                        Text(navigator.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    } else if navigator.paused {
                        Text(
                            navigator.canResume(in: browser)
                                ? "The bot can continue on this page when you give control back."
                                : "Cancel and start again to review the page controls."
                        )
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if navigator.running {
                    Button("Take over") { navigator.takeOver(browser) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("web.takeover")
                } else if navigator.paused && navigator.trail?.full != true {
                    Button(browser.manualInteraction ? "I’m done" : "Resume", action: resume)
                        .buttonStyle(.borderedProminent)
                        .disabled(!browser.readable || browser.loading || !navigator.canResume(in: browser))
                        .accessibilityIdentifier("web.resume")
                }
            }
            if let trail = navigator.trail, !trail.sources.isEmpty {
                HStack {
                    Text(trail.sources.count == 1 ? "1 source" : "\(trail.sources.count) sources")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    if !navigator.running {
                        Button("Use sources") { finish(trail) }.accessibilityIdentifier("web.useSources")
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
    }
}
