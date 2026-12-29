import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let view = ShareEditor(
            load: { [weak self] in
                try await ShareLoader.load(self?.extensionContext?.inputItems ?? [])
            },
            close: { [weak self] done in
                if done {
                    self?.extensionContext?.completeRequest(returningItems: nil)
                } else {
                    self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
                }
            })
        let host = UIHostingController(rootView: view)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            self.view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            self.view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            self.view.topAnchor.constraint(equalTo: host.view.topAnchor),
            self.view.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }
}

struct ShareEditor: View {
    var inbox = ShareInbox.shared
    var load: @MainActor () async throws -> SharePackage
    var close: (Bool) -> Void
    @State private var item: SharePackage?
    @State private var people: [ShareRecipient] = []
    @State private var chosen: ShareRecipient?
    @State private var picking = false
    @State private var query = ""
    @State private var note = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var copy = false
    @State private var draft = false

    private var available: [ShareRecipient] {
        people.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
    }

    private var canSend: Bool {
        chosen?.local == true && item?.kind != .link && !draft && !copy
    }

    var body: some View {
        NavigationStack {
            Group {
                if let item {
                    Form {
                        if !copy && !people.isEmpty {
                            Section {
                                Button {
                                    picking = true
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("To").foregroundStyle(.secondary)
                                        if let chosen {
                                            recipient(chosen)
                                        } else {
                                            Text("Choose in Open Bot")
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(
                                            .tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("share.to")
                            }
                        }
                        Section {
                            preview(item)
                            TextField("Add a note", text: $note, axis: .vertical)
                                .lineLimit(3...9)
                                .accessibilityIdentifier("share.note")
                            if !copy && chosen?.local == true && item.kind != .link {
                                Toggle("Save as draft", isOn: $draft)
                            }
                        } footer: {
                            if note.count > 2000 {
                                Text("Use up to 2,000 characters.").foregroundStyle(.red)
                            } else if copy {
                                Text(
                                    "Copy for 5 minutes on this iPhone. Open Open Bot, tap + on the Bots screen and choose Shared items, then Paste. Other apps with clipboard access may read the copy."
                                )
                            } else if canSend {
                                Text(
                                    "Your bot will answer on this iPhone when you next open Open Bot. Your current draft stays in place."
                                )
                            } else if item.kind == .link {
                                Text(
                                    "Open Open Bot within 24 hours to review this website before the browser connects."
                                )
                            } else {
                                Text(
                                    "Open Open Bot within 24 hours to add this to a draft. You’ll choose when to send it."
                                )
                            }
                        }
                        if let problem {
                            Section { Text(problem).foregroundStyle(.red) }
                        }
                        if inbox != nil {
                            Section {
                                Button(copy ? "Use shared inbox instead" : "Use clipboard instead") {
                                    problem = nil
                                    copy.toggle()
                                }
                                .accessibilityIdentifier("share.copyMode")
                                .disabled(saving)
                            }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else if let problem {
                    ContentUnavailableView(
                        "Can’t share this item", systemImage: "doc.badge.ellipsis",
                        description: Text(problem))
                } else {
                    ProgressView("Preparing share")
                }
            }
            .navigationTitle("Open Bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close(false) }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy ? "Copy" : canSend ? "Send" : "Save") { finish() }
                        .accessibilityIdentifier("share.confirm")
                        .disabled(item == nil || saving || note.count > 2000)
                }
            }
        }
        .sheet(isPresented: $picking) {
            NavigationStack {
                List {
                    Button {
                        chosen = nil
                        picking = false
                    } label: {
                        Label("Choose in Open Bot", systemImage: "bubble.left.and.bubble.right")
                    }
                    ForEach(available) { bot in
                        Button {
                            chosen = bot
                            picking = false
                        } label: {
                            HStack {
                                recipient(bot)
                                Spacer()
                                if chosen?.id == bot.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .searchable(text: $query, prompt: "Search bots")
                .navigationTitle("Choose a bot")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picking = false } }
                }
            }
        }
        .task {
            do {
                copy = inbox == nil
                people = inbox?.recipients() ?? []
                chosen = people.first(where: \.primary)
                let loaded = try await load()
                try Task.checkCancellation()
                item = loaded
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? ShareFailure)?.description ?? "Choose another item and try again."
            }
        }
    }

    private func recipient(_ bot: ShareRecipient) -> some View {
        HStack(spacing: 10) {
            Text(String(bot.name.prefix(1))).font(.headline)
                .frame(width: 34, height: 34)
                .background(.quaternary, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: bot.name).font(.headline).lineLimit(1)
                Text((bot.primary ? "Primary · " : "") + (bot.local ? "On this iPhone" : "Online · Draft only"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func preview(_ item: SharePackage) -> some View {
        HStack(spacing: 12) {
            if item.kind == .image, let photo = UIImage(data: item.bytes) {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
            } else {
                Image(systemName: item.kind == .link ? "link" : "doc.text")
                    .font(.title2).frame(width: 48, height: 48)
                    .background(.quaternary, in: .rect(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.name).font(.headline).lineLimit(2)
                Text(
                    verbatim: item.preview
                        ?? ByteCountFormatter.string(fromByteCount: Int64(item.bytes.count), countStyle: .file)
                )
                .font(.subheadline).lineLimit(4).foregroundStyle(.secondary)
            }
        }
    }

    private func finish() {
        guard var item, !saving else { return }
        item.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        item.recipient = copy ? nil : chosen
        item.sendLocally = canSend
        saving = true
        do {
            if let inbox, !copy {
                try inbox.enqueue(item)
            } else {
                let data = try item.encoded()
                UIPasteboard.general.setItems(
                    [[SharePackage.type: data]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
            }
            close(true)
        } catch {
            saving = false
            problem =
                (error as? ShareFailure)?.description
                ?? "Couldn’t save this share. Unlock your phone and check storage."
        }
    }
}
