import SwiftUI

extension PhoneProvider {
    // Model families and console names are often easier to remember than
    // the API vendor. These aliases stay on-device and never select a route.
    fileprivate var relatedNames: String {
        switch self {
        case .openAI: "GPT o1 o3 o4"
        case .anthropic: "Claude Opus Sonnet Haiku"
        case .gemini: "Google AI Studio Gemma"
        case .vertex: "Google Cloud Gemini"
        case .kimi, .kimiChina: "Moonshot"
        case .kimiCode, .kimiCodeChina: "Moonshot code"
        case .meta: "Llama"
        case .mistral: "Codestral Mixtral"
        case .aws: "AWS"
        case .azure: "Microsoft"
        case .xai: "Grok"
        case .grok: "xAI"
        case .ollama: "Cloud models"
        case .huggingFace: "HF Inference Providers"
        case .perplexity: "Orchestrator"
        case .zAI, .zhipu: "GLM Zhipu"
        case .qwen: "DashScope Model Studio Singapore"
        case .qwenUS: "DashScope Model Studio US"
        case .qwenChina: "DashScope Model Studio China"
        case .qwenWorkspace:
            "Bailian DashScope Model Studio Tokyo Singapore Virginia Beijing Hong Kong Frankfurt"
        case .nebius: "Studio"
        case .vercel: "Gateway"
        default: ""
        }
    }
}

struct ProviderDirectory: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var visible: [PhoneProvider] {
        PhoneProvider.allCases.filter {
            provider in
            let searchable = [
                provider.rawValue, provider.base, provider.format.rawValue, provider.relatedNames,
            ].joined(separator: " ")
            return query.split(whereSeparator: \.isWhitespace).allSatisfy {
                searchable.localizedStandardContains(String($0))
            }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(visible) { provider in
                    NavigationLink {
                        PhoneConnectionEditor(provider: provider) { dismiss() }
                    } label: {
                        HStack(spacing: 13) {
                            Text(String(provider.rawValue.prefix(1))).font(.headline)
                                .frame(width: 34, height: 34)
                                .background(.quaternary, in: .rect(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(provider.rawValue).font(.headline)
                                Text(provider.connection().host).font(.footnote).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 2)
                    }.accessibilityIdentifier("provider." + provider.rawValue)
                }
            } footer: {
                Text(
                    "CLIProxyAPI runs inside Open Bot. This iPhone connects directly to your chosen provider. Each connection uses its own Keychain item."
                )
            }
        }
        .overlay { if visible.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Provider, model family or API format")
        .navigationTitle("Providers").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PhoneConnectionEditor: View {
    let provider: PhoneProvider
    let finish: () -> Void
    @Environment(Workshop.self) private var app
    @State private var key = ""
    @State private var expiration: Date?
    @State private var name = ""
    @State private var location = ""
    @State private var qwenRegion = QwenRegion.singapore
    @State private var model = ""
    @State private var bot: UUID?
    @State private var streaming = true
    @State private var choosing = false
    @State private var review = false
    @State private var test = false
    @State private var checking = false
    @State private var verified = false
    @State private var problem: String?
    @State private var checkTask: Task<Void, Never>?

    private var connection: Connection {
        let scope = provider == .qwenWorkspace ? qwenRegion.location(workspace: location) : location
        var route = provider.connection(name: name, model: model, streams: streaming, location: scope)
        route.keyExpiration = expiration
        return route
    }
    private var ready: Bool {
        !key.trimmed.isEmpty && !model.trimmed.isEmpty && !checking
            && provider.endpoint(location: connection.location) != nil
    }

    var body: some View {
        Form {
            Section {
                if provider == .qwenWorkspace {
                    Picker("Region", selection: $qwenRegion) {
                        ForEach(QwenRegion.allCases, id: \.self) { choice in
                            Text(choice.name).tag(choice)
                        }
                    }
                    .disabled(!key.isEmpty).accessibilityIdentifier("provider.region")
                }
                if let label = provider.locationLabel {
                    TextField(label, text: $location).autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(!key.isEmpty).accessibilityIdentifier("provider.location")
                }
                if provider.endpoint(location: connection.location) != nil {
                    LabeledContent("Endpoint", value: connection.host)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Endpoint").accessibilityValue(connection.host)
                        .accessibilityIdentifier("provider.endpoint")
                } else {
                    Text(
                        provider == .cloudflare
                            ? "Enter the 32-character account ID from your Cloudflare dashboard."
                            : "Enter the name only, without a URL or path."
                    ).foregroundStyle(.secondary)
                }
                LabeledContent("API", value: provider.format.rawValue)
                CredentialEntry(
                    provider: provider, key: $key, expiration: $expiration,
                    enabled: provider.endpoint(location: connection.location) != nil)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The credential is saved on this iPhone and sent only to \(connection.host).")
                    switch provider {
                    case .kimiCode, .kimiCodeChina:
                        Text(
                            "Use a personal Kimi Code Console key for interactive requests. Enter the exact model ID from Kimi Code."
                        )
                    case .qwenWorkspace:
                        Text(
                            "Enter the workspace ID from Model Studio. Use a key for that workspace and region."
                        )
                    case .qwen, .qwenChina, .qwenUS:
                        Text(
                            "Use a key issued for this region. For a dedicated endpoint, choose Alibaba Qwen Workspace."
                        )
                    case .vercel:
                        Text(
                            "Use an AI Gateway key and a language model ID. Vercel routes your request to its model providers."
                        )
                    case .cloudflare:
                        Text(
                            "Use a Workers AI API token for this account. Include the full model ID, such as @cf/…"
                        )
                    case .perplexityAgent:
                        Text(
                            "This connects to Perplexity’s hosted Agent API. Its models and tools run with Perplexity."
                        )
                    case .perplexity:
                        Text("Uses Perplexity’s Orchestrator API for chat completions.")
                    case .aws:
                        Text("Use a Bedrock API key for the selected AWS region.")
                    default: EmptyView()
                    }
                }
            }
            Section {
                TextField(provider == .azure ? "Deployment name" : "Model ID", text: $model)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never).accessibilityIdentifier("provider.model")
                if provider.catalog {
                    Button("Browse models", systemImage: "list.bullet") {
                        if provider.publicCatalog { choosing = true } else { review = true }
                    }
                    .disabled(!provider.publicCatalog && key.trimmed.isEmpty)
                    .accessibilityIdentifier("provider.browse")
                }
                Toggle("Stream replies", isOn: $streaming)
                TextField("Connection name", text: $name).accessibilityIdentifier("provider.name")
                Picker("Use for", selection: $bot) {
                    Text("Choose later").tag(UUID?.none)
                    ForEach(app.state.bots.filter { !$0.hidden }) { room in
                        Text(room.name).tag(Optional(room.id))
                    }
                }
            } footer: {
                Text(
                    provider.publicCatalog
                        ? "Browse the public catalog without a key. You’ll need a key to test or save a model."
                        : provider.catalog
                            ? "Select a model or enter an ID from your provider."
                            : "Enter the exact model ID from your provider’s console.")
            }
            Section {
                if checking {
                    ProgressView("Checking connection…")
                } else if verified {
                    Label("Model responded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Test connection", systemImage: "network") { test = true }
                        .disabled(!ready).accessibilityIdentifier("provider.test")
                }
            } footer: {
                Text("Testing sends one short example. No chat, file or saved memory is included.")
            }
        }
        .disabled(checking)
        .navigationTitle(provider.rawValue).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do {
                        _ = try app.addModel(connection, key: key, assignTo: bot)
                        key = ""
                        finish()
                    } catch { problem = error.localizedDescription }
                }.disabled(!ready || name.trimmed.isEmpty).accessibilityIdentifier("provider.save")
            }
        }
        .onAppear {
            if name.isEmpty { name = provider.rawValue }
            if location.isEmpty { location = provider.locationDefault }
        }
        .onChange(of: location) { _, _ in verified = false }
        .onChange(of: qwenRegion) { _, _ in verified = false }
        .onDisappear { checkTask?.cancel() }
        .onChange(of: key) { _, _ in verified = false }
        .onChange(of: model) { _, _ in verified = false }
        .onChange(of: streaming) { _, _ in verified = false }
        .confirmationDialog(
            "Request model IDs from \(connection.host)?", isPresented: $review, titleVisibility: .visible
        ) {
            Button("Fetch models") { choosing = true }
        } message: {
            Text("This sends the API key you entered, without any chat messages.")
        }
        .confirmationDialog("Test \(provider.rawValue)?", isPresented: $test, titleVisibility: .visible) {
            Button("Send test") { runTest() }
        } message: {
            Text(
                "Send “\(ConnectionCheck.instruction)” and “\(ConnectionCheck.message)” to \(model) at \(connection.host)? Provider charges may apply."
            )
        }
        .sheet(isPresented: $choosing) {
            ModelBrowser(connection: connection, key: key) { value in model = value }
        }
        .problem($problem)
    }

    private func runTest() {
        guard ready else { return }
        checking = true
        let choice = connection
        checkTask = Task {
            defer { checking = false }
            do {
                let sample = ConnectionCheck.request
                let answer = try await DirectSession().complete(choice, key: key, generation: sample) { _ in }
                try Task.checkCancellation()
                verified = !answer.trimmed.isEmpty
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
