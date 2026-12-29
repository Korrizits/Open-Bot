import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class SharedItems {
    struct Entry: Identifiable {
        let id: UUID
        let name: String
        let kind: SharePackage.Kind?
        let detail: String
    }

    let inbox: ShareInbox?
    var pending: [Entry] = []
    var showing = false
    var processing = false
    var problem: String?
    private var offered = Set<UUID>()

    init(inbox: ShareInbox? = .shared) { self.inbox = inbox }

    func publish(_ people: [ShareRecipient]) {
        guard let inbox else { return }
        do { try inbox.publish(people) } catch {
            problem = "Couldn’t refresh the list of bots. Unlock your phone and try again."
        }
    }

    @concurrent private static func load(_ id: UUID, from inbox: ShareInbox) async throws -> SharePackage {
        try inbox.item(id)
    }

    // This runs only while the containing app is active. A regular paste or
    // an Open In URL never passes through the automatic Send path.
    func receive(in app: Workshop, open: (UUID) -> Void) async {
        guard let inbox, !processing else { return }
        processing = true
        defer { processing = false }
        var entries: [Entry] = []
        var first: UUID?
        do {
            for id in try inbox.pending() {
                try Task.checkCancellation()
                do {
                    let item = try await Self.load(id, from: inbox)
                    try Task.checkCancellation()
                    if app.state.receivedShare(id) {
                        try inbox.remove(id)
                        continue
                    }
                    if let bot = app.state.localRecipient(for: item), !app.running(bot) {
                        do {
                            let file = try await LocalFile.read(item)
                            try Task.checkCancellation()
                            try app.sendLocalShare(
                                item, from: inbox, document: file.document, bytes: file.bytes)
                            first = first ?? bot
                            ActivityHub.shared.followReply(app, room: bot)
                            try? inbox.remove(id)
                            continue
                        } catch is CancellationError {
                            return
                        } catch {
                            // A stale route, busy bot or local extraction
                            // failure leaves the original available for review.
                        }
                    }
                    if item.sendLocally { try inbox.holdForReview(item) }
                    let recipient = item.recipient.flatMap { target -> String? in
                        guard let current = app.room(target.id), !current.hidden, current.name == target.name
                        else { return nil }
                        return current.name
                    }
                    entries.append(
                        Entry(
                            id: id, name: item.name, kind: item.kind,
                            detail: item.sendLocally || item.needsReview == true
                                ? "Couldn’t send automatically · Review draft" : recipient ?? "Choose a chat"))
                } catch is CancellationError {
                    return
                } catch {
                    entries.append(
                        Entry(
                            id: id, name: "Unavailable share", kind: nil, detail: "Try again or swipe to delete"
                        ))
                }
            }
            try Task.checkCancellation()
            pending = entries
            let new = Set(entries.map(\.id))
            let show = !new.subtracting(offered).isEmpty
            offered = new
            if let first { open(first) }
            if show { showing = true }
        } catch is CancellationError {
            return
        } catch {
            problem = "Couldn’t read shared items. Unlock your phone and try again."
        }
    }

    func item(_ id: UUID) async throws -> IncomingDocument {
        guard let inbox else { throw ShareFailure("Copy this item again from the share sheet.") }
        let item = try await Self.load(id, from: inbox)
        try Task.checkCancellation()
        return IncomingDocument(share: item)
    }

    func remove(_ id: UUID) {
        do {
            try inbox?.remove(id)
            pending.removeAll { $0.id == id }
            offered.remove(id)
        } catch {
            problem = "Couldn’t remove the shared copy. Unlock your phone and try again."
        }
    }
}

struct SharedItemsView: View {
    @Bindable var shares: SharedItems
    var open: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reviewing: IncomingDocument?
    @State private var loading: UUID?
    @State private var pasting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if !shares.pending.isEmpty {
                    Section {
                        ForEach(shares.pending) { item in
                            Button {
                                loading = item.id
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: icon(item.kind)).font(.title3).frame(width: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: item.name).font(.headline).lineLimit(2)
                                        Text(verbatim: item.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if loading == item.id {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(
                                            .tertiary)
                                    }
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("shares.item")
                            .disabled(busy)
                            .swipeActions {
                                Button("Delete", role: .destructive) { shares.remove(item.id) }
                                    .disabled(busy)
                            }
                        }
                    } header: {
                        Text("Waiting for you")
                    } footer: {
                        Text(
                            "Items stay on this iPhone and expire after 24 hours. Add one to a draft or swipe to remove it."
                        )
                    }
                }
                Section {
                    PasteButton(supportedContentTypes: [UTType(exportedAs: SharePackage.type)]) { providers in
                        guard let source = providers.first, !busy else { return }
                        paste(source)
                    }
                    .accessibilityIdentifier("shares.paste")
                    .disabled(busy)
                } header: {
                    Text("From the share sheet")
                } footer: {
                    Text(
                        "Choose Open Bot in another app’s share sheet. If it offers Copy, return here and tap Paste within 5 minutes. You can review the item and choose a chat."
                    )
                }
                if let warning = shares.problem { Text(warning).foregroundStyle(.secondary) }
            }
            .navigationTitle("Shared items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: loading) {
            guard let id = loading else { return }
            defer { if loading == id { loading = nil } }
            do { reviewing = try await shares.item(id) } catch {
                if !Task.isCancelled {
                    problem = "Couldn’t open this share. Send it again from the original app."
                }
            }
        }
        .sheet(item: $reviewing) { document in
            IncomingDocumentView(document: document) { id in
                if let item = document.share, shares.pending.contains(where: { $0.id == item.id }) {
                    shares.remove(item.id)
                }
                reviewing = nil
                shares.showing = false
                open(id)
            }
        }
        .problem($problem)
    }

    private var busy: Bool { loading != nil || pasting || shares.processing }

    private func icon(_ kind: SharePackage.Kind?) -> String {
        switch kind {
        case .image: "photo"
        case .link: "link"
        case .pdf: "doc.richtext"
        case nil: "exclamationmark.circle"
        default: "doc.text"
        }
    }

    private func paste(_ source: NSItemProvider) {
        pasting = true
        source.loadDataRepresentation(forTypeIdentifier: SharePackage.type) { data, _ in
            let share = data.flatMap { try? SharePackage.pasted($0) }
            Task { @MainActor in
                pasting = false
                guard shares.showing else { return }
                if let share {
                    reviewing = IncomingDocument(share: share)
                } else {
                    problem = "Copy this item again from the Open Bot share sheet."
                }
            }
        }
    }
}
