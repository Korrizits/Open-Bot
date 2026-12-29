import SwiftUI

struct PageRoute: Identifiable {
    var page: BotPage?
    var origin: Post?
    var id = UUID()
}

struct BotLibrary: View {
    let id: UUID
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @State private var category = LibraryScope.all
    @State private var query = ""
    @State private var page: PageRoute?
    @State private var file: Document?
    @State private var site: SiteReference?
    @State private var source: WebSource?
    @State private var sections: [DaySection] = []
    @State private var removing: BotPage?
    @State private var problem: String?

    private struct DaySection: Identifiable {
        let id: Date
        let rows: [LibraryItem]
    }

    private struct Refresh: Equatable {
        let scope: LibraryScope
        let query: String
        let room: Room?
    }

    var body: some View {
        List {
            if sections.isEmpty {
                if query.trimmed.isEmpty && category == .all {
                    ContentUnavailableView {
                        Label("Keep your work here", systemImage: "books.vertical")
                    } description: {
                        Text("Pages, attachments, links and web excerpts from this chat appear here.")
                    } actions: {
                        Button("Create a page") { page = PageRoute() }.buttonStyle(.bordered)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ContentUnavailableView.search(text: query.trimmed.isEmpty ? category.rawValue : query)
                }
            }
            ForEach(sections) { section in
                Section(title(section.id)) { ForEach(section.rows) { row($0) } }
            }
        }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search this library")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Show", selection: $category) {
                        ForEach(LibraryScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label(
                        "Show \(category.rawValue)",
                        systemImage: category == .all
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    page = PageRoute()
                } label: {
                    Label("New page", systemImage: "plus")
                }
                .accessibilityIdentifier("library.new")
            }
        }
        .task(id: Refresh(scope: category, query: query, room: app.room(id))) {
            guard let room = app.room(id) else {
                sections = []
                return
            }
            let filter = category
            let search = query.trimmed
            let items = await Task.detached(priority: .userInitiated) {
                room.library(scope: filter, query: search)
            }.value
            if Task.isCancelled { return }
            let grouped = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
            sections = grouped.keys.sorted(by: >).map { DaySection(id: $0, rows: grouped[$0] ?? []) }
        }
        .sheet(item: $page) { PageViewer(chat: id, route: $0, thread: thread) }
        .sheet(item: $file) { FilePreview(room: id, file: $0, thread: thread) }
        .sheet(item: $source) { SavedSource(item: $0, roomID: id, thread: thread) }
        .sheet(item: $site) { destination in LibraryLink(chat: id, item: destination, thread: thread) }
        .confirmationDialog(
            "Delete this page and its saved versions?", isPresented: .hasValue($removing),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("Delete page", role: .destructive) {
                do { try app.deletePage(item, room: id) } catch { problem = error.localizedDescription }
            }
        } message: { item in
            Text(verbatim: item.current.title)
        }
        .problem($problem)
    }

    private func title(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func open(_ item: LibraryItem) {
        switch item.content {
        case .page(let value): page = PageRoute(page: value)
        case .document(let value): file = value
        case .link(let value): site = SiteReference(value)
        case .source(let value): source = value
        }
    }

    private func row(_ item: LibraryItem) -> some View {
        Button {
            open(item)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: item.icon).font(.title3).frame(width: 40, height: 46)
                    .background(.quaternary, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.title).font(.headline).lineLimit(2)
                    Text(verbatim: item.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle()).padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library." + item.scope.rawValue.lowercased())
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right.square") { open(item) }
            switch item.content {
            case .page(let value):
                ShareLink(item: value.current.markdown)
                Button("Delete page", systemImage: "trash", role: .destructive) { removing = value }
            case .document(let value):
                ShareLink(item: app.disk.url(for: value))
            case .link(let url):
                ShareLink(item: url)
                Button("Copy link", systemImage: "link") { UIPasteboard.general.url = url }
            case .source(let value):
                ShareLink(item: value.excerpt + "\n\n" + value.url.absoluteString)
            }
        }
    }
}

private struct LibraryLink: View {
    let chat: UUID
    let item: SiteReference
    var thread: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open
    @State private var browse: WebIntent?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(item.host, systemImage: "globe").font(.headline)
                    Text(verbatim: item.url.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                }
                if WebDestination.allows(item.url) {
                    Button("Read in Open Bot") {
                        browse = .revisiting(item.url)
                    }
                }
                Button("Open in browser") { open(item.url) }
                ShareLink(item: item.url)
            }
            .navigationTitle("Review link").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(item: $browse) { WebResearchView(roomID: chat, intent: $0, thread: thread) }
        }
    }
}

struct PageCard: View {
    let page: BotPage
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 11) {
                Image(systemName: "doc.richtext").font(.title2).frame(width: 36, height: 42)
                    .background(.background, in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: page.current.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    Label("Private page", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).padding(12)
            .background(.quaternary, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain).accessibilityIdentifier("message.page")
    }
}
