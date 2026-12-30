import SwiftUI

struct WebsiteDraftEditor: View {
    let browser: ResearchBrowser
    let field: WebDraftField
    let bot: Room
    let finish: () -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.scenePhase) private var scene
    @State private var instruction = ""
    @State private var text = ""
    @State private var problem: String?
    @State private var review: String?
    @State private var task: Task<Void, Never>?
    @State private var filling = false
    @FocusState private var editing: Bool

    private var host: String { field.document.url.host(percentEncoded: true) ?? "the website" }
    private var model: LocalModel { bot.localModel ?? .automatic }
    private var available: Bool {
        scene == .active && field.document == browser.currentDocument && !browser.controlled
            && app.room(bot.id) != nil
    }
    private var checked: String? { try? field.draft.check(text) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Website", value: host)
                LabeledContent("Field", value: field.label)
            } footer: {
                Text(
                    "Only the text you approve goes into this blank field. Websites can see or save text as soon as it appears."
                )
            }
            Section {
                TextField("What should the draft say?", text: $instruction, axis: .vertical)
                    .lineLimit(2...4).focused($editing).accessibilityIdentifier("web.writer.goal")
                if let task, !filling {
                    HStack {
                        ProgressView("Writing on iPhone…")
                        Spacer()
                        Button("Stop") { task.cancel() }
                    }
                } else {
                    Button {
                        generate()
                    } label: {
                        Label("Write with \(bot.name)", systemImage: "pencil.and.sparkles")
                    }.disabled(
                        !available || app.running(bot.id) || instruction.trimmed.isEmpty
                            || instruction.count > 1_200 || !text.isEmpty
                    )
                    .accessibilityIdentifier("web.writer.generate")
                }
            } footer: {
                Text("\(model.name) uses only these instructions on this iPhone. Or write your own text below.")
            }
            Section {
                TextEditor(text: $text).focused($editing)
                    .frame(minHeight: field.draft.multiline ? 120 : 64)
                    .accessibilityLabel("Draft text for website").accessibilityIdentifier("web.writer.text")
                    .disabled(task != nil)
                HStack {
                    Text("\(text.utf16.count) / \(field.draft.limit)").font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { text = "" }.buttonStyle(.borderless).disabled(task != nil || text.isEmpty)
                }
            } header: {
                Text("Review and edit")
            } footer: {
                if !available {
                    Text("Return to the page to check this field.")
                } else {
                    Text(
                        "Leave out passwords, access codes and payment information. Open Bot won’t press Send or Submit."
                    )
                }
            }
        }
        .navigationTitle("Draft for website").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button {
                editing = false
                review = checked
            } label: {
                if filling { ProgressView() } else { Text("Review for \(host)").lineLimit(2) }
            }
            .disabled(checked == nil || !available || task != nil)
            .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
            .accessibilityIdentifier("web.writer.review")
            .padding(12).frame(maxWidth: .infinity).background(.bar)
        }
        .alert("Fill “\(field.label)” on \(host)?", isPresented: .hasValue($review), presenting: review) {
            approved in
            Button("Keep editing", role: .cancel) {}
            Button("Fill field") { fill(approved) }
        } message: { approved in
            Text(verbatim: "The site can receive this text immediately.\n\n" + approved)
        }
        .onChange(of: scene) { _, phase in
            if phase != .active {
                task?.cancel()
                review = nil
            }
        }
        .onDisappear { task?.cancel() }
        .problem($problem)
    }

    private func generate() {
        guard task == nil, text.isEmpty, available, !app.running(bot.id) else { return }
        editing = false
        let goal = instruction
        task = Task {
            defer { task = nil }
            do {
                let request = try field.draft.request(goal, model: model)
                let proposal = try await app.engine.complete(request, with: nil) { _ in }
                try Task.checkCancellation()
                guard available, instruction == goal, text.isEmpty else { return }
                text = String(proposal.trimmed.prefix(4_000))
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    private func fill(_ approved: String) {
        guard task == nil, available, checked == approved else { return }
        filling = true
        task = Task {
            defer {
                task = nil
                filling = false
            }
            do {
                try await browser.fill(field, approvedText: approved)
                try Task.checkCancellation()
                finish()
            } catch is CancellationError {
            } catch { problem = "Check the website before trying again. The field may have changed." }
        }
    }
}
