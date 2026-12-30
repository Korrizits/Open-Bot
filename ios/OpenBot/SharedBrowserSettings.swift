import SwiftUI
import WebKit

struct SharedBrowserSettings: View {
    @Environment(Workshop.self) private var app
    @State private var invitation: Room?
    @State private var showingData = false
    @State private var clearing = false
    @State private var busy = false
    @State private var problem: String?

    private var profile: SharedBrowser? { app.state.sharedBrowser }
    private var bots: [Room] { app.state.visible.filter { !$0.isGroup } }

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Save website previews",
                    isOn: Binding(
                        get: { app.state.allowsSourceThumbnails },
                        set: { enabled in
                            do { try app.change { $0.saveSourceThumbnails = enabled } } catch {
                                problem = error.localizedDescription
                            }
                        })
                )
                .accessibilityIdentifier("browser.previews")
            } header: {
                Text("Source cards")
            } footer: {
                Text(
                    "Keep small images from public pages a bot reads in a new private session. Turning this off removes saved images. It keeps the text and links."
                )
            }
            Section {
                ForEach(bots) { bot in
                    Toggle(
                        isOn: Binding(
                            get: { profile?.members.contains(bot.id) == true },
                            set: { enabled in
                                if enabled { invitation = bot } else { setAccess(false, for: bot.id) }
                            })
                    ) {
                        HStack(spacing: 12) {
                            Portrait(room: bot, size: 34)
                            Text(verbatim: bot.name).lineLimit(1)
                        }
                    }.accessibilityIdentifier("browser.member." + bot.name)
                }
                if bots.isEmpty {
                    Text("Create a bot or unhide a chat first.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Bots with access")
            } footer: {
                Text(
                    "Choose a bot, then turn on Use shared browser for a browsing session. The shared browser starts empty. It keeps its own signed-in websites on this iPhone. A delegated task requires access for both bots."
                )
            }
            if let profile {
                Section {
                    Button {
                        showingData = true
                    } label: {
                        Label("Website data", systemImage: "externaldrive")
                    }.accessibilityIdentifier("shared.data")
                    Button(role: .destructive) {
                        clearing = true
                    } label: {
                        Label("Clear shared website data", systemImage: "trash")
                    }.accessibilityIdentifier("shared.clear")
                } footer: {
                    Text(
                        "Removing a bot stops future access. Clear the shared data to sign all participating bots out of these sites. Safari, personal browser sessions and saved excerpts are separate."
                    )
                }
                .sheet(isPresented: $showingData) {
                    let store = WKWebsiteDataStore(forIdentifier: profile.id)
                    WebsiteData(presented: $showingData, store: store, shared: true) { site in
                        do {
                            try app.change { $0.forgetTabs(profile: profile.id, site: site.id) }
                            await site.remove(from: store)
                        } catch { problem = error.localizedDescription }
                    }
                }
                .confirmationDialog(
                    "Sign out of shared websites for all bots?", isPresented: $clearing,
                    titleVisibility: .visible
                ) {
                    Button("Clear shared website data", role: .destructive) {
                        do {
                            try app.change { $0.forgetTabs(profile: profile.id) }
                        } catch {
                            problem = error.localizedDescription
                            return
                        }
                        busy = true
                        Task {
                            let store = WKWebsiteDataStore(forIdentifier: profile.id)
                            await store.removeData(
                                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
                            busy = false
                            showingData = true
                        }
                    }
                } message: {
                    Text("This removes the shared browser’s saved tabs, cookies, cache and local storage.")
                }
            }
        }
        .navigationTitle("Browser")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .confirmationDialog(
            "Allow \(invitation?.name ?? "this bot") to use shared websites?",
            isPresented: .hasValue($invitation), titleVisibility: .visible, presenting: invitation
        ) { person in
            Button("Allow shared browsing") { setAccess(true, for: person.id) }
        } message: { _ in
            Text(
                "This bot can open saved tabs and read pages with the same sign-ins as other selected bots when you use the shared browser. Review excerpts before sending them to a model."
            )
        }
        .problem($problem)
    }

    private func setAccess(_ enabled: Bool, for id: UUID) {
        do { try app.change { try $0.setSharedBrowserAccess(enabled, for: id) } } catch {
            problem = error.localizedDescription
        }
    }
}
