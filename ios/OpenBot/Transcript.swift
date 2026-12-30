import SwiftUI

struct ThreadView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    let room: Room
    let startAt: UUID?
    let thread: UUID?
    let voiceActive: Bool
    let browsing: Bool
    let browserSummary: BrowserSessionSummary?
    let summaries: [UUID: ThreadSummary]
    let openThread: (UUID) -> Void
    let show: (Document) -> Void
    let consult: (DelegationStart) -> Void
    let navigate: (UUID?, UUID?) -> Void
    let read: (URL) -> Void
    let reply: (Post) -> Void
    let insert: (String) -> Void
    let retry: (Post) -> Void
    @State private var nearBottom = true
    @State private var followsLatest = true
    @State private var movingByHand = false
    @State private var selection: Post?
    @State private var page: PageRoute?
    @State private var scheduled: RoutineRoute?
    @State private var player = SpeechPlayer()
    @State private var memo = MemoPlayer()
    @State private var link: SiteReference?
    @State private var source: WebSource?
    @State private var reading: URL?
    @State private var export: ReplyContents?
    @State private var problem: String?
    @Environment(Workshop.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("replyHaptics") private var haptics = true
    @Environment(\.openURL) private var openURL

    // A pending answer stays at the bottom in storage. While a helper is
    // speaking above it, follow the helper instead of showing two spinners.
    private var visiblePosts: ArraySlice<Post> {
        var posts = room.posts[...]
        while let waiting = posts.last, waiting.status == .streaming && waiting.text.isEmpty,
            posts.dropLast().last?.status == .streaming
        {
            posts = posts.dropLast()
        }
        return posts
    }

    var body: some View {
        let citations = TranscriptSources(room.posts)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(visiblePosts.enumerated(), id: \.element.id) { offset, post in
                        // visiblePosts only trims the tail, so the previous post
                        // is available without scanning the chat for each row.
                        let previous = offset > 0 ? room.posts[offset - 1] : nil
                        let stamped = showsTime(post, after: previous)
                        VStack(spacing: 18) {
                            if stamped {
                                Text(stamp(post.date))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                            row(post, citations: citations[post.id])
                            if post.id == thread {
                                HStack {
                                    Text("Replies").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Rectangle().fill(.quaternary).frame(height: 1)
                                }
                                .padding(.horizontal, 5)
                                .accessibilityIdentifier("thread.divider")
                            }
                        }
                        .padding(.top, previous != nil && (stamped || previous?.role != post.role) ? 12 : 0)
                        .id(post.id)
                    }
                    if let browserSummary {
                        BrowserDraft(session: browserSummary, draft: room.draft.text)
                    }
                    Color.clear.frame(height: 1).id("latest")
                }
                .disabled(browsing)
                .padding(.horizontal, 11)
                .padding(.top, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.top, for: .alignment)
            .onScrollGeometryChange(for: Bool.self) { layout in
                layout.visibleRect.maxY + 90 >= layout.contentSize.height
            } action: { _, next in
                nearBottom = next
                if movingByHand { followsLatest = next }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { movingByHand = true }
                if phase == .idle, movingByHand {
                    followsLatest = nearBottom
                    movingByHand = false
                }
            }
            .onChange(of: browserSummary != nil) { _, visible in
                if visible && followsLatest && !movingByHand {
                    scroll.scrollTo("latest", anchor: .bottom)
                }
            }
            .onChange(of: visiblePosts.last?.id) { _, _ in
                // A group of new replies can change geometry before SwiftUI
                // reports an updated content offset. Follow the conversation
                // until an actual drag or a link to an earlier reply.
                guard let latest = visiblePosts.last else { return }
                let previous = visiblePosts.dropLast().last
                if latest.delegation == nil
                    && (latest.role == .user || latest.role == .local
                        || (previous?.role == .user && previous?.delegation == nil))
                {
                    followsLatest = true
                }
                if followsLatest && !movingByHand {
                    withAnimation(reduced ? nil : .snappy) { scroll.scrollTo("latest", anchor: .bottom) }
                }
            }
            .onChange(of: visiblePosts.last?.text) { _, _ in
                if followsLatest && !movingByHand && visiblePosts.last?.role == .bot {
                    scroll.scrollTo("latest", anchor: .bottom)
                }
            }
            .onChange(of: startAt, initial: true) { _, message in
                if let message {
                    followsLatest = message == visiblePosts.last?.id
                    scroll.scrollTo(message, anchor: .center)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !nearBottom {
                    Button {
                        followsLatest = true
                        withAnimation(reduced ? nil : .snappy) { scroll.scrollTo("latest", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44).glassEffect(
                            .regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain).padding(12).accessibilityLabel("Jump to latest")
                }
            }
        }
        .sensoryFeedback(.success, trigger: app.running(room.id)) { wasRunning, isRunning in
            haptics && wasRunning && !isRunning && room.posts.last?.role == .bot
                && room.posts.last?.status == .done
        }
        .sheet(item: $page) { PageViewer(chat: room.id, route: $0, thread: thread) }
        .sheet(item: $scheduled) { RoutineSheet(route: $0, thread: thread) }
        .sheet(item: $selection) { message in
            TextSelectionSheet(value: message.text, insert: insert)
        }
        .fileExporter(
            isPresented: .hasValue($export),
            document: export.map(ReplyTextFile.init),
            contentType: .plainText, defaultFilename: export?.title ?? "Message"
        ) { result in
            if case .failure = result { problem = "Couldn’t save the text. Choose another location." }
        }
        .problem($problem)
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let destination = SiteReference(url) else { return .discarded }
                link = destination
                return .handled
            }
        )
        .sheet(item: $source) { SavedSource(item: $0, roomID: room.id, thread: thread) }
        .sheet(
            item: $link,
            onDismiss: {
                if let pending = reading {
                    reading = nil
                    read(pending)
                }
            }
        ) { destination in
            NavigationStack {
                ScrollView {
                    VStack(spacing: 12) {
                        Image(systemName: "globe").font(.largeTitle)
                        Text(verbatim: destination.host).font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(verbatim: destination.url.absoluteString)
                            .font(.footnote.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            .background(.quaternary, in: .rect(cornerRadius: 16))
                    }
                    .padding()
                }
                .safeAreaInset(edge: .bottom) {
                    VStack {
                        Button {
                            link = nil
                            openURL(destination.url)
                        } label: {
                            Label("Open in browser", systemImage: "arrow.up.right").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent)
                        if WebDestination.allows(destination.url) {
                            Button("Read in Open Bot") {
                                reading = destination.url
                                link = nil
                            }
                        }
                        Button("Keep chatting", role: .cancel) { link = nil }
                    }
                    .controlSize(.large)
                    .padding(.horizontal).padding(.bottom, 8)
                    .background(.background)
                }
                .navigationTitle("Review link").navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .modifier(MemoPresentation(player: memo))
        .onChange(of: voiceActive) { _, active in
            if active {
                memo.clear()
                player.stop()
            }
        }
        .onChange(of: room.posts.count) { _, _ in
            if let id = memo.id, room.post(id)?.showsMemo != true { memo.clear() }
        }
        .onDisappear { player.stop() }
    }

    private func showsTime(_ post: Post, after previous: Post?) -> Bool {
        guard let previous else { return true }
        return post.date.timeIntervalSince(previous.date) > 900
            || !Calendar.current.isDate(post.date, inSameDayAs: previous.date)
    }

    private func stamp(_ date: Date) -> String {
        let day =
            Calendar.current.isDateInToday(date)
            ? "Today"
            : Calendar.current.isDateInYesterday(date)
                ? "Yesterday" : date.formatted(date: .abbreviated, time: .omitted)
        return day + " " + date.formatted(date: .omitted, time: .shortened)
    }

    private func row(_ post: Post, citations: [WebSource]) -> some View {
        let outgoing = post.role == .user
        return HStack(alignment: .bottom, spacing: 0) {
            if outgoing { Spacer(minLength: typeSize.isAccessibilitySize ? 16 : 78) }
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 8) {
                if outgoing, let run = post.routine {
                    Button {
                        scheduled = RoutineRoute(id: run.routineID, room: room.id)
                    } label: {
                        Label(run.name, systemImage: "clock.arrow.circlepath").lineLimit(1)
                            .font(.footnote.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.quaternary, in: .capsule)
                    }.buttonStyle(.plain).accessibilityIdentifier("routine.receipt")
                }
                if let stamp = post.delegation {
                    BotMessageLink(chat: room.id, post: post, stamp: stamp, navigate: navigate)
                } else if room.isGroup, let name = post.authorName {
                    HStack(spacing: 6) {
                        if let author = app.room(post.author) {
                            Portrait(room: author, size: 22).accessibilityHidden(true)
                        }
                        Text(verbatim: name).font(.footnote.weight(.semibold))
                    }.padding(.leading, 8)
                }
                if let quote = room.post(post.quote) {
                    HStack {
                        Capsule().fill(.tertiary).frame(width: 3)
                        Text(quote.text).lineLimit(2).font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxHeight: 45).padding(.horizontal, 4)
                }
                if let details = post.phoneData {
                    PhoneDataCard(text: details, update: nil)
                }
                ForEach(post.attachments.compactMap(room.document)) { file in
                    Button {
                        show(file)
                    } label: {
                        AttachmentChip(file: file)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .modifier(TranscriptCard())
                    }.buttonStyle(.plain)
                        .contextMenu { menu(post) }
                }
                if let options = post.meeting {
                    MeetingCard(room: room.id, post: post.id, options: options)
                } else if let email = post.mail, post.status == .done {
                    MailCard(room: room.id, post: post.id, draft: email)
                } else if post.showsMemo {
                    VoiceMemoCard(post: post, player: memo, stopReading: player.stop)
                        .disabled(voiceActive)
                        .contextMenu { menu(post) }
                } else if !post.text.isEmpty || post.status == .streaming {
                    bubble(post, outgoing: outgoing).contextMenu { menu(post) }
                }
                if let files = post.sharedExcerpts, post.delegation != nil {
                    ForEach(Array(files.enumerated()), id: \.offset) { index, item in
                        BotFileCard(file: item, index: index)
                    }
                }
                if !citations.isEmpty {
                    SourceCards(sources: citations) { source = $0 }.contextMenu { menu(post) }
                }
                if let saved = room.savedPages.first(where: { $0.origin == post.id }) {
                    PageCard(page: saved) { page = PageRoute(page: saved) }
                }
                if !outgoing, post.status == .done, !post.text.isEmpty, post.meeting == nil, post.mail == nil {
                    ReplyCards(post: post, preview: { link = SiteReference($0) }, save: { export = $0 })
                }
                if post.status == .interrupted && post.text != "Stopped" {
                    Text("Stopped").font(.caption).foregroundStyle(.secondary).padding(.leading, 8)
                }
                if post.status == .failed || (post.status == .interrupted && post.delegation != nil) {
                    Button(post.delegation == nil ? "Try again" : "Review again") { retry(post) }
                        .font(.subheadline.weight(.medium)).padding(.leading, 8)
                }
                if let reaction = post.reaction {
                    Button(reaction) { app.react(reaction, to: post.id, in: room.id) }
                        .buttonStyle(.plain).padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                if let summary = summaries[post.id] {
                    ThreadLink(summary: summary) { openThread(post.id) }
                }
                if player.speaking == post.id {
                    Button {
                        player.stop()
                    } label: {
                        Label("Stop reading", systemImage: "stop.circle.fill")
                    }
                    .font(.caption.weight(.medium))
                }
            }
            if !outgoing { Spacer(minLength: typeSize.isAccessibilitySize ? 12 : 34) }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func bubble(_ post: Post, outgoing: Bool) -> some View {
        let dark = colorScheme == .dark
        let incoming = Color(white: dark ? 0.14 : 0.945)
        let background = outgoing ? Color(white: dark ? 0.96 : 0.055) : incoming
        let foreground = outgoing ? (dark ? Color.black : Color.white) : Color.primary
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Group {
            if post.text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking").font(.subheadline)
                }
            } else if post.role == .bot && post.status == .done, let layout = ReplyLayout(post.text) {
                ReplyParagraphs(layout: layout)
            } else if post.role == .bot && post.status == .done && post.text.utf8.count < 80_000,
                let rich = try? AttributedString(
                    markdown: post.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            {
                Text(rich).textSelection(.enabled)
            } else {
                Text(verbatim: post.text).textSelection(.enabled)
            }
        }
        .font(.body)
        .foregroundStyle(foreground)
        .tint(.blue)
        .lineSpacing(1)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(background, in: shape)
        .overlay {
            if contrast == .increased && !outgoing {
                shape.strokeBorder(.secondary, lineWidth: 1).allowsHitTesting(false)
            }
        }
        .contentShape(.contextMenuPreview, shape)
        .accessibilityIdentifier("message." + post.role.rawValue)
    }

    @ViewBuilder private func menu(_ post: Post) -> some View {
        ControlGroup {
            ForEach(["👍", "❤️", "😂", "😮", "👎"], id: \.self) { symbol in
                Button(symbol) { app.react(symbol, to: post.id, in: room.id) }
            }
        }
        if post.delegation == nil {
            Button {
                reply(post)
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            if thread == nil && post.canStartThread {
                Button {
                    openThread(post.id)
                } label: {
                    Label("Reply in Thread", systemImage: "bubble.left.and.bubble.right")
                }
                .accessibilityIdentifier("message.thread")
            }
            if !room.isGroup, !room.hidden, post.canAskAnotherBot {
                Button {
                    consult(.message(post.id))
                } label: {
                    Label("Ask another bot", systemImage: "at")
                }
            }
        } else if post.role == .bot, post.status == .done,
            let peer = post.delegation?.peer(of: room.id)
        {
            Button {
                consult(.followUp(post.id))
            } label: {
                Label("Follow up with \(peer.name)", systemImage: "arrowshape.turn.up.left")
            }
        }
        if !post.text.isEmpty {
            Button {
                selection = post
            } label: {
                Label("Select Text", systemImage: "selection.pin.in.out")
            }
            Button {
                UIPasteboard.general.string = post.text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            if !post.privateCommand, post.status == .done {
                let saved = room.savedPages.first(where: { $0.origin == post.id })
                Button {
                    page = PageRoute(page: saved, origin: post)
                } label: {
                    Label(saved == nil ? "Save as page" : "Open page", systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("message.savePage")
            }
            ShareLink(item: post.text) { Label("Share", systemImage: "square.and.arrow.up") }
            Button {
                export = ReplyContents(post)
            } label: {
                Label("Save as Text", systemImage: "square.and.arrow.down")
            }
            if post.canMakeMemo, !voiceActive {
                Button {
                    do {
                        if memo.id == post.id { memo.clear() }
                        try app.showMemo(!post.showsMemo, for: post.id, in: room.id)
                    } catch { problem = error.localizedDescription }
                } label: {
                    Label(post.showsMemo ? "Show as text" : "Create voice memo", systemImage: "waveform")
                }.accessibilityIdentifier("message.memo")
            }
            Button {
                memo.clear()
                player.speak(post, language: app.state.region.language)
            } label: {
                Label(player.speaking == post.id ? "Stop reading" : "Read aloud", systemImage: "speaker.wave.2")
            }.disabled(voiceActive)
        }
        if post.role == .bot && post.status != .streaming {
            Button {
                retry(post)
            } label: {
                Label(post.delegation == nil ? "Try again" : "Review again", systemImage: "arrow.clockwise")
            }
        }
    }
}

struct TranscriptCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .background {
                shape
                    .fill(Color(uiColor: scheme == .dark ? .secondarySystemBackground : .systemBackground))
                    .shadow(color: .black.opacity(0.045), radius: 4, y: 2)
                    .overlay {
                        shape.strokeBorder(
                            Color.primary.opacity(contrast == .increased ? 0.55 : scheme == .dark ? 0.17 : 0.09),
                            lineWidth: 1)
                    }
            }
            .contentShape(shape)
    }
}

private struct TextSelectionSheet: View {
    @State private var selection: TextSelection?
    @Environment(\.dismiss) private var dismiss
    let value: String
    let insert: (String) -> Void

    private var chosen: String {
        if let selection, case .selection(let range) = selection.indices, !range.isEmpty {
            return String(value[range])
        }
        return value
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: .constant(value), selection: $selection).padding(12)
                .navigationTitle("Select Text").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add to Chat") {
                            insert(chosen)
                            dismiss()
                        }
                    }
                }
        }
    }
}
