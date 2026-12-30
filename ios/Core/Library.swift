import Foundation

struct PageRevision: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let text: String
    let date: Date

    init(title: String, text: String, date: Date = Date()) throws {
        let name = try title.checked("a page title", limit: 120)
        guard !name.contains(where: \.isNewline) else { throw BotError("Use one line for the page title.") }
        self.id = UUID()
        self.title = name
        self.text = try text.checked("some page text", limit: 64_000)
        self.date = date
    }

    // The original text remains editable. A model will often repeat the
    // title as its own Markdown heading above the actual document.
    var readingText: String {
        guard let end = text.firstIndex(where: \.isNewline) else { return text }
        let first = String(text[..<end]).trimmed
        let rest = String(text[end...]).trimmingCharacters(in: .newlines)
        guard !rest.trimmed.isEmpty else { return text }
        let formatted = ["# ", "## ", "### ", "**", "__"].contains(where: first.hasPrefix)
        let plain = first.trimmingCharacters(in: CharacterSet(charactersIn: "#*_ \t"))
        guard first == title || (formatted && plain == title)
        else { return text }
        return rest
    }

    var markdown: String { "# " + title + "\n\n" + readingText }
    var fileName: String {
        let parts = title.components(
            separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters))
        let name = parts.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return name.isEmpty ? "Page" : String(name.prefix(100))
    }
}

struct BotPage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let origin: UUID?
    let created: Date
    private(set) var current: PageRevision
    private(set) var history: [PageRevision] = []

    init(title: String, text: String, origin: UUID? = nil) throws {
        let revision = try PageRevision(title: title, text: text)
        id = UUID()
        created = revision.date
        self.origin = origin
        current = revision
    }

    static func title(from body: String) -> String {
        let first = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let clean = first.trimmingCharacters(in: CharacterSet(charactersIn: "#>*_` \t"))
        return clean.isEmpty ? "Untitled page" : String(clean.prefix(62))
    }

    mutating func replace(title: String, text: String, expected: UUID) throws {
        guard current.id == expected else {
            throw BotError("The page changed. Open it again to see the latest version.")
        }
        let next = try PageRevision(title: title, text: text)
        if current.title == next.title && current.text == next.text { return }
        history.insert(current, at: 0)
        history = Array(history.prefix(5))
        current = next
    }
}

enum LibraryScope: String, CaseIterable, Sendable {
    case all = "All"
    case pages = "Pages"
    case media = "Media"
    case files = "Files"
    case sites = "Links"
    case sources = "Sources"
}

struct LibraryItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case page(BotPage)
        case document(Document)
        case link(URL)
        case source(WebSource)
    }
    let id: String
    let content: Content
    let title: String
    let detail: String
    let date: Date
    let scope: LibraryScope

    var icon: String {
        switch content {
        case .page: "doc.richtext"
        case .document(let file):
            file.kind == .image ? "photo" : file.kind == .pdf ? "doc.text.image" : "doc.text"
        case .link: "link"
        case .source: "globe"
        }
    }

    func matches(_ term: String) -> Bool {
        guard !term.trimmed.isEmpty else { return true }
        if title.localizedStandardContains(term) || detail.localizedStandardContains(term) { return true }
        switch content {
        case .page(let page): return page.current.text.localizedStandardContains(term)
        case .document(let file): return file.text.localizedStandardContains(term)
        case .link(let url): return url.absoluteString.localizedStandardContains(term)
        case .source(let source): return source.excerpt.localizedStandardContains(term)
        }
    }
}

extension Room {
    var savedPages: [BotPage] { pages ?? [] }

    func fileItems(scope: LibraryScope = .all, query: String = "") -> [LibraryItem] {
        var results: [LibraryItem] = []
        func append(_ item: LibraryItem) {
            if (scope == .all || scope == item.scope) && item.matches(query) { results.append(item) }
        }
        for page in savedPages {
            append(
                LibraryItem(
                    id: "page-" + page.id.uuidString, content: .page(page), title: page.current.title,
                    detail: "Private page", date: page.current.date, scope: .pages))
        }
        for file in documents {
            append(
                LibraryItem(
                    id: "file-" + file.id.uuidString, content: .document(file), title: file.name,
                    detail: ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file),
                    date: file.date, scope: file.kind == .image ? .media : .files))
        }
        return results
    }

    func library(scope: LibraryScope = .all, query: String = "") -> [LibraryItem] {
        var results = fileItems(scope: scope, query: query)
        func append(_ item: LibraryItem) {
            if (scope == .all || scope == item.scope) && item.matches(query) { results.append(item) }
        }
        var links = Set<String>()
        var sources = Set<UUID>()
        for post in posts.reversed() where post.status == .done && !post.privateCommand {
            if scope == .all || scope == .sites {
                for link in SiteReference.links(in: post.text, limit: 32) where links.insert(link.id).inserted {
                    append(
                        LibraryItem(
                            id: "link-" + link.id, content: .link(link.url), title: link.title,
                            detail: link.host, date: post.date, scope: .sites))
                }
            }
            for page in post.webSources ?? [] where sources.insert(page.id).inserted {
                append(
                    LibraryItem(
                        id: "source-" + page.id.uuidString, content: .source(page), title: page.title,
                        detail: page.url.host ?? "Website", date: page.fetched, scope: .sources))
            }
        }
        return results.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    mutating func savePage(_ page: BotPage, expected: UUID? = nil) throws {
        var next = savedPages
        if let index = next.firstIndex(where: { $0.id == page.id }) {
            guard let expected, page.origin == next[index].origin else {
                throw BotError("Review the page first.")
            }
            try next[index].replace(title: page.current.title, text: page.current.text, expected: expected)
        } else {
            guard expected == nil else { throw BotError("The page was removed.") }
            guard next.count < 60 else { throw BotError("Remove a page before adding another.") }
            if let origin = page.origin {
                guard let message = post(origin), !message.privateCommand, message.status == .done,
                    !next.contains(where: { $0.origin == origin })
                else {
                    throw BotError("This message changed or already has a page.")
                }
            }
            next.append(page)
        }
        pages = next
    }
}

extension Workshop {
    func savePage(_ page: BotPage, room id: UUID, expected: UUID? = nil) throws {
        guard room(id) != nil else { throw BotError("This conversation was removed.") }
        try change { state in try state.edit(id) { try $0.savePage(page, expected: expected) } }
    }

    func deletePage(_ page: BotPage, room id: UUID) throws {
        guard room(id)?.savedPages.contains(page) == true else {
            throw BotError("The page changed. Open it again.")
        }
        try change { state in
            state.edit(id) { chat in
                chat.pages?.removeAll { $0.id == page.id }
                if chat.pages?.isEmpty == true { chat.pages = nil }
            }
        }
    }

    // Attach a copy through the normal document path. A subsequent page edit
    // cannot silently replace text that was already reviewed in the composer.
    func attachPage(_ page: BotPage, excerpt: String, to id: UUID, thread: UUID? = nil) throws {
        guard room(id)?.savedPages.contains(page) == true else {
            throw BotError("Review the updated page first.")
        }
        let text = try excerpt.checked("a page excerpt", limit: 4000)
        let bytes = Data(text.utf8)
        let file = Document(
            name: page.current.fileName + ".txt", kind: .text, byteCount: bytes.count, text: text)
        try attach(file, bytes: bytes, to: id, thread: thread)
    }
}
