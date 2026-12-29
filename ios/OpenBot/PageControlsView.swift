import SwiftUI

struct PageControlsView: View {
    struct Request {
        let document: WebDocument
        let moves: [PageInstruction]
        let question: String?
    }

    let browser: ResearchBrowser
    let document: WebDocument
    let bot: Room
    let allowReading: Bool
    let hasDraft: Bool
    let perform: (Request) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var ask = ""
    @State private var targets = PageOutline()
    @State private var fields = [WebDraftField]()
    @State private var error: String?
    @State private var loaded = false
    @FocusState private var focused: Field?
    private enum Field { case ask, find }
    private var current: Bool { browser.currentDocument == document }
    private var plan: [PageInstruction] { PageInstruction.plan(ask) }

    private func move(_ item: PageInstruction) {
        perform(Request(document: document, moves: [item], question: nil))
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                if !current {
                    Text("The website changed. Reopen the controls on the new page.")
                        .foregroundStyle(.secondary)
                } else {
                    if allowReading { question }
                    position
                    search
                    if let error {
                        Text(error).foregroundStyle(.secondary)
                    } else if !loaded {
                        ProgressView("Reading page controls")
                    }
                    if !fields.isEmpty {
                        Section {
                            ForEach(fields) { field in
                                NavigationLink {
                                    WebsiteDraftEditor(browser: browser, field: field, bot: bot) { dismiss() }
                                } label: {
                                    Label(field.label, systemImage: "square.and.pencil")
                                }.accessibilityIdentifier("web.writer.field")
                            }
                        } header: {
                            Text("Write in a blank field")
                        } footer: {
                            Text("Review the wording and destination before filling anything.")
                        }
                    }
                    if !targets.sections.isEmpty {
                        Section("Expandable sections") {
                            ForEach(Array(targets.sections.enumerated()), id: \.offset) { index, label in
                                Button {
                                    move(.expand(label))
                                } label: {
                                    Label {
                                        Text(verbatim: label)
                                    } icon: {
                                        Image(systemName: "chevron.down.circle")
                                    }
                                }.accessibilityIdentifier("web.expand.\(index)")
                            }
                        }
                    }
                    if !targets.headings.isEmpty {
                        Section("Jump to heading") {
                            ForEach(Array(targets.headings.enumerated()), id: \.offset) { index, label in
                                Button {
                                    move(.section(label))
                                } label: {
                                    Text(verbatim: label)
                                }.accessibilityIdentifier("web.heading.\(index)")
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Page controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("web.controls.close")
                }
                if focused != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { focused = nil }
                    }
                }
            }
            .task(id: document) {
                do { targets = try await browser.outline(for: document) } catch {
                    self.error = (error as? BotError)?.message ?? "Couldn’t inspect this page."
                }
                if allowReading && error == nil {
                    fields = (try? await browser.draftFields(in: document)) ?? []
                }
                loaded = true
            }
        }
    }

    private var position: some View {
        Section {
            HStack(spacing: 6) {
                ForEach([PageInstruction.top, .up, .down, .bottom], id: \.action) { move in
                    Button {
                        self.move(move)
                    } label: {
                        Image(
                            systemName: [
                                "top": "arrow.up.to.line", "up": "chevron.up", "down": "chevron.down",
                                "bottom": "arrow.down.to.line",
                            ][move.action] ?? "arrow.down"
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.quaternary, in: .capsule)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel(move.title)
                    .accessibilityIdentifier("web.scroll." + move.action)
                }
            }
        } header: {
            Text("Move on this page")
        } footer: {
            Text("Scrolling and opening a section can load more content from the site.")
        }
    }

    private var search: some View {
        Section {
            HStack {
                TextField("Visible words or phrase", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused, equals: .find)
                    .accessibilityIdentifier("web.phrase")
                    .submitLabel(.search).onSubmit { find() }
                Button("Find") { find() }
                    .buttonStyle(.borderless)
                    .disabled(PageInstruction.visibleLabel(query) == nil)
                    .accessibilityIdentifier("web.find")
            }
        } header: {
            Text("Find text")
        }
    }

    private func find() {
        guard let label = PageInstruction.visibleLabel(query) else { return }
        move(.find(label))
    }

    private var question: some View {
        Section {
            TextField("Ask about this page", text: $ask, axis: .vertical)
                .lineLimit(2...5).focused($focused, equals: .ask).accessibilityIdentifier("web.ask.text")
            if !plan.isEmpty { PageInstructionList(moves: plan) }
            Button {
                perform(Request(document: document, moves: plan, question: ask.trimmed))
                dismiss()
            } label: {
                Label("Read with \(bot.name)", systemImage: "text.magnifyingglass")
            }
            .disabled(ask.trimmed.isEmpty || ask.count > 1_200)
            .accessibilityIdentifier("web.ask.read")
        } header: {
            Text(verbatim: document.url.host ?? "This site")
        } footer: {
            if ask.count > 1_200 {
                Text("Use up to 1,200 characters.").foregroundStyle(.red)
            } else if hasDraft {
                Text("Adds an excerpt to your existing draft. The message you started stays in place.")
            } else {
                Text(
                    "Try “Expand ‘Hours’ and summarize.” Check the question and excerpt in your draft before sending."
                )
            }
        }
    }
}

struct PageInstructionList: View {
    let moves: [PageInstruction]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(moves.enumerated()), id: \.offset) { index, move in
                HStack(alignment: .firstTextBaseline) {
                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                    Text(verbatim: move.title).multilineTextAlignment(.leading)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("web.steps")
    }
}
