import SwiftUI

struct OpenRouterAuthorization: View {
    @Binding var key: String
    @State private var browser: BrowserLogin?
    @State private var waiting: Task<Void, Never>?
    @State private var confirm = false
    @State private var problem: String?
    @State private var connected = false

    var body: some View {
        if connected && !key.isEmpty {
            Label("OpenRouter authorized", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        }
        Button {
            confirm = true
        } label: {
            Label(
                waiting == nil ? "Sign in with OpenRouter" : "Waiting for OpenRouter…",
                systemImage: "person.badge.key")
        }
        .disabled(!key.isEmpty || waiting != nil)
        .accessibilityIdentifier("provider.openrouter.login")
        .confirmationDialog("Connect OpenRouter?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Continue to OpenRouter", action: start)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "OpenRouter can issue an API key for this iPhone. Review the spending limit and expiry on its consent page. If you approve, choose a model and Save to keep the key in Keychain."
            )
        }
        .sheet(item: $browser) { item in
            AuthenticationBrowser(url: item.url, closed: cancel)
                .interactiveDismissDisabled().ignoresSafeArea()
        }
        .onDisappear { cancel() }
        .onChange(of: key) { _, new in
            if new.isEmpty { connected = false }
        }
        .problem($problem)
        if waiting != nil {
            Button("Cancel sign-in", role: .cancel, action: cancel)
        }
        Link("Manage keys on OpenRouter", destination: URL(string: "https://openrouter.ai/settings/keys")!)
            .font(.footnote)
    }

    private func start() {
        guard key.isEmpty && waiting == nil else { return }
        do {
            let login = try EmbeddedProxy().beginOpenRouter()
            browser = login
            waiting = Task {
                do {
                    let issued = try await OpenRouterSignIn().wait(login)
                    try Task.checkCancellation()
                    guard browser?.id == login.id else { return }
                    if key.isEmpty {
                        key = issued
                        connected = true
                    }
                } catch {
                    guard !Task.isCancelled, browser?.id == login.id else { return }
                    problem = error.localizedDescription
                }
                browser = nil
                waiting = nil
            }
        } catch { problem = error.localizedDescription }
    }

    private func cancel() {
        waiting?.cancel()
        waiting = nil
        if let active = browser { EmbeddedProxy().cancel(active) }
        browser = nil
    }
}
