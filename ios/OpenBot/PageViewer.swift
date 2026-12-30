import CoreText
import SwiftUI
import UniformTypeIdentifiers

// Render text locally. No network requests, external markup or web renderer.
private struct PageFile: FileDocument, Identifiable {
    static let markdown = UTType(filenameExtension: "md") ?? .plainText
    static var readableContentTypes: [UTType] { [.pdf, markdown] }
    let id = UUID()
    let bytes: Data
    let type: UTType

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        type = configuration.contentType
        bytes = data
    }

    @MainActor init(_ revision: PageRevision, pdf: Bool) throws {
        type = pdf ? .pdf : Self.markdown
        if !pdf {
            bytes = Data(revision.markdown.utf8)
            return
        }
        let body = NSMutableAttributedString(
            string: revision.title + "\n\n",
            attributes: [
                .font: UIFont.boldSystemFont(ofSize: 23), .foregroundColor: UIColor.black,
            ])
        body.append(
            NSAttributedString(
                string: PageTypeset.printText(revision.readingText),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black,
                ]))
        let sheet = CGRect(x: 0, y: 0, width: 612, height: 792)
        let frame = CGPath(rect: sheet.insetBy(dx: 50, dy: 54), transform: nil)
        let setter = CTFramesetterCreateWithAttributedString(body)
        var start = 0
        var count = 0
        let output = UIGraphicsPDFRenderer(bounds: sheet).pdfData { renderer in
            while start < body.length && count < 200 {
                let content = CTFramesetterCreateFrame(setter, CFRangeMake(start, 0), frame, nil)
                let visible = CTFrameGetVisibleStringRange(content)
                guard visible.length > 0 else { break }
                renderer.beginPage()
                let context = renderer.cgContext
                context.saveGState()
                context.textMatrix = .identity
                context.translateBy(x: 0, y: sheet.height)
                context.scaleBy(x: 1, y: -1)
                CTFrameDraw(content, context)
                context.restoreGState()
                count += 1
                NSString(string: String(count)).draw(
                    at: CGPoint(x: 50, y: sheet.height - 40),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray,
                    ])
                start += visible.length
            }
        }
        guard start == body.length, !output.isEmpty else {
            throw BotError("This page is too large for PDF. Export Markdown to keep the full text.")
        }
        bytes = output
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct PageViewer: View {
    let chat: UUID
    let thread: UUID?
    let route: PageRoute
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var page: BotPage?
    @State private var editing: Bool
    @State private var name: String
    @State private var text: String
    @State private var problem: String?
    @State private var discard = false
    @State private var excerpt = ""
    @State private var attaching = false
    @State private var attached = false
    @State private var selected: PageRevision?
    @State private var export: PageFile?
    @State private var exporting = false

    init(chat: UUID, route: PageRoute, thread: UUID? = nil) {
        self.thread = thread
        self.chat = chat
        self.route = route
        _page = State(initialValue: route.page)
        _editing = State(initialValue: route.page == nil)
        _name = State(
            initialValue: route.page?.current.title ?? route.origin.map { BotPage.title(from: $0.text) } ?? "")
        _text = State(initialValue: route.page?.current.text ?? route.origin?.text ?? "")
    }

    private var dirty: Bool {
        guard editing else { return false }
        return name != (page?.current.title ?? "") || text != (page?.current.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Group {
                if editing { editor } else if let page { reader(page) }
            }
            .navigationTitle(editing ? page == nil ? "New page" : "Edit page" : "Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editing ? "Cancel" : "Done") {
                        if dirty { discard = true } else { cancel() }
                    }.accessibilityIdentifier("page.close")
                }
                if editing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .disabled(name.trimmed.isEmpty || text.trimmed.isEmpty || text.count > 64_000)
                            .accessibilityIdentifier("page.save")
                    }
                } else if let page {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit", systemImage: "pencil") { editing = true }.accessibilityIdentifier(
                            "page.edit")
                    }
                    ToolbarItem(placement: .primaryAction) { actions(page) }
                }
            }
            .confirmationDialog("Discard edits?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: cancel)
            }
            .sheet(item: $selected) { revision in prior(revision) }
            .sheet(isPresented: $attaching, onDismiss: { if attached { dismiss() } }) {
                if let page { attachForm(page) }
            }
            .fileExporter(
                isPresented: $exporting, document: export,
                contentType: export?.type ?? .plainText, defaultFilename: page?.current.fileName
            ) { result in
                export = nil
                if case .failure = result { problem = "Couldn’t save the file. Choose a different location." }
            }
            .problem($problem)
        }
        .interactiveDismissDisabled(dirty)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Page title", text: $name, axis: .vertical)
                .font(.title2.bold()).lineLimit(1...2).accessibilityIdentifier("page.name")
            Divider()
            TextEditor(text: $text).font(.body)
                .accessibilityLabel("Page text").accessibilityIdentifier("page.body")
            HStack {
                Label("Only on this iPhone", systemImage: "lock")
                Spacer()
                Text("\(text.count) / 64,000")
            }.font(.caption).foregroundStyle(.secondary)
        }.padding().scrollDismissesKeyboard(.interactively)
    }

    private func reader(_ item: BotPage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Label(
                    "Private  ·  " + item.current.date.formatted(date: .abbreviated, time: .shortened),
                    systemImage: "lock"
                ).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: item.current.title).font(.largeTitle.weight(.bold))
                    .accessibilityIdentifier("page.title")
                PageBody(text: item.current.readingText, chat: chat, thread: thread)
            }
            .padding(.horizontal, 23).padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                excerpt = String(item.current.text.prefix(4000))
                attaching = true
            } label: {
                Label("Add to chat", systemImage: "bubble.left.and.text.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .accessibilityIdentifier("page.attach")
            .controlSize(.large).buttonStyle(.borderedProminent).padding(.horizontal).padding(.vertical, 7)
        }
    }

    private func actions(_ page: BotPage) -> some View {
        Menu {
            ShareLink(item: page.current.markdown) { Label("Share text", systemImage: "square.and.arrow.up") }
            Button("Export PDF", systemImage: "doc.richtext") { export(page.current, pdf: true) }
            Button("Export Markdown", systemImage: "doc.text") { export(page.current, pdf: false) }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = page.current.text }
            if !page.history.isEmpty {
                Menu("Version history", systemImage: "clock.arrow.circlepath") {
                    ForEach(page.history) { revision in
                        Button(revision.date.formatted() + " · " + revision.title) { selected = revision }
                    }
                }
            }
        } label: {
            Label("Page actions", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("page.actions")
    }

    private func attachForm(_ page: BotPage) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $excerpt).frame(minHeight: 260)
                    Text("\(excerpt.count) / 4,000").font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Review excerpt")
                } footer: {
                    Text(
                        "Add an editable excerpt as a file. The first 4,000 characters are selected for long pages. You can review your draft before sending."
                    )
                }
            }
            .navigationTitle("Add to chat").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { attaching = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Attach") {
                        do {
                            try app.attachPage(page, excerpt: excerpt, to: chat, thread: thread)
                            attached = true
                            attaching = false
                        } catch {
                            attaching = false
                            problem = error.localizedDescription
                        }
                    }.disabled(excerpt.trimmed.isEmpty || excerpt.count > 4000)
                        .accessibilityIdentifier("page.confirmAttach")
                }
            }
        }
    }

    private func prior(_ revision: PageRevision) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(revision.date.formatted()).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: revision.title).font(.title.bold())
                    PageBody(text: revision.readingText, chat: chat, thread: thread)
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle("Earlier version").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { selected = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use this version") {
                        name = revision.title
                        text = revision.text
                        editing = true
                        selected = nil
                    }
                }
            }
        }
    }

    private func cancel() {
        guard editing, let page else {
            dismiss()
            return
        }
        name = page.current.title
        text = page.current.text
        editing = false
    }

    private func save() {
        do {
            let created: BotPage
            if var previous = page {
                try previous.replace(title: name, text: text, expected: previous.current.id)
                created = previous
            } else {
                created = try BotPage(title: name, text: text, origin: route.origin?.id)
            }
            try app.savePage(created, room: chat, expected: page?.current.id)
            guard let saved = app.room(chat)?.savedPages.first(where: { $0.id == created.id }) else {
                throw BotError("Couldn’t reopen this page.")
            }
            page = saved
            name = saved.current.title
            text = saved.current.text
            editing = false
        } catch { problem = error.localizedDescription }
    }

    private func export(_ item: PageRevision, pdf: Bool) {
        do {
            export = try PageFile(item, pdf: pdf)
            exporting = true
        } catch { problem = error.localizedDescription }
    }
}
