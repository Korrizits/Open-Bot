import SwiftUI

struct ConnectionSettings: View {
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var original: Connection
    @State private var draft: Connection
    @State private var checking: UUID?
    @State private var result: ConnectionCheck?
    @State private var issue: String?
    @State private var confirm = false
    @State private var choosing = false
    @State private var catalogReview = false
    @State private var replacing = false
    @State private var problem: String?

    init(connection: Connection) {
        _original = State(initialValue: connection)
        _draft = State(initialValue: connection)
    }

    private var edited: Bool { original != draft }
    private var stillSaved: Bool { app.state.model(original.id) == original }
    private var users: [Room] { app.state.bots.filter { $0.modelID == original.id } }
    private var ready: Bool { checking == nil && !edited && stillSaved }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(
                        "Provider", value: original.gateway?.label ?? original.provider?.rawValue ?? "Custom")
                    LabeledContent("Format", value: original.format.rawValue)
                    Text(verbatim: original.base).font(.footnote.monospaced()).textSelection(.enabled)
                        .foregroundStyle(.secondary).accessibilityIdentifier("connection.base")
                } footer: {
                    Text(
                        "The destination and credential stay together. Create another connection to change the destination."
                    )
                }
                Section {
                    TextField("Connection name", text: $draft.name)
                        .accessibilityIdentifier("connection.name")
                    if original.gateway == .chatGPT {
                        LabeledContent("Model", value: original.model)
                        Text("Choose another plan model in Connect GPT.").font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        TextField("Model ID", text: $draft.model, axis: .vertical)
                            .font(.body.monospaced()).autocorrectionDisabled()
                            .textInputAutocapitalization(.never).accessibilityIdentifier("connection.model")
                        if original.provider?.catalog != false {
                            Button("Choose a model", systemImage: "list.bullet") {
                                catalogReview = true
                            }.accessibilityIdentifier("connection.browse")
                        }
                    }
                    if original.gateway == nil {
                        Toggle("Stream replies", isOn: $draft.streams).accessibilityIdentifier(
                            "connection.stream")
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    if !users.isEmpty {
                        if users.count == 1 {
                            Text("Changes apply to one bot. Saving makes no request.")
                        } else {
                            Text("Changes apply to \(users.count) bots. Saving makes no request.")
                        }
                    } else {
                        Text("Choose this connection in a bot’s profile to start using it.")
                    }
                }.disabled(checking != nil)
                diagnostics
                if original.gateway != .chatGPT {
                    Section {
                        if let expiration = original.keyExpiration {
                            LabeledContent(
                                expiration <= Date() ? "Expired" : "Expires", value: expiration.formatted())
                        }
                        Button(original.hasKey ? "Replace credential" : "Add a key", systemImage: "key") {
                            replacing = true
                        }
                        .disabled(!ready)
                        .accessibilityIdentifier("connection.replace")
                    } footer: {
                        Text(
                            "Keep this endpoint, model and bot assignments. Only the saved credential will change."
                        )
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Connection").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(edited ? "Cancel" : "Done") {
                        checking = nil
                        dismiss()
                    }.accessibilityIdentifier("connection.close")
                }
                if edited {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            do {
                                original = try app.configure(
                                    original, name: draft.name,
                                    model: draft.model, streaming: draft.streams)
                                draft = original
                                result = nil
                                issue = nil
                            } catch { problem = error.localizedDescription }
                        }
                        .disabled(!stillSaved || draft.name.trimmed.isEmpty || draft.model.trimmed.isEmpty)
                        .accessibilityIdentifier("connection.save")
                    }
                }
            }
            .alert("Test \(original.name)?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Send test") {
                    guard ready else { return }
                    issue = nil
                    result = nil
                    checking = UUID()
                }
            } message: {
                Text(
                    "Send “\(ConnectionCheck.instruction)” and “\(ConnectionCheck.message)” to \(original.model) at \(original.host)? The provider may charge for this request. No chat history or files are included."
                )
            }
            .alert("Load models from \(original.host)?", isPresented: $catalogReview) {
                Button("Cancel", role: .cancel) {}
                Button("Load models") { choosing = true }
            } message: {
                Text(
                    original.provider?.publicCatalog == true || !original.hasKey
                        ? "Request the model list without sending a key or any chat content."
                        : "Use the saved key to request this provider’s model list. No chat content is included."
                )
            }
            .sheet(isPresented: $replacing) {
                ReplaceCredential(connection: original) { updated in
                    original = updated
                    draft = updated
                    result = nil
                    issue = nil
                }
            }
            .sheet(isPresented: $choosing) {
                ModelBrowser(connection: original, key: "", saved: true) { draft.model = $0 }
            }
            .task(id: checking) {
                guard let run = checking else { return }
                defer { if checking == run { checking = nil } }
                do {
                    let received = try await app.checkConnection(original, approved: true)
                    guard checking == run, !Task.isCancelled else { return }
                    result = received
                } catch {
                    guard checking == run, !Task.isCancelled else { return }
                    issue = (error as? BotError)?.message ?? "The check didn’t finish. Try again."
                }
            }
            .onChange(of: scene) { _, next in
                if next == .background { checking = nil }
            }
            .problem($problem)
        }
    }

    private var diagnostics: some View {
        Section {
            if checking != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Waiting for a reply")
                    Spacer()
                    Button("Stop") { checking = nil }.buttonStyle(.borderless)
                }.accessibilityIdentifier("connection.pending")
            } else {
                if !edited && stillSaved {
                    if let result {
                        Label("Received a reply", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).accessibilityIdentifier("connection.success")
                        LabeledContent(
                            "Response time",
                            value: result.elapsed.formatted(
                                .units(
                                    allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 2)))
                        )
                    } else if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary).accessibilityIdentifier("connection.failure")
                    }
                }
                Button("Test connection", systemImage: "network") { confirm = true }
                    .disabled(!ready).accessibilityIdentifier("connection.test")
            }
        } footer: {
            if !stillSaved {
                Text("This connection changed. Close this screen and open it again.")
            } else if edited {
                Text("Save your changes before testing the connection.")
            } else {
                Text(
                    "A test sends a short request to this model. The reply isn’t saved. Stopping a request may still count toward usage."
                )
            }
        }
    }
}
