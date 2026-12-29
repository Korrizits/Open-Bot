import Foundation

// A site search is authorized by the owner's explicit query. A document or
// model output cannot supply new search terms or a different destination.
struct WebsiteSearch: Equatable, Sendable {
    let site: URL
    let terms: String

    static func parse(_ input: String) -> Self? {
        let pattern =
            #"^(?:search(?: on)?|look on|/site)\s+(\S+)\s+for\s+(.+)$|^(?:open|visit|go to)\s+(\S+)\s+and\s+search\s+for\s+(.+)$"#
        guard input.count <= 2600, !input.contains(where: \.isNewline),
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input))
        else { return nil }
        let index = match.range(at: 1).location == NSNotFound ? 3 : 1
        guard let raw = Range(match.range(at: index), in: input),
            let query = Range(match.range(at: index + 1), in: input)
        else { return nil }
        let name = String(input[raw])
        let address = name.contains("://") ? name : "https://" + name
        let terms = String(input[query]).trimmed
        guard let site = URL(string: address, encodingInvalidCharacters: false),
            PageAnchor.safeLink(site), site.query == nil, site.fragment == nil, !name.contains("\\"),
            !terms.isEmpty, terms.utf8.count <= 1024,
            !terms.unicodeScalars.contains(where: {
                $0.properties.isBidiControl || $0.properties.generalCategory == .control
            })
        else { return nil }
        return Self(site: site, terms: terms)
    }

    func resultURL(page: URL, form: SearchForm) throws -> URL {
        let unavailable = BotError(
            "No supported search box on this site. Take over to search, then resume the bot.")
        guard form.method.key == "get", PageAnchor.safeLink(page), PageAnchor.safeLink(site),
            page.host?.lowercased() == site.host?.lowercased(),
            form.action.host?.lowercased() == site.host?.lowercased(), PageAnchor.safeLink(form.action),
            form.action.query == nil, form.action.fragment == nil,
            ["q", "search", "query", "s", "search_query", "term", "keyword", "keywords"].contains(form.field),
            !terms.isEmpty, terms.utf8.count <= 1024,
            var parts = URLComponents(url: form.action, resolvingAgainstBaseURL: false)
        else { throw unavailable }
        let path = parts.path.lowercased().split(whereSeparator: { !$0.isLetter })
        guard path.isEmpty || path.contains("search") || path.contains("find") || path.contains("results")
        else { throw unavailable }
        parts.queryItems = [URLQueryItem(name: form.field, value: terms)]
        // A literal + must survive application/x-www-form-urlencoded parsing.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let result = parts.url, PageAnchor.safeLink(result) else { throw unavailable }
        return result
    }
}

struct SearchForm: Equatable, Sendable {
    let action: URL
    let method: String
    let field: String
}
