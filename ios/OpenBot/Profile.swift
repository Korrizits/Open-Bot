import SwiftUI
import WebKit

struct Profile: View {
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var profile: Room
    @State private var problem: String?
    @State private var resetting = false
    @State private var deleting = false
    @State private var duplicate: Room?
    let creating: Bool
    let thread: UUID?
    let navigate: (UUID?) -> Void

    init(
        _ profile: Room, creating: Bool = false, thread: UUID? = nil,
        navigate: @escaping (UUID?) -> Void = { _ in }
    ) {
        _profile = State(initialValue: profile)
        self.creating = creating
        self.thread = thread
        self.navigate = navigate
    }

    private var title: String {
        if creating { return profile.isGroup ? "New group chat" : "New Bot" }
        return profile.isGroup ? "Chat details" : "Bot details"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        Portrait(room: profile, size: 82)
                            .animation(.snappy, value: profile.avatar)
                        TextField(profile.isGroup ? "Group name" : "Bot name", text: $profile.name)
                            .multilineTextAlignment(.center).font(.title2.weight(.semibold))
                            .submitLabel(.done)
                            .accessibilityIdentifier("profile.name")
                        if !profile.isGroup { choices }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .padding(.vertical, 4)
                }
                if profile.isGroup { memberSection } else { modelSection }
                if !profile.isGroup {
                    Section {
                        TextField(
                            "For example, research and fact-checking",
                            text: Binding(
                                get: { profile.specialty ?? "" }, set: { profile.specialty = $0 })
                        )
                        .accessibilityIdentifier("profile.role")
                    } header: {
                        Text("Role on the team")
                    } footer: {
                        Text(
                            "Other bots can see this role and ask for help. Keep private details in Instructions."
                        )
                    }
                }
                Section("Instructions") {
                    TextField(
                        "Give \(profile.name.trimmed.isEmpty ? "this bot" : profile.name) a role or goal",
                        text: $profile.instructions, axis: .vertical
                    )
                    .lineLimit(3...12).accessibilityIdentifier("profile.instructions")
                }
                if !creating, let current = app.room(profile.id) {
                    ReplyAlerts(room: current.id)
                    Section {
                        NavigationLink {
                            BotLibrary(id: current.id, thread: thread)
                        } label: {
                            Label("Library", systemImage: "books.vertical")
                        }
                        if !profile.isGroup {
                            NavigationLink {
                                MemoryList(id: current.id)
                            } label: {
                                Label("Memory", systemImage: "brain").badge(current.memories.count)
                            }
                            NavigationLink {
                                Skills(id: current.id)
                            } label: {
                                Label("Skills", systemImage: "sparkles").badge(current.skills.count)
                            }
                        }
                        NavigationLink {
                            Routines(id: current.id, thread: thread)
                        } label: {
                            Label(
                                "Routines", systemImage: "clock.arrow.trianglehead.2.counterclockwise.rotate.90"
                            )
                            .badge(current.routines.count)
                        }
                        NavigationLink {
                            FileList(id: current.id)
                        } label: {
                            Label("Files", systemImage: "folder").badge(current.documents.count)
                        }
                    }
                    if !profile.isGroup {
                        Section {
                            if app.state.primaryID == current.id {
                                Label("Primary Bot", systemImage: "checkmark.circle")
                            } else {
                                Button("Make primary") {
                                    do { try app.change { $0.primaryID = current.id } } catch {
                                        problem = error.localizedDescription
                                    }
                                }
                            }
                            Button("Duplicate Bot") {
                                do { duplicate = try app.state.duplicate(current.id) } catch {
                                    problem = error.localizedDescription
                                }
                            }
                        }
                    }
                    Section {
                        ShareLink("Export chat text", item: current.exportText())
                        Button("Reset conversation", role: .destructive) { resetting = true }
                        Button(profile.isGroup ? "Delete group chat" : "Delete Bot", role: .destructive) {
                            deleting = true
                        }
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creating ? "Create" : "Save") {
                        do {
                            try app.saveProfile(profile, creating: creating)
                            dismiss()
                            if creating { navigate(profile.id) }
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(profile.name.trimmed.isEmpty || (profile.isGroup && profile.members.count < 2))
                    .accessibilityIdentifier("profile.save")
                }
            }
            .sheet(item: $duplicate) { copy in
                Profile(copy, creating: true) { id in
                    dismiss()
                    navigate(id)
                }
            }
            .confirmationDialog("Reset this conversation?", isPresented: $resetting, titleVisibility: .visible)
            {
                Button("Reset conversation", role: .destructive) {
                    do {
                        try app.reset(profile.id)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }
            } message: {
                Text(
                    "Messages and the current draft will be removed. Your bot’s memory, pages, files, routines and settings stay on this iPhone."
                )
            }
            .confirmationDialog("Delete \(profile.name)?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete permanently", role: .destructive) {
                    do {
                        let schedules = app.room(profile.id)?.routines ?? []
                        try app.erase(profile.id)
                        schedules.forEach(RoutineScheduler.cancel)
                        let id = profile.id
                        Task {
                            let stored = await WKWebsiteDataStore.allDataStoreIdentifiers
                            if stored.contains(id) { try? await WKWebsiteDataStore.remove(forIdentifier: id) }
                        }
                        dismiss()
                        navigate(nil)
                    } catch { problem = error.localizedDescription }
                }
            } message: {
                Text(
                    "This permanently removes the conversation, memories, routines, files and saved website data from this iPhone."
                )
            }
            .problem($problem)
        }
    }

    private var choices: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Tone.allCases, id: \.self) { tone in
                    Button {
                        profile.avatar.tone = tone
                    } label: {
                        Circle().fill(tone.color).frame(width: 27, height: 27)
                            .overlay {
                                if profile.avatar.tone == tone {
                                    Image(systemName: "checkmark").font(.caption.bold())
                                        .foregroundStyle(
                                            tone == .ink ? Color(uiColor: .systemBackground) : .white)
                                }
                            }
                            .frame(maxWidth: 40, minHeight: 42)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tone.rawValue.capitalized)
                    .accessibilityAddTraits(profile.avatar.tone == tone ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                ForEach(AvatarShape.allCases, id: \.self) { shape in
                    Button {
                        profile.avatar.shape = shape
                    } label: {
                        BotFace(avatar: Avatar(tone: profile.avatar.tone, shape: shape), size: 28, tilt: 0)
                            .frame(maxWidth: 41, minHeight: 42)
                            .background(
                                profile.avatar.shape == shape ? Color.primary.opacity(0.1) : .clear,
                                in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(shape.rawValue.capitalized)
                    .accessibilityAddTraits(profile.avatar.shape == shape ? .isSelected : [])
                }
            }
        }
    }

    private var memberSection: some View {
        Section {
            ForEach(app.state.bots) { bot in
                Button {
                    if profile.members.contains(bot.id) {
                        profile.members.removeAll { $0 == bot.id }
                    } else {
                        profile.members.append(bot.id)
                    }
                } label: {
                    HStack {
                        Portrait(room: bot, size: 33)
                        VStack(alignment: .leading) {
                            Text(bot.name).foregroundStyle(.primary)
                            Text(app.state.model(bot.modelID)?.host ?? (bot.localModel ?? .automatic).name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if profile.members.contains(bot.id) { Image(systemName: "checkmark") }
                    }
                }
                .disabled(profile.members.count >= 6 && !profile.members.contains(bot.id))
            }
        } header: {
            Text("Members · \(profile.members.count) of 6")
        } footer: {
            Text(
                "Choose two to six bots. Each member can see the conversation and earlier replies. Private memories stay in individual chats."
            )
        }
    }

    private var modelSection: some View {
        Section {
            Picker("Model", selection: $profile.selection) { ModelOptions() }
                .accessibilityIdentifier("profile.model")
            NavigationLink("Manage models") { ModelList() }.accessibilityIdentifier("profile.models")
        } footer: {
            if let model = app.state.model(profile.modelID) {
                Text("Review each send to \(model.host) before it leaves your phone.")
            } else {
                Text((profile.localModel ?? .automatic).detail)
            }
        }
        .onChange(of: app.room(profile.id)?.selection) { _, selected in
            // Manage models can commit an assignment while this editor is
            // open. Preserve all other unsaved profile fields on return.
            if !creating, let selected { profile.selection = selected }
        }
        .onChange(of: app.state.importedModels) { _, available in
            if case .local(.imported(let file)) = profile.selection, !available.contains(file) {
                profile.selection = .local(.qwen)
            }
        }
        .onChange(of: app.state.models.map(\.id)) { _, ids in
            if let id = profile.modelID, !ids.contains(id) { profile.modelID = nil }
        }
    }
}
