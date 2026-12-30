import SwiftUI

@MainActor @Observable final class PhoneUpdates {
    static let enabledKey = "automaticPhoneUpdateChecks"
    private static let lastKey = "phoneUpdateAttempt"
    private static let versionKey = "phoneUpdateVersion"
    private static let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    private(set) var available: PhoneRelease?
    private(set) var checking = false
    private(set) var status: String?

    init() {
        if let version = UserDefaults.standard.string(forKey: Self.versionKey) {
            available = try? PhoneRelease.newer(version, installed: Self.installed)
        }
    }

    func check(manual: Bool = false) async {
        let preferences = UserDefaults.standard
        let now = Date()
        guard !checking,
            manual
                || PhoneRelease.due(
                    enabled: preferences.bool(forKey: Self.enabledKey),
                    last: preferences.object(forKey: Self.lastKey) as? Date, now: now)
        else { return }
        checking = true
        status = nil
        defer { checking = false }
        do {
            let result = try await PhoneRelease.check(installed: Self.installed)
            try Task.checkCancellation()
            available = result
            preferences.set(result?.version, forKey: Self.versionKey)
            if result == nil { status = "Open Bot is up to date." }
        } catch {
            guard !Task.isCancelled else { return }
            status = "Couldn’t check GitHub. Try again later."
        }
        preferences.set(now, forKey: Self.lastKey)
    }
}

struct PhoneUpdateSettings: View {
    let updates: PhoneUpdates
    @AppStorage(PhoneUpdates.enabledKey) private var automatic = false

    var body: some View {
        Section {
            Toggle("Check automatically", isOn: $automatic)
            Button {
                Task { await updates.check(manual: true) }
            } label: {
                HStack {
                    Label("Check for updates", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if updates.checking { ProgressView() }
                }
            }
            .disabled(updates.checking)
            .accessibilityIdentifier("settings.checkUpdates")
            if let status = updates.status {
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
            if let release = updates.available {
                Link("Open Bot \(release.version) on GitHub", destination: release.page)
                Text(
                    "Download the iPhone IPA and sign it with the same account and app identifier. Install over your existing copy to keep your chats. Don’t delete Open Bot."
                )
                .font(.subheadline)
            }
        } header: {
            Text("App updates")
        } footer: {
            Text(
                "Automatic checks contact GitHub when Open Bot becomes active, at most once a day. No chat data is sent. Sideloaded updates still need signing and installation."
            )
        }
    }
}

struct PhoneUpdateBanner: View {
    let release: PhoneRelease
    @AppStorage("dismissedPhoneVersion") private var dismissed = ""

    var body: some View {
        if dismissed != release.version {
            HStack {
                Link(destination: release.page) {
                    Label("Open Bot \(release.version) available", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Dismiss update", systemImage: "xmark") { dismissed = release.version }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
    }
}
