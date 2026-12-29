import SwiftUI

// iOS "Open in" passes a file URL. It can only open a review sheet, never
// invoke a model, send a message, or overwrite the user's draft.
struct IncomingDocument: Identifiable {
    let id = UUID()
    enum Source {
        case file(URL)
        case share(SharePackage)
    }
    let source: Source

    var share: SharePackage? {
        if case .share(let item) = source { return item }
        return nil
    }

    var name: String {
        switch source {
        case .file(let url): return url.lastPathComponent
        case .share(let item): return item.name
        }
    }

    init(share: SharePackage) { source = .share(share) }

    init?(_ url: URL) {
        guard url.isFileURL, !url.hasDirectoryPath,
            (url.host ?? "").isEmpty || url.host == "localhost",
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return nil }
        source = .file(url)
    }
}

struct IncomingDocumentView: View {
    let document: IncomingDocument
    let open: (UUID) -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var adding: UUID?
    @State private var problem: String?

    private var recipients: [Room] {
        let rooms = app.state.visible.filter { document.share?.kind != .link || !$0.isGroup }
        guard let id = document.share?.recipient?.id, let selected = rooms.first(where: { $0.id == id }) else {
            return rooms
        }
        return [selected] + rooms.filter { $0.id != id }
    }
    private var website: Bool { document.share?.kind == .link }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        Text(verbatim: document.name)
                            .lineLimit(3).truncationMode(.middle)
                    } icon: {
                        Image(systemName: website ? "link" : "doc")
                    }
                    if let item = document.share {
                        if let preview = item.preview {
                            Text(verbatim: preview).font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(website ? nil : 6).textSelection(.enabled)
                        }
                        if !item.note.isEmpty {
                            Text(verbatim: item.note).lineLimit(8)
                        }
                    }
                } footer: {
                    Text(
                        website
                            ? "Choose an empty private draft. You can review the website and note before connecting."
                            : "Choose a conversation to attach a local copy to its draft. Your existing draft stays in place. Nothing is sent until you press Send."
                    )
                }
                Section("Add to draft") {
                    ForEach(recipients) { chat in
                        Button {
                            adding = chat.id
                        } label: {
                            HStack(spacing: 12) {
                                Portrait(room: chat, size: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: chat.name).font(.headline).lineLimit(1)
                                    Text(detail(chat)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if adding == chat.id {
                                    ProgressView()
                                } else if document.share?.recipient?.id == chat.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                                }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Attach to " + chat.name)
                        .disabled(
                            adding != nil
                                || (website ? chat.draft != Draft() : chat.draft.attachments.count >= 4))
                    }
                    if recipients.isEmpty {
                        Text("Create or unhide a conversation first.").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Open in Open Bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        adding = nil
                        dismiss()
                    }
                }
            }
            .task(id: adding) {
                guard let id = adding else { return }
                do {
                    if let item = document.share, website {
                        try Task.checkCancellation()
                        try app.openSharedLink(item, in: id)
                    } else {
                        let local: LocalFile
                        switch document.source {
                        case .file(let url): local = try await LocalFile.read(url, handoff: true)
                        case .share(let item): local = try await LocalFile.read(item)
                        }
                        try Task.checkCancellation()
                        guard adding == id, app.room(id)?.hidden == false else { return }
                        try app.attach(
                            local.document, bytes: local.bytes, to: id, note: document.share?.note ?? "")
                    }
                    open(id)
                } catch {
                    guard !Task.isCancelled else { return }
                    adding = nil
                    problem =
                        (error as? BotError)?.message ?? "Couldn’t open this file. Try attaching it from Files."
                }
            }
            .problem($problem)
        }
    }

    private func detail(_ room: Room) -> String {
        if website && room.draft != Draft() { return "Finish the current draft first" }
        if room.draft.attachments.count >= 4 { return "Draft already has four files" }
        if room.isGroup { return "Group · Review before sending" }
        if let host = app.state.model(room.modelID)?.host { return "Review before sending to " + host }
        return "On this iPhone"
    }
}
