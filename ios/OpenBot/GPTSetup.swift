import SafariServices
import SwiftUI

// Safari owns the account selection and consent UI. The app sees only OpenAI's
// verified loopback callback. It never asks for a password or browser cookies.
private struct AuthenticationBrowser: UIViewControllerRepresentable {
    let url: URL
    let closed: () -> Void

    final class Delegate: NSObject, SFSafariViewControllerDelegate {
        let closed: () -> Void
        init(_ closed: @escaping () -> Void) { self.closed = closed }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { closed() }
    }

    func makeCoordinator() -> Delegate { Delegate(closed) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        let browser = SFSafariViewController(url: url, configuration: configuration)
        browser.delegate = context.coordinator
        browser.dismissButtonStyle = .cancel
        return browser
    }
    func updateUIViewController(_ browser: SFSafariViewController, context: Context) {}
}

struct GPTSetup: View {
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    private let service = ChatGPTAccounts.shared
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var route = EmbeddedGateway.chatGPT
    @State private var accounts: [ChatGPTAccount] = []
    @State private var browser: BrowserLogin?
    @State private var operation: Task<Void, Never>?
    @State private var status: String?
    @State private var welcome = false
    @State private var removing: ChatGPTAccount?
    @State private var problem: String?
    @State private var account: ChatGPTAccount?
    @State private var options: [AccountModel] = []
    @State private var selected = ""
    @State private var name = ""
    @State private var key = ""
    @State private var assign: UUID?
    @State private var browsing = false
    @State private var reviewList = false

    private var connection: Connection {
        .embedded(route, model: selected, name: name, account: route == .chatGPT ? account?.id : nil)
    }

    private var ready: Bool {
        guard !name.trimmed.isEmpty, !selected.trimmed.isEmpty, status == nil else { return false }
        if route == .openAIKey { return !key.trimmed.isEmpty }
        return account?.connected == true && options.contains { $0.id == selected }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Access", selection: $route) {
                        Text("ChatGPT plan").tag(EmbeddedGateway.chatGPT)
                        Text("API key").tag(EmbeddedGateway.openAIKey)
                    }
                    .pickerStyle(.segmented)
                    .disabled(status != nil)
                    .onChange(of: route) { _, _ in
                        clearModel()
                        key = ""
                    }
                } footer: {
                    Text(
                        "CLIProxyAPI runs inside Open Bot. Approved requests go directly to api.openai.com. Choose Qwen in Models for offline chat."
                    )
                }
                if route == .chatGPT { plan } else { apiKey }
                if let status {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(status).font(.subheadline)
                    }
                }
                if route == .openAIKey || !options.isEmpty { model }
            }
            .navigationTitle("Connect GPT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        stop()
                        dismiss()
                    }
                    .disabled(status != nil && browser == nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!ready).accessibilityIdentifier("gpt.save")
                }
            }
            .task { await refreshAccounts() }
            .sheet(item: $browser) { value in
                AuthenticationBrowser(url: value.url) { stop() }
                    .ignoresSafeArea()
                    .interactiveDismissDisabled()
            }
            .sheet(isPresented: $browsing) {
                ModelBrowser(connection: connection, key: key) { id in
                    selected = id
                    suggestName(id)
                }
            }
            .alert("You’re using your ChatGPT plan", isPresented: $welcome) {
                Button("Got it") { if let account { browse(account) } }
            } message: {
                Text(
                    "Eligible requests in Open Bot use your ChatGPT plan or credits. You can manage usage in ChatGPT settings."
                )
            }
            .confirmationDialog(
                "Disconnect this account?", isPresented: .hasValue($removing),
                titleVisibility: .visible, presenting: removing
            ) { record in
                if record.connected {
                    Button("Sign out", role: .destructive) { disconnect(record, forget: false) }
                }
                Button("Forget account", role: .destructive) { disconnect(record, forget: true) }
            } message: { _ in
                Text(
                    "Active replies will stop and bots using this account will return to on-device chat. Forgetting also removes the local registration. Your conversations stay on the phone."
                )
            }
            .problem($problem)
        }
        .interactiveDismissDisabled(status != nil)
    }

    @ViewBuilder private var plan: some View {
        Section {
            ForEach(accounts) { item in
                HStack {
                    Button {
                        if item.connected { browse(item) } else { signIn(item.id) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: item.label).lineLimit(2).foregroundStyle(.primary)
                            Text(item.connected ? "Choose a model" : "Continue with ChatGPT")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if item.id == account?.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    Menu {
                        if item.connected {
                            Button("Reconnect") { signIn(item.id) }
                        }
                        Button("Disconnect", role: .destructive) { removing = item }
                    } label: {
                        Label("Account actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless)
                }
            }
            Button {
                signIn(nil)
            } label: {
                Text("Continue with ChatGPT").fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.primary, in: Capsule())
                    .foregroundStyle(Color(uiColor: .systemBackground))
            }
            .buttonStyle(.plain).accessibilityIdentifier("gpt.signin")
            .listRowInsets(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
            Link("Manage usage", destination: Self.usage)
        } header: {
            Text(accounts.isEmpty ? "Use your ChatGPT plan" : "ChatGPT accounts")
        } footer: {
            Text(
                accounts.isEmpty
                    ? "Sign in with OpenAI in Safari. Eligible models use your ChatGPT plan or credits. Open Bot can’t see your ChatGPT history."
                    : "Choose a saved account above to reuse it. Continue with ChatGPT adds another account or workspace."
            )
        }
        .disabled(status != nil)
    }

    private var apiKey: some View {
        Section {
            SecureField("OpenAI API key", text: $key)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("gpt.key")
            TextField("Model ID", text: $selected)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("gpt.id")
            Button("Browse models") { reviewList = true }
                .disabled(key.trimmed.isEmpty)
                .confirmationDialog(
                    "Request model IDs from OpenAI?", isPresented: $reviewList,
                    titleVisibility: .visible
                ) {
                    Button("Fetch models") { browsing = true }
                } message: {
                    Text("Only your API key will be used. Your chats stay here.")
                }
        } header: {
            Text("OpenAI API")
        } footer: {
            Text(
                "API use is billed separately from a ChatGPT subscription. The key is stored only in this iPhone’s Keychain."
            )
        }
    }

    private var model: some View {
        Section {
            if route == .chatGPT {
                Picker("Model", selection: $selected) {
                    ForEach(options) { option in Text(verbatim: option.name).tag(option.id) }
                }
                .onChange(of: selected) { _, slug in
                    if let choice = options.first(where: { $0.id == slug }) { suggestName(choice.name) }
                }
            }
            TextField("Connection name", text: $name)
                .accessibilityIdentifier("gpt.name")
            Picker("Use with", selection: $assign) {
                Text("Choose later").tag(UUID?.none)
                ForEach(app.state.bots) { bot in Text(bot.name).tag(UUID?.some(bot.id)) }
            }
            Button("Save connection") { save() }.disabled(!ready)
        } header: {
            Text("Connection")
        } footer: {
            Text(
                "You’ll review each message before it leaves the phone. You can switch models at the top of a chat."
            )
        }
    }

    private func clearModel() {
        account = nil
        options = []
        name = ""
        selected = ""
    }

    private func suggestName(_ raw: String) {
        let base = String(raw.prefix(52))
        var suggestion = base
        var count = 2
        while app.state.models.contains(where: { $0.name.key == suggestion.key }) {
            suggestion = base + " \(count)"
            count += 1
        }
        name = suggestion
    }

    private func save() {
        guard ready else { return }
        do {
            try app.addModel(connection, key: route == .chatGPT ? "" : key, assignTo: assign)
            key = ""
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private func refreshAccounts() async {
        do { accounts = try await service.accounts() } catch { problem = error.localizedDescription }
    }

    private func stop() {
        operation?.cancel()
        if let active = browser { Task { await service.cancel(active) } }
        browser = nil
    }

    private func signIn(_ selectedID: UUID?) {
        guard status == nil else { return }
        clearModel()
        status = "Waiting for OpenAI…"
        operation = Task {
            do {
                let start = try await service.begin(selectedID)
                browser = start
                let result = try await service.finish(start)
                browser = nil
                await refreshAccounts()
                status = nil
                account = result.account
                if result.showWelcome { welcome = true } else { browse(result.account) }
            } catch {
                browser = nil
                status = nil
                await refreshAccounts()
                if !Task.isCancelled && !(error is CancellationError) { problem = error.localizedDescription }
            }
        }
    }

    private func browse(_ choice: ChatGPTAccount) {
        guard status == nil else { return }
        clearModel()
        account = choice
        status = "Loading your models…"
        operation = Task {
            defer { status = nil }
            do {
                options = try await service.models(choice.id)
                try Task.checkCancellation()
                if let first = options.first {
                    selected = first.id
                    suggestName(first.name)
                }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func disconnect(_ record: ChatGPTAccount, forget: Bool) {
        guard status == nil else { return }
        status = "Disconnecting…"
        operation = Task {
            defer { status = nil }
            do {
                try app.disconnectAccount(record.id)
                let revoked = try await service.signOut(record.id, forget: forget)
                if account?.id == record.id { clearModel() }
                await refreshAccounts()
                if !revoked {
                    problem =
                        "Signed out on this phone. OpenAI didn’t confirm revocation. Disconnect Open Bot in ChatGPT settings to finish."
                }
            } catch { problem = error.localizedDescription }
        }
    }
}
