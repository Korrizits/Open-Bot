import SwiftUI

/// Shared by the provider setup and the credential replacement sheet.
/// It never reads, displays or copies a previously stored key.
struct CredentialEntry: View {
    let provider: PhoneProvider?
    @Binding var key: String
    @Binding var expiration: Date?
    var enabled = true
    @State private var signedIn = false
    @State private var showingCode = false

    var body: some View {
        if signedIn && !key.isEmpty {
            Label("Hugging Face authorized", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            if let expiration { LabeledContent("Expires", value: expiration.formatted()) }
            Button("Use a different credential") {
                key = ""
                expiration = nil
                signedIn = false
            }
        } else {
            SecureField("API key", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(!enabled)
                .accessibilityIdentifier("provider.key")
            if provider == .openRouter { OpenRouterAuthorization(key: $key) }
            if provider == .huggingFace {
                Button("Sign in with Hugging Face", systemImage: "person.badge.key") {
                    showingCode = true
                }
                .disabled(!key.isEmpty)
                .accessibilityIdentifier("provider.hub.login")
                .sheet(isPresented: $showingCode) {
                    HubAuthorization { grant in
                        guard key.isEmpty else { return }
                        key = grant.token
                        expiration = grant.expires
                        signedIn = true
                    }
                }
            }
        }
    }
}

private struct HubAuthorization: View {
    let accepted: (HubSignIn.Grant) -> Void
    @State private var client = ""
    @State private var challenge: HubSignIn.Challenge?
    @State private var running = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let challenge {
                    Section {
                        Text(verbatim: challenge.userCode)
                            .font(.title.monospaced().weight(.medium))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity).privacySensitive()
                        Link("Open huggingface.co", destination: challenge.verification)
                        LabeledContent(
                            "Code expires", value: challenge.deadline.formatted(date: .omitted, time: .standard)
                        )
                    } header: {
                        Text("Enter this code on Hugging Face")
                    } footer: {
                        Text(
                            "Check that the app is yours and only approve inference access. Come back here when you’re done. Don’t share this code."
                        )
                    }
                    HStack {
                        ProgressView()
                        Text("Waiting for approval").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        TextField("Public client ID", text: $client)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(running)
                            .accessibilityIdentifier("hub.client")
                        Link(
                            "OAuth app setup",
                            destination: URL(string: "https://huggingface.co/docs/hub/en/oauth")!)
                    } header: {
                        Text("Your Hugging Face app")
                    } footer: {
                        Text(
                            "Use a public OAuth app you control with device codes enabled and the inference-api scope. Keep the client secret private. You can also cancel and enter an inference token instead."
                        )
                    }
                    Section {
                        Button("Request code") {
                            problem = nil
                            running = true
                        }
                        .disabled(!HubSignIn.validClient(client))
                        .accessibilityIdentifier("hub.request")
                    } footer: {
                        Text(
                            "Open Bot asks huggingface.co for a code. No chat is sent. A successful sign-in can use your inference credits. Save the connection to keep its token in Keychain."
                        )
                    }
                    .disabled(running)
                    if running { ProgressView("Requesting code") }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Hugging Face").navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        running = false
                        dismiss()
                    }
                    .accessibilityIdentifier("hub.cancel")
                }
            }
            .task(id: running) {
                guard running else { return }
                do {
                    let api = HubSignIn()
                    let issued = try await api.start(client: client)
                    try Task.checkCancellation()
                    guard running else { return }
                    challenge = issued
                    let grant = try await api.wait(issued)
                    try Task.checkCancellation()
                    guard running else { return }
                    accepted(grant)
                    dismiss()
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = (error as? BotError)?.message ?? "Sign-in could not finish. Request another code."
                    challenge = nil
                    running = false
                }
            }
            .onDisappear {
                running = false
                challenge = nil
            }
        }
    }
}

struct ReplaceCredential: View {
    let connection: Connection
    let saved: (Connection) -> Void
    @State private var key = ""
    @State private var expiration: Date?
    @State private var issue: String?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Connection", value: connection.name)
                    LabeledContent("Destination", value: connection.host)
                    Text(verbatim: connection.base).font(.footnote.monospaced()).foregroundStyle(.secondary)
                }
                Section {
                    CredentialEntry(provider: connection.provider, key: $key, expiration: $expiration)
                } header: {
                    Text("New credential")
                } footer: {
                    Text(
                        "Save replaces the key for every bot using this connection. No chat is sent. The old credential is removed from this iPhone. It stays valid with the provider until you revoke it there."
                    )
                }
            }
            .navigationTitle(connection.hasKey ? "Replace credential" : "Add a key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("credential.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            let updated = try app.replaceKey(for: connection, with: key, until: expiration)
                            saved(updated)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }
                    .accessibilityIdentifier("credential.save")
                    .disabled(key.trimmed.isEmpty)
                }
            }
            .onDisappear { key = "" }
            .problem($issue)
        }
    }
}
