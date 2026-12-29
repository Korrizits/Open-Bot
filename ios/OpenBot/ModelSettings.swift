import SwiftUI

enum AppearanceChoice: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct ModelOptions: View {
    @Environment(Workshop.self) private var app

    var body: some View {
        let optionalReady = OfflineModelDownload.shared.ready && !OfflineModelDownload.shared.removing
        let available =
            LocalModel.builtInOptions.filter {
                $0 != .qwen15 || optionalReady || app.state.bots.contains { $0.localModel == .qwen15 }
            } + app.state.importedModels.map(LocalModel.imported)
        ForEach(available, id: \.self) { model in
            Text(model.name).tag(ModelSelection.local(model))
                .disabled(model == .qwen15 && !optionalReady)
        }
        ForEach(app.state.models) { connection in
            Text(connection.name).tag(ModelSelection.connection(connection.id))
        }
    }
}

struct ModelLicenses: View {
    var body: some View {
        List {
            ForEach(["ModelLicenses", "ProxyLicenses"], id: \.self) { resource in
                NavigationLink(resource == "ModelLicenses" ? "Qwen and llama.cpp" : "CLIProxyAPI and Go") {
                    ScrollView {
                        if let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
                            let text = try? String(contentsOf: url, encoding: .utf8)
                        {
                            Text(verbatim: text).font(.footnote).textSelection(.enabled).padding()
                        } else {
                            Text("The license file couldn’t be read.")
                        }
                    }
                }
            }
        }
        .navigationTitle("Licenses").navigationBarTitleDisplayMode(.inline)
    }
}

struct DeviceModelStatus: View {
    @Environment(\.scenePhase) private var scene
    @State private var unavailable = OnDeviceStatus.reason

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "apple.intelligence")
                .font(.title2).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 5) {
                Text("Apple Intelligence").font(.headline)
                Text(unavailable ?? "Ready on this iPhone. No API key or server required.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if unavailable == nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
        .onChange(of: scene) { _, phase in if phase == .active { unavailable = OnDeviceStatus.reason } }
    }
}

struct ModelList: View {
    @Environment(Workshop.self) private var app
    @State private var adding = false
    @State private var gpt = false
    @State private var removing: Connection?
    @State private var managing: Connection?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                DeviceModelStatus()
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "cpu").font(.title2).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Qwen 2.5").font(.headline)
                        Text("Included • 0.5B Instruct • 491 MB").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                OfflineModelRow()
                NavigationLink {
                    ModelFiles()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder").font(.title2).frame(width: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Local model files").font(.headline)
                            Text(
                                app.state.importedModels.isEmpty
                                    ? "Import from Files • GGUF"
                                    : "\(app.state.importedModels.count) on this iPhone"
                            )
                            .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }.accessibilityIdentifier("models.files")
            } header: {
                Text("On this iPhone")
            } footer: {
                Text(LocalModel.automatic.detail)
            }
            Section {
                Button {
                    gpt = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.horizontal.circle").font(.title2).frame(width: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connect GPT").font(.headline)
                            Text("ChatGPT plan or OpenAI API key").font(.subheadline).foregroundStyle(
                                .secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("models.gpt")
                NavigationLink {
                    ProviderDirectory()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").font(.title2).frame(
                            width: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connect a provider").font(.headline)
                            Text("Grok, Claude, Gemini and more").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .accessibilityIdentifier("models.providers")
            } header: {
                Text("CLIProxyAPI on this iPhone")
            } footer: {
                Text(
                    "Requests are prepared locally. Hosted models need internet and a provider account. No separate proxy or computer is needed."
                )
            }
            Section {
                ForEach(app.state.models) { model in
                    HStack(spacing: 12) {
                        Button {
                            managing = model
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(model.name).font(.headline)
                                    Text(model.model).font(.subheadline)
                                    Text(model.gateway?.label ?? model.host).font(.footnote).foregroundStyle(
                                        .secondary)
                                }.multilineTextAlignment(.leading)
                                Spacer()
                                if model.hasKey {
                                    Image(systemName: "key.fill").font(.caption).foregroundStyle(.secondary)
                                        .accessibilityLabel("Key saved")
                                }
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }.contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("models.manage")
                        Button(role: .destructive) {
                            removing = model
                        } label: {
                            Label("Remove \(model.name)", systemImage: "trash").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    adding = true
                } label: {
                    Label("Connect a custom model", systemImage: "plus")
                }
                .accessibilityIdentifier("models.add")
            } header: {
                Text("Direct connections")
            } footer: {
                Text(
                    "Tap a connection to edit or test it. Choose it in a bot’s profile to use it. You’ll review each send."
                )
            }
        }
        .navigationTitle("Models")
        .sheet(isPresented: $adding) { NewConnection() }
        .sheet(isPresented: $gpt) { GPTSetup() }
        .sheet(item: $managing) { ConnectionSettings(connection: $0) }
        .confirmationDialog(
            "Remove \(removing?.name ?? "connection")?", isPresented: .hasValue($removing),
            titleVisibility: .visible, presenting: removing
        ) { model in
            Button("Remove model and key", role: .destructive) {
                do { try app.removeModel(model.id) } catch { problem = error.localizedDescription }
            }
        } message: { _ in
            Text("Bots using this model will return to on-device chat. Any active replies from it will stop.")
        }
        .problem($problem)
    }
}

struct NewConnection: View {
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var connection = Connection.presets[0]
    @State private var preset = 0
    @State private var key = ""
    @State private var problem: String?
    @State private var reviewList = false
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Preset", selection: $preset) {
                        ForEach(Connection.presets.indices, id: \.self) { index in
                            Text(Connection.presets[index].name).tag(index)
                        }
                    }
                    .accessibilityIdentifier("model.preset")
                    .onChange(of: preset) { _, next in
                        key = ""
                        connection = Connection.presets[next]
                    }
                    TextField("Connection name", text: $connection.name)
                        .accessibilityLabel("Connection name")
                        .accessibilityIdentifier("model.name")
                    Picker("API format", selection: $connection.format) {
                        ForEach(WireFormat.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .onChange(of: connection.format) { _, _ in key = "" }
                }
                Section {
                    TextField("API base URL", text: $connection.base, axis: .vertical)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("model.base")
                        .onChange(of: connection.base) { _, _ in key = "" }
                    TextField("Model ID", text: $connection.model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("model.id")
                    SecureField("API key, if required", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button {
                        reviewList = true
                    } label: {
                        Label("Browse models", systemImage: "list.bullet")
                    }
                    .disabled(connection.base.trimmed.isEmpty)
                    .accessibilityIdentifier("model.browse")
                    .confirmationDialog(
                        "Fetch model IDs from \(connection.host)?", isPresented: $reviewList,
                        titleVisibility: .visible
                    ) {
                        Button("Fetch models") { choosing = true }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "This sends the API key you entered. The request contains no chat or file contents."
                        )
                    }
                    Toggle("Stream replies", isOn: $connection.streams)
                } footer: {
                    Text(
                        "Choose a model or enter its ID. Keys are saved in this iPhone’s Keychain. Changing the endpoint clears the key field."
                    )
                }
                Section {
                    Label("Built-in CLIProxyAPI", systemImage: "iphone")
                    if !connection.base.trimmed.isEmpty {
                        Label("Direct to \(connection.host)", systemImage: "network")
                    }
                } footer: {
                    if Connection.presets[preset] == Connection.externalProxy {
                        Text(
                            "127.0.0.1 means this iPhone. For a proxy on a Mac or PC, enter its trusted HTTPS address ending in /v1. A proxy is optional. Saving makes no request."
                        )
                    } else {
                        Text(
                            "Enter your provider’s HTTPS base URL. The built-in library prepares requests on this iPhone. Saving makes no request. Your provider may charge for use."
                        )
                    }
                }
            }
            .navigationTitle("Connect a model").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $choosing) {
                ModelBrowser(connection: connection, key: key) { model in
                    connection.model = model
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            _ = try app.addModel(connection, key: key)
                            key = ""
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(
                        connection.name.trimmed.isEmpty || connection.model.trimmed.isEmpty
                            || connection.base.trimmed.isEmpty)
                }
            }
            .problem($problem)
        }
    }
}

struct ModelBrowser: View {
    let connection: Connection
    let key: String
    var saved = false
    let select: (String) -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var identifiers: [String]?
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Group {
                if let problem {
                    ContentUnavailableView {
                        Label("Models unavailable", systemImage: "network.slash")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try again") { attempt += 1 }
                        Button("Enter ID manually") { dismiss() }
                    }
                } else if let identifiers {
                    let shown = identifiers.filter {
                        search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                    }
                    List(shown, id: \.self) { id in
                        Button {
                            select(id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(verbatim: id).foregroundStyle(.primary)
                                Spacer()
                                if id == connection.model { Image(systemName: "checkmark") }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("catalog.item")
                    }
                    .overlay { if shown.isEmpty { ContentUnavailableView.search(text: search) } }
                    .searchable(text: $search, prompt: "Find a model")
                } else {
                    ProgressView("Loading models from \(connection.host)…")
                }
            }
            .navigationTitle("Choose a model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
            .task(id: attempt) {
                problem = nil
                do {
                    if saved {
                        identifiers = try await app.catalog(for: connection)
                    } else {
                        identifiers = try await DirectSession().models(connection, key: key)
                    }
                } catch {
                    if !Task.isCancelled { problem = error.localizedDescription }
                }
            }
        }
    }
}

extension Binding where Value == Bool {
    static func hasValue<Item: Sendable>(_ selection: Binding<Item?>) -> Binding<Bool> {
        Binding<Bool>(get: { selection.wrappedValue != nil }, set: { if !$0 { selection.wrappedValue = nil } })
    }
}

extension View {
    func problem(_ message: Binding<String?>) -> some View {
        alert("Open Bot", isPresented: .hasValue(message), presenting: message.wrappedValue) { _ in
            Button("OK", role: .cancel) {}
        } message: {
            Text($0)
        }
    }
}
