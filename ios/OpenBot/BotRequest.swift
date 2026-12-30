import SwiftUI

struct BotRequest: View {
    let chat: UUID
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DelegationDraft
    @State private var sent = false
    @State private var review: DelegationReview?
    @State private var rewrite: Task<Void, Never>?
    @State private var previous: String?
    @State private var problem: String?
    @FocusState private var editing: Bool

    init(_ request: DelegationDraft, in chat: UUID) {
        self.chat = chat
        _draft = State(initialValue: request)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let bot = app.room(draft.recipient), !bot.hidden, !bot.isGroup {
                    editor(bot)
                        .navigationTitle(draft.isRetry ? "Ask again" : "Message a bot")
                    reviewButton
                } else if draft.recipientLocked {
                    ContentUnavailableView("Conversation unavailable", systemImage: "bubble.left")
                } else {
                    BotRecipientList(sender: draft.sender) { draft.recipient = $0 }
                        .navigationTitle("Choose a bot")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("bot.cancel")
                }
            }
            .navigationDestination(isPresented: .hasValue($review)) {
                if let review {
                    BotRequestReview(review: review, chat: chat) { dismiss() }
                }
            }
            .problem($problem)
        }
        .onDisappear { cancelRewrite() }
    }

    private func editor(_ bot: Room) -> some View {
        Form {
            Section {
                BotRoute(sender: draft.sender, recipient: BotIdentity(bot))
                    .listRowBackground(Color.clear)
                if !draft.recipientLocked {
                    Button {
                        editing = false
                        draft.recipient = nil
                    } label: {
                        LabeledContent("Change recipient") {
                            Text(app.state.model(bot.modelID)?.host ?? (bot.localModel ?? .automatic).name)
                                .lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                    }
                    .disabled(rewrite != nil)
                    .accessibilityIdentifier("bot.change")
                }
            }
            Section {
                TextField("What should \(draft.sender.name) ask?", text: $draft.text, axis: .vertical)
                    .lineLimit(3...10).focused($editing)
                    .disabled(rewrite != nil)
                    .accessibilityIdentifier("bot.request")
                writingTools
            } header: {
                Text("Message from \(draft.sender.name)")
            } footer: {
                Text("Edit what to share. Rewriting uses only this text and the bot names on your iPhone.")
            }
            BotMaterialSections(material: draft.material)
            let skills = bot.skills.filter(\.enabled)
            if !bot.memories.isEmpty || !skills.isEmpty {
                Section {
                    if !skills.isEmpty {
                        Menu {
                            ForEach(skills) { skill in
                                Button(skill.name) { draft.text = skill.name + " · " + draft.text }
                            }
                        } label: {
                            let matched = bot.matchingSkills(draft.skillRequest).map(\.name)
                            LabeledContent("Use a skill") {
                                Text(matched.isEmpty ? "Choose" : matched.joined(separator: ", "))
                                    .lineLimit(2)
                            }
                        }.accessibilityIdentifier("bot.skills")
                    }
                    if !bot.memories.isEmpty {
                        Button {
                            draft.includeMemories.toggle()
                        } label: {
                            HStack {
                                Text("Include \(bot.name)’s memories").foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: draft.includeMemories ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(
                                        draft.includeMemories ? Color.accentColor : Color.secondary
                                    )
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(draft.includeMemories ? "Included" : "Excluded")
                        .accessibilityIdentifier("bot.memory")
                    }
                } header: {
                    Text("Context for \(bot.name)")
                } footer: {
                    Text(
                        "Matching skills and any memories you include appear in the review. They can influence the answer in both chats."
                    )
                }
                .disabled(rewrite != nil)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var reviewButton: some View {
        HStack(spacing: 12) {
            Button {
                editing = false
                do { review = try app.state.review(draft) } catch { problem = error.localizedDescription }
            } label: {
                Label("Review message", systemImage: "doc.text.magnifyingglass").labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("bot.review")
            Button {
                guard !sent else { return }
                editing = false
                do {
                    let request = try app.state.review(draft)
                    try app.sendDelegation(request, approved: true)
                    sent = true
                    ActivityHub.shared.followReply(app, room: chat)
                    dismiss()
                } catch { problem = error.localizedDescription }
            } label: {
                Label("Send", systemImage: "arrow.up.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("bot.sendDirect")
        }
        .controlSize(.large)
        .disabled(sent || rewrite != nil || draft.text.trimmed.isEmpty)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.regularMaterial)
    }

    @ViewBuilder private var writingTools: some View {
        if rewrite != nil {
            Button(action: cancelRewrite) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Rewriting on iPhone")
                    Spacer()
                    Image(systemName: "stop.circle.fill")
                }
            }.accessibilityLabel("Stop rewriting")
        } else {
            HStack(spacing: 16) {
                Button(action: improve) {
                    Label("Rewrite on iPhone", systemImage: "wand.and.stars")
                }
                .disabled(draft.text.trimmed.isEmpty)
                .accessibilityIdentifier("bot.rewrite")
                if let previous {
                    Spacer()
                    Button {
                        draft.text = previous
                        self.previous = nil
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .accessibilityLabel("Undo rewrite").accessibilityIdentifier("bot.undo")
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private func improve() {
        editing = false
        let current = draft
        rewrite = Task {
            defer { if !Task.isCancelled { rewrite = nil } }
            do {
                let text = try await app.rewriteDelegation(current)
                guard !Task.isCancelled, draft == current else { return }
                previous = current.text
                draft.text = text
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func cancelRewrite() {
        rewrite?.cancel()
        rewrite = nil
    }
}

private struct BotRecipientList: View {
    let sender: BotIdentity
    let choose: (UUID) -> Void
    @Environment(Workshop.self) private var app
    @State private var creating = false

    var body: some View {
        List {
            let bots = app.state.destinations(from: sender.id)
            if !bots.isEmpty {
                Section("Who should \(sender.name) ask?") {
                    ForEach(bots) { bot in
                        Button {
                            choose(bot.id)
                        } label: {
                            HStack(spacing: 12) {
                                Portrait(room: bot, size: 42)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bot.name).font(.headline).foregroundStyle(.primary)
                                    if let model = app.state.model(bot.modelID) {
                                        Label(model.host, systemImage: "network")
                                    } else {
                                        Label((bot.localModel ?? .automatic).name, systemImage: "iphone")
                                    }
                                }
                                .font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(
                                    .tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bot.recipient." + bot.name)
                    }
                }
            }
            Section {
                Button {
                    creating = true
                } label: {
                    Label("New Bot", systemImage: "plus")
                }
                .accessibilityIdentifier("bot.new")
            } footer: {
                Text(
                    "Choose a visible bot or create one. You’ll review its model and the exact message before sending."
                )
            }
        }
        .sheet(isPresented: $creating) {
            Profile(Room(name: "", avatar: Avatar(tone: .orange, shape: .puff)), creating: true) { id in
                if let id { choose(id) }
            }
        }
    }
}

struct BotRoute: View {
    let sender: BotIdentity
    let recipient: BotIdentity
    @Environment(Workshop.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            identity(sender)
            Image(systemName: "arrow.right").font(.title3.weight(.medium)).foregroundStyle(.secondary)
            identity(recipient)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sender.name) to \(recipient.name)")
        .accessibilityIdentifier("bot.route")
    }

    private func identity(_ bot: BotIdentity) -> some View {
        VStack(spacing: 8) {
            if let room = app.room(bot.id) { Portrait(room: room, size: 54) }
            Text(verbatim: bot.name).font(.headline).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}
