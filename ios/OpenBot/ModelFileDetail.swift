import SwiftUI

struct ModelFileDetail: View {
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    let file: ImportedModel
    @State private var problem: String?
    @State private var removing = false
    @State private var testing: Task<Void, Never>?
    @State private var answer = ""
    @State private var busy = false
    @State private var stopping = false

    private var selected: ModelSelection { .local(.imported(file)) }
    private var owners: [Room] { app.state.bots.filter { $0.selection == selected } }
    private var question: String { "What is the capital of France? Give just one word." }

    var body: some View {
        List {
            Section {
                LabeledContent("Format", value: "GGUF v3")
                LabeledContent("Architecture", value: file.architecture)
                LabeledContent("Size", value: file.sizeLabel)
                LabeledContent("Parameters", value: file.parameters.formatted())
                LabeledContent("Active context", value: "4,096 tokens")
                DisclosureGroup("SHA-256") {
                    Text(verbatim: file.digest).font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            } footer: {
                Text("Runs locally. A new reply uses this copy only, even when you are online.")
            }
            Section {
                if testing == nil {
                    Button {
                        test()
                    } label: {
                        Label("Test on this iPhone", systemImage: "play.circle")
                    }.accessibilityIdentifier("model.file.test")
                } else {
                    HStack {
                        ProgressView()
                        Text(stopping ? "Stopping…" : "Testing…")
                        Spacer()
                        Button("Stop") {
                            stopping = true
                            testing?.cancel()
                        }.disabled(stopping)
                    }
                }
                if !answer.isEmpty {
                    Text(verbatim: answer).textSelection(.enabled).accessibilityIdentifier("model.file.answer")
                }
            } footer: {
                Text(
                    "Sends only “\(question)” to this local model. No saved chat, memories or provider credentials are used."
                )
            }
            Section {
                ForEach(app.state.bots) { bot in
                    Button {
                        do { try app.selectModel(selected, for: bot.id) } catch {
                            problem = error.localizedDescription
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Portrait(room: bot, size: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: bot.name)
                                Text(
                                    verbatim: app.state.model(bot.modelID)?.name
                                        ?? (bot.localModel ?? .automatic).name
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if bot.selection == selected {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(app.running(bot.id) || testing != nil)
                    .accessibilityIdentifier("model.file.assign")
                    .accessibilityValue(bot.selection == selected ? "Selected" : "Choose")
                    .accessibilityAddTraits(bot.selection == selected ? .isSelected : [])
                }
            } header: {
                Text("Use with a bot")
            } footer: {
                Text(
                    "Tap a bot to change its model. This will also apply to its on-device bot messages and browser choices."
                )
            }
            Section {
                Button("Remove local copy", role: .destructive) { removing = true }
                    .disabled(testing != nil).accessibilityIdentifier("model.file.remove")
            }
        }
        .disabled(busy)
        .navigationTitle(Text(verbatim: file.name)).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this model?", isPresented: $removing, titleVisibility: .visible) {
            Button(owners.isEmpty ? "Remove copy" : "Remove and use included Qwen", role: .destructive) {
                remove()
            }
        } message: {
            if owners.isEmpty {
                Text("Only the copy inside Open Bot will be deleted. The original stays in Files.")
            } else {
                Text(
                    "\(owners.map(\.name).joined(separator: ", ")) will use the included Qwen model. Your chats and the original file will stay in place."
                )
            }
        }
        .onDisappear { testing?.cancel() }
        .problem($problem)
    }

    private func test() {
        guard testing == nil, app.state.importedModels.contains(file) else { return }
        answer = ""
        testing = Task {
            defer {
                testing = nil
                stopping = false
            }
            let prompt = Generation(
                instructions: "Answer briefly.", messages: [.init(role: .user, text: question)],
                localModel: .imported(file))
            do {
                let reply = try await app.engine.complete(prompt, with: nil) { _ in }
                try Task.checkCancellation()
                answer = reply
            } catch is CancellationError {
                answer = ""
            } catch {
                problem = (error as? BotError)?.message ?? "This model couldn’t run on your iPhone."
            }
        }
    }

    private func remove() {
        guard !busy, testing == nil else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await app.removeImportedModel(file)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
