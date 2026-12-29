import Foundation

enum SearchEngine: String, CaseIterable, Sendable {
    case duckDuckGo = "DuckDuckGo"
    case google = "Google"
    case bing = "Bing"

    var address: String {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/"
        case .google: "https://www.google.com/search"
        case .bing: "https://www.bing.com/search"
        }
    }

    func search(_ terms: String) throws -> URL {
        let clean = try terms.checked("search terms", limit: 1200)
        guard !clean.contains(where: \.isNewline), !clean.contains("://") else {
            throw BotError("Use a single search phrase or enter one public HTTPS link.")
        }
        var parts = URLComponents(string: address)!
        parts.queryItems = [URLQueryItem(name: "q", value: clean)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw WebDestination.invalid }
        return url
    }
}

enum WebDestination {
    static let invalid = BotError(
        "Use a public HTTPS website without a password, local address or custom port.")

    // This is the top-level browsing policy. The web view additionally uses
    // an isolated data store and never shares a provider session or API key.
    static func allows(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 8192,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
            parts.port == nil || parts.port == 443,
            let host = url.host(percentEncoded: true)?.lowercased(), host.count <= 253,
            !host.hasSuffix("."), !host.contains(":"), !host.contains("%")
        else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
            tld.first?.isLetter == true, !(tld.hasPrefix("0x")),
            labels.allSatisfy({ label in
                !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            })
        else { return false }
        let internalNames = [
            "localhost", "local", "localdomain", "home", "internal", "intranet", "lan", "corp", "arpa",
            "onion", "invalid", "test", "example", "nip.io", "sslip.io", "localtest.me", "lvh.me",
        ]
        return !internalNames.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func destination(_ raw: String, engine: SearchEngine) throws -> URL {
        let input = try raw.checked("a website or search", limit: 8192)
        guard !input.contains("\\"), !input.hasPrefix("//"),
            !input.unicodeScalars.contains(where: { $0.properties.isBidiControl })
        else { throw invalid }
        if input.contains("://") || !input.contains(where: \.isWhitespace) && input.contains(".") {
            let address = input.contains("://") ? input : "https://" + input
            guard let url = URL(string: address, encodingInvalidCharacters: false), allows(url) else {
                throw invalid
            }
            return url
        }
        if input.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) != nil {
            throw invalid
        }
        return try engine.search(input)
    }

    // Saved citations deliberately drop query strings and fragments, which
    // often contain private search terms, referral tags or temporary tokens.
    static func citation(_ url: URL) throws -> URL {
        guard allows(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw invalid
        }
        parts.query = nil
        parts.fragment = nil
        guard let result = parts.url else { throw invalid }
        return result
    }
}

struct WebIntent: Equatable, Sendable, Identifiable {
    var id = UUID()
    var address: String
    var question: String
    var researcher: BotIdentity?
    var siteSearch: WebsiteSearch?
    var reviewFirst = false
    var readingOrder: ReadingOrder?
    var invalidLinks: String?

    // Following an older citation is independent of the message the
    // owner has been writing. Never send or replace that draft on return.
    static func revisiting(_ url: URL) -> Self {
        Self(address: url.absoluteString, question: "", reviewFirst: true)
    }

    func requiresDraft(_ original: Draft) -> Bool {
        if reviewFirst { return true }
        if original.quote != nil || !original.attachments.isEmpty || original.phoneData != nil { return true }
        return !original.text.trimmed.isEmpty && researcher == nil && Self.suggest(original) == nil
    }

    var pageLimit: Int {
        if let readingOrder { return readingOrder.pages.count }
        if siteSearch != nil { return 2 }
        let prompt = question.key
        if WebPhrasing.stayOnPage(prompt) { return 1 }
        guard let url = URL(string: address), WebDestination.allows(url),
            ["summarize ", "summarise ", "what is on ", "what’s on "].contains(where: prompt.hasPrefix)
        else { return WebSource.maximum }
        let further = ["follow ", "related ", "compare ", "links", "other pages", "research "]
        return further.contains(where: prompt.contains) ? WebSource.maximum : 1
    }

    // Resolve the owner's instruction before any web content is loaded.
    // Page text, URLs and link titles cannot pick the bot that will receive it.
    static func assigned(_ mention: BotMention, from room: Room, in workspace: Workspace) throws -> Self? {
        guard let request = suggest(Draft(text: mention.question)), !room.isGroup,
            room.draft.quote == nil, room.draft.attachments.isEmpty, room.draft.phoneData == nil,
            !room.draft.hasWebSources
        else { return nil }
        guard !room.hidden, let bot = workspace.room(mention.recipient), bot.id != room.id, !bot.isGroup,
            !bot.hidden,
            !BotTeam.blocked(room.draft.text), BotTeam.Member(room, in: workspace).acceptsRequests,
            BotTeam.Member(bot, in: workspace).acceptsRequests
        else {
            throw BotError("Choose a bot that can work with you on this page.")
        }
        return Self(
            address: request.address, question: request.question, researcher: BotIdentity(bot),
            siteSearch: request.siteSearch, reviewFirst: request.reviewFirst,
            readingOrder: request.readingOrder, invalidLinks: request.invalidLinks)
    }

    func addressQuestion(_ question: String) -> String {
        if let researcher { return "@\(researcher.name) " + question }
        return question
    }

    static func suggest(_ draft: Draft) -> WebIntent? {
        guard !draft.hasWebSources, draft.attachments.isEmpty, draft.phoneData == nil, draft.quote == nil else {
            return nil
        }
        let original = draft.text.trimmed
        guard !original.isEmpty, original.count <= 8192 else { return nil }
        let input = WebPhrasing.request(original)
        do {
            if let order = try ReadingOrder.parse(input), let first = order.pages.first {
                return WebIntent(address: first.absoluteString, question: order.question, readingOrder: order)
            }
        } catch {
            return WebIntent(
                address: "", question: "Compare these sources.", reviewFirst: true,
                invalidLinks: error.localizedDescription)
        }
        guard !original.contains(where: \.isNewline) else { return nil }
        if let search = WebsiteSearch.parse(input) {
            return WebIntent(
                address: search.site.absoluteString,
                question:
                    "What do the results on \(search.site.host ?? "this site") say about \(search.terms)?",
                siteSearch: search)
        }
        let actions = [
            "read ", "summarize ", "summarise ", "open ", "get ", "analyze ", "analyse ", "check ",
            "visit ", "fetch ", "what does ", "what do ", "what’s on ", "what is on ", "go to ",
            "browse ", "compare ", "research ", "review ", "look at ", "show me ", "look up ",
            "extract ", "find on ", "follow ", "pull the data ", "/read ", "/browse ", "/web ", "/search ",
        ]
        let links = WebPhrasing.addresses(in: input)
        if let link = links.first, let range = Range(link.range, in: input),
            link.range.location == 0 || actions.contains(where: input.key.hasPrefix)
        {
            guard links.count == 1 else {
                return WebIntent(
                    address: "", question: "Compare these sources.", reviewFirst: true,
                    invalidLinks: "Start with Compare and choose up to four HTTPS pages.")
            }
            let question =
                link.range.location == 0
                    && input[range.upperBound...].allSatisfy({ $0.isPunctuation || $0.isWhitespace })
                ? "Summarize the main points from this page."
                : input.replacingCharacters(in: range, with: "the attached page")
            return WebIntent(address: link.value, question: question)
        }
        let searches = [
            "/web", "/search", "/read", "/browse", "search the web for", "search online for",
            "browse for", "use the browser to find", "search the internet for", "research online about",
            "research online",
            "research the web for", "find online", "look online for", "browse the internet for",
            "search the web", "search for", "web search", "look up", "browse the web for", "google",
            "find on the web", "check the web for", "get web content about", "get web data about",
            "do a web search for", "find information online about",
        ]
        for prefix in searches where input.key == prefix || input.key.hasPrefix(prefix + " ") {
            let terms = String(input.dropFirst(prefix.count)).trimmed
            let question =
                terms.contains("://") || terms.isEmpty
                ? "Summarize the main points from these sources." : "What do the sources say about \(terms)?"
            return WebIntent(address: terms, question: question)
        }
        return nil
    }
}

struct WebSource: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let url: URL
    var excerpt: String
    let fetched: Date
    static let maximum = 4
    static let excerptLimit = 4_000
    static let totalLimit = 8_000

    init(title: String, url: URL, excerpt: String, fetched: Date = Date()) throws {
        self.id = UUID()
        self.url = try WebDestination.citation(url)
        let clean = String(
            title.unicodeScalars.filter {
                !$0.properties.isBidiControl && $0.properties.generalCategory != .control
            }
        ).trimmed
        self.title = clean.isEmpty ? (url.host ?? "Web page") : String(clean.prefix(140))
        self.excerpt = try excerpt.checked("a page excerpt", limit: Self.excerptLimit)
        self.fetched = fetched
    }

    static func validate(_ sources: [WebSource]) throws {
        guard sources.count <= maximum, Set(sources.map(\.id)).count == sources.count else {
            throw BotError("Use up to four different web sources per message.")
        }
        guard sources.reduce(0, { $0 + $1.excerpt.count }) <= totalLimit else {
            throw BotError("Shorten your web excerpts to 8,000 characters in total.")
        }
        for source in sources {
            guard try WebDestination.citation(source.url) == source.url,
                (1...140).contains(source.title.count), source.title == source.title.trimmed,
                try source.excerpt.checked("a page excerpt", limit: excerptLimit) == source.excerpt
            else { throw BotError("Review the saved source and try again.") }
        }
    }

    // Rank short passages entirely on device. Keep document order in the
    // result so adjacent facts and quotations read naturally.
    static func excerpt(from content: String, question: String, limit: Int = 1_400) -> String {
        let cap = min(excerptLimit, max(0, limit))
        guard cap > 0 else { return "" }
        func words(_ text: String) -> Set<String> {
            Set(
                text.key.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    .filter { $0.count >= 3 }.map(String.init))
        }
        let noise = Set([
            "web", "page", "the", "attached", "about", "sources", "and", "what", "this",
            "say", "summarize", "from", "read", "for", "main", "points", "that", "these", "please",
        ])
        let terms = words(String(question.prefix(1200))).subtracting(noise)
        var parts = [(order: Int, text: String, score: Int)]()
        var seen = Set<String>()
        for line in content.prefix(120_000).split(whereSeparator: \.isNewline) {
            var remaining = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")[...]
            while !remaining.isEmpty, parts.count < 600 {
                var chunk = remaining.prefix(min(cap, 520))
                if remaining.count > chunk.count, let space = chunk.lastIndex(of: " "),
                    space != chunk.startIndex
                {
                    chunk = chunk[..<space]
                }
                remaining = remaining.dropFirst(chunk.count)
                let text = String(chunk).trimmed
                guard !text.isEmpty, seen.insert(text).inserted else { continue }
                parts.append((parts.count, text, terms.intersection(words(text)).count))
            }
            if parts.count >= 600 { break }
        }
        var budget = cap
        var result: [(Int, String)] = []
        for part in parts.sorted(by: { $0.score == $1.score ? $0.order < $1.order : $0.score > $1.score }) {
            if !result.isEmpty { budget -= 2 }
            guard budget > 0 else { break }
            let text = String(part.text.prefix(budget)).trimmed
            if !text.isEmpty { result.append((part.order, text)) }
            budget -= text.count
        }
        return result.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "\n\n")
    }

    func prompt(index: Int) -> String {
        let day = ISO8601DateFormatter().string(from: fetched)
        let quoted = (title + "\n" + excerpt).split(
            omittingEmptySubsequences: false, whereSeparator: \.isNewline
        )
        .map { "> " + $0 }.joined(separator: "\n")
        return "\n\nSource [\(index)] · \(url.host ?? "website") · \(day)\n\(quoted)"
    }
}

extension Draft {
    var hasWebSources: Bool { !(webSources ?? []).isEmpty }

    mutating func addSource(_ item: WebSource) throws {
        let next = (webSources ?? []) + [item]
        try WebSource.validate(next)
        webSources = next
    }
}
