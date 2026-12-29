import SwiftUI

// iOS "Open in" passes a file URL. It can only open a review sheet, never
// invoke a model, send a message, or overwrite the user's draft.
struct IncomingDocument: Identifiable {
    let id = UUID()
    let url: URL

    init?(_ url: URL) {
        guard url.isFileURL, !url.hasDirectoryPath,
            (url.host ?? "").isEmpty || url.host == "localhost",
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return nil }
        self.url = url
    }
}

struct IncomingDocumentView: View {
    let document: IncomingDocument
    let open: (UUID) -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var adding: UUID?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        Text(verbatim: document.url.lastPathComponent)
                            .lineLimit(3).truncationMode(.middle)
                    } icon: {
                        Image(systemName: "doc")
                    }
                } footer: {
                    Text(
                        "Choose a conversation to attach a local copy to its draft. Your existing draft stays in place. Nothing is sent until you press Send."
                    )
                }
                Section("Add to draft") {
                    ForEach(app.state.visible) { chat in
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
                                if adding == chat.id { ProgressView() }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Attach to " + chat.name)
                        .disabled(adding != nil || chat.draft.attachments.count >= 4)
                    }
                    if app.state.visible.isEmpty {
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
                    let local = try await LocalFile.read(document.url, handoff: true)
                    try Task.checkCancellation()
                    guard adding == id, app.room(id)?.hidden == false else { return }
                    try app.attach(local.document, bytes: local.bytes, to: id)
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
        if room.draft.attachments.count >= 4 { return "Draft already has four files" }
        if room.isGroup { return "Group · Review before sending" }
        if let host = app.state.model(room.modelID)?.host { return "Review before sending to " + host }
        return "On this iPhone"
    }
}
