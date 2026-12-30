import SwiftUI

struct Preferences: View {
    let open: (UUID?, UUID?) -> Void
    let updates: PhoneUpdates
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = AppearanceChoice.system
    @AppStorage("showActivities") private var showActivities = true
    @AppStorage("allowBackgroundDictation") private var allowBackgroundDictation = false
    @AppStorage("readSpeed") private var readSpeed = 0.5
    @AppStorage("replyHaptics") private var haptics = true
    @State private var importing = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DeviceModelStatus()
                    NavigationLink {
                        ModelList()
                    } label: {
                        Label("Models", systemImage: "cpu")
                    }
                    NavigationLink {
                        DeviceAccess()
                    } label: {
                        Label("Connected apps", systemImage: "link")
                    }.accessibilityIdentifier("settings.connected")
                    NavigationLink {
                        SharedBrowserSettings()
                    } label: {
                        Label("Browser", systemImage: "globe.americas")
                    }.accessibilityIdentifier("settings.browser")
                    Button {
                        importing = true
                    } label: {
                        Label("Import memory", systemImage: "brain")
                    }
                    .accessibilityIdentifier("settings.memory")
                    .sheet(isPresented: $importing) { ImportMemory() }
                } footer: {
                    Text(
                        "The built-in Qwen model works offline, even while Apple Intelligence is downloading. Choose a model in each bot’s profile."
                    )
                }
                if app.state.bots.count > 1 {
                    Section {
                        Toggle(
                            "Include other online models",
                            isOn: Binding(
                                get: { app.state.includeRemoteBots == true },
                                set: { value in
                                    do { try app.change { $0.includeRemoteBots = value } } catch {
                                        problem = error.localizedDescription
                                    }
                                }))
                    } header: {
                        Text("Bot messages")
                    } footer: {
                        Text(
                            "Bots can ask each other for help, then bring the answer back to your chat. By default they can use on-device models and connections already selected for the task. Turn this on to allow other connections in the send confirmation. Tell a bot “Don’t message other bots” to keep it working alone."
                        )
                    }
                }
                Section {
                    NavigationLink {
                        RegionSettings()
                    } label: {
                        Label("Language & time", systemImage: "globe")
                    }.accessibilityIdentifier("settings.region")
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Toggle("Haptics", isOn: $haptics)
                    Toggle("Live Activities", isOn: $showActivities)
                    Toggle("Continue dictation in background", isOn: $allowBackgroundDictation)
                        .disabled(!showActivities)
                    Text(
                        "When enabled, dictation you start may continue with a Live Activity for up to 56 seconds in total. Voice chat pauses when you leave."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text("Read-aloud speed")
                        Slider(value: $readSpeed, in: 0.36...0.62, step: 0.01) {
                            Text("Read-aloud speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise")
                        } maximumValueLabel: {
                            Image(systemName: "hare")
                        }
                    }
                } footer: {
                    Text(
                        "Live Activities show a timer and progress on your Lock Screen and Dynamic Island. They don’t display chat text."
                    )
                }
                if !app.state.bots.isEmpty {
                    Section {
                        Picker("Primary Bot", selection: primary) {
                            ForEach(app.state.bots) { room in Text(room.name).tag(UUID?.some(room.id)) }
                        }
                    } footer: {
                        Text("Siri and Shortcuts use this bot by default.")
                    }
                }
                let hidden = app.state.rooms.filter(\.hidden)
                if !hidden.isEmpty {
                    Section("Hidden conversations") {
                        ForEach(hidden) { room in
                            Button {
                                do {
                                    try app.change { $0.edit(room.id) { $0.hidden = false } }
                                    dismiss()
                                    open(room.id, nil)
                                } catch { problem = error.localizedDescription }
                            } label: {
                                HStack {
                                    Portrait(room: room, size: 30)
                                    Text(room.name)
                                    Spacer()
                                    Text("Unhide").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                PhoneUpdateSettings(updates: updates)
                Section("Privacy") {
                    Label("Stored on this iPhone", systemImage: "lock.iphone")
                    Text(
                        "Messages, files, memories and settings live in the app’s protected storage. Model keys stay in this iPhone’s Keychain. Open Bot has no sign-in or sync service."
                    )
                    Text(
                        "Confirm the destination before sending chat context and excerpts. You can also include resized photos for one message. A proxy can forward this data."
                    )
                }
                .font(.subheadline)
                Section {
                    Text(OfflineTool.guide).foregroundStyle(.secondary).font(.subheadline).textSelection(
                        .enabled)
                }
                Section {
                    LabeledContent(
                        "Open Bot",
                        value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    NavigationLink("Model and runtime licenses") {
                        ModelLicenses()
                    }
                } footer: {
                    Text("Independent, open-source software. Not affiliated with xAI or Apple.")
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .problem($problem)
        }
    }

    private var primary: Binding<UUID?> {
        Binding {
            app.state.primaryID
        } set: { value in
            do { try app.change { $0.primaryID = value } } catch { problem = error.localizedDescription }
        }
    }
}
