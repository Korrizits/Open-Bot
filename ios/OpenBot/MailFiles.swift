import SwiftUI

struct MailAttachmentLabel: View {
    let file: MailAttachment
    let missing: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: missing ? "exclamationmark.circle" : "paperclip")
                .foregroundStyle(missing ? Color.orange : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.name).lineLimit(2).truncationMode(.middle)
                    .font(.subheadline.weight(.medium))
                Text(
                    missing
                        ? "Select again before sending"
                        : ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct MailFiles: View {
    @Environment(Workshop.self) private var app
    let room: UUID
    @Binding var selected: [MailAttachment]?
    @State private var choosing = false

    var body: some View {
        Section {
            ForEach(selected ?? []) { file in
                HStack {
                    MailAttachmentLabel(file: file, missing: app.room(room).map(file.matches) != true)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        selected?.removeAll { $0.id == file.id }
                        if selected?.isEmpty == true { selected = nil }
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(file.name)")
                        .accessibilityIdentifier("mail.attachment.remove")
                }
            }
            if (selected?.count ?? 0) < 4 {
                Button("Add attachment", systemImage: "paperclip") { choosing = true }
                    .accessibilityIdentifier("mail.addFile")
            }
        } header: {
            Text("Attachments")
        } footer: {
            Text(
                "Mail includes full file copies and saved pages as Markdown. Sharing the draft as text leaves out these attachments."
            )
        }
        .sheet(isPresented: $choosing) {
            ChooseMailFile(room: room, selected: $selected)
        }
    }
}

private struct ChooseMailFile: View {
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    let room: UUID
    @Binding var selected: [MailAttachment]?
    @State private var problem: String?
    @State private var pending: Task<Void, Never>?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let entries = app.room(room)?.fileItems(query: search).sorted { $0.date > $1.date } ?? []
            List {
                ForEach(entries) { item in
                    if let choice = source(item) {
                        let used = selected?.contains { $0.id == choice.id } == true
                        Button {
                            choose(choice)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon).font(.title3).frame(width: 28)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.title).lineLimit(2).truncationMode(.middle).font(
                                        .headline)
                                    Text(verbatim: item.detail).lineLimit(2)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if used { Image(systemName: "checkmark") }
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).disabled(used)
                            .accessibilityIdentifier("mail.file.choice")
                    }
                }
            }
            .disabled(pending != nil)
            .overlay {
                if pending != nil {
                    ProgressView("Checking file…")
                } else if entries.isEmpty {
                    if search.trimmed.isEmpty {
                        ContentUnavailableView(
                            "No files in this chat", systemImage: "paperclip",
                            description: Text(
                                "Save an answer as a page or add a file to this conversation first."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .searchable(text: $search, prompt: "Files and pages in this chat")
            .navigationTitle("Add attachment").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        pending?.cancel()
                        dismiss()
                    }
                }
            }
            .problem($problem)
        }
        .onDisappear { pending?.cancel() }
    }

    private func source(_ item: LibraryItem) -> MailAttachment.Source? {
        switch item.content {
        case .page(let page): .page(page.id, revision: page.current.id)
        case .document(let file): .document(file.id)
        default: nil
        }
    }

    private func choose(_ source: MailAttachment.Source) {
        guard pending == nil else { return }
        pending = Task {
            defer { pending = nil }
            do {
                let file = try await app.chooseMailFile(source, in: room)
                try Task.checkCancellation()
                let next = (selected ?? []) + [file]
                try MailAttachment.validate(next)
                selected = next
                dismiss()
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }
}
