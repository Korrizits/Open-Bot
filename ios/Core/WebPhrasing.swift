import Foundation

/// Parse only the owner's prompt. No network lookup or model call is
/// necessary to recognize a site, an explicit search, or a comparison.
enum WebPhrasing {
    struct Address {
        let range: NSRange
        let value: String
    }

    static func request(_ raw: String) -> String {
        var text = raw.trimmed
        for leads in [["please "], ["can you ", "could you ", "would you ", "will you "], ["please "]] {
            if let prefix = leads.first(where: text.key.hasPrefix) {
                text = String(text.dropFirst(prefix.count)).trimmed
            }
        }
        for lead in ["use your browser to ", "use the browser to ", "use a browser to "] {
            guard text.key.hasPrefix(lead) else { continue }
            let rest = String(text.dropFirst(lead.count)).trimmed
            if rest.key.hasPrefix("find ") {
                return addresses(in: rest).isEmpty
                    ? "search for " + rest.dropFirst(5) : "look up " + rest.dropFirst(5)
            }
            if rest.key.hasPrefix("research "), addresses(in: rest).isEmpty {
                return "search for " + rest.dropFirst(9)
            }
            return rest
        }
        return text
    }

    // Plain hostnames are accepted conservatively. In particular, a file
    // named notes.pdf or an email address must not start a web request.
    private static let endings: Set<String> = [
        "ai", "app", "au", "br", "ca", "ch", "cloud", "cn", "co", "com", "de", "dev", "edu", "es",
        "eu", "fr", "gov", "in", "info", "io", "it", "jp", "me", "net", "news", "nl", "nz", "org",
        "ru", "shop", "social", "tv", "uk", "us", "wiki", "xyz",
    ]
    private static let token = try? NSRegularExpression(pattern: #"[^\s<>"“”]+"#)

    static func stayOnPage(_ goal: String) -> Bool {
        let text = goal.key.replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if [
            "this page only", "only this page", "only the attached page", "stay on this page",
            "no other pages", "no other sites", "no links", "just this page", "just the attached page",
        ]
        .contains(where: text.contains) {
            return true
        }
        let stop = ["don't ", "do not ", "never ", "without ", "dont ", "avoid "]
        return stop.contains { start in
            [
                "follow", "click", "tap", "open link", "open any link", "opening link", "opening any link",
                "visit other", "leave this page",
            ]
            .contains { text.contains(start + $0) }
        }
    }

    static func addresses(in text: String) -> [Address] {
        guard text.utf8.count <= 32_768, let token else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var result = [Address]()
        for match in token.matches(in: text, range: range) {
            guard let part = Range(match.range, in: text) else { continue }
            var raw = text[part]
            while let first = raw.first, "([{'‘".contains(first) { raw = raw.dropFirst() }
            var closing = raw.reduce(0) { count, char in count + (char == ")" ? 1 : char == "(" ? -1 : 0) }
            while let last = raw.last, ".,!?;)]}'’".contains(last) {
                if last == ")" {
                    guard closing > 0 else { break }
                    closing -= 1
                }
                raw = raw.dropLast()
            }
            guard !raw.isEmpty, raw.contains(".") || raw.contains("://") else { continue }
            let link: String
            if raw.lowercased().hasPrefix("https://") || raw.lowercased().hasPrefix("http://") {
                link = String(raw)
            } else {
                guard !raw.contains("://"), !raw.contains("@"), !raw.contains("\\"),
                    let host = raw.split(
                        maxSplits: 1, omittingEmptySubsequences: false,
                        whereSeparator: { "/?#".contains($0) }
                    ).first,
                    !host.isEmpty, !host.contains(":"), host.contains("."),
                    let suffix = host.split(separator: ".").last,
                    endings.contains(suffix.lowercased()) || host.lowercased().hasPrefix("www."),
                    let url = URL(string: "https://" + raw, encodingInvalidCharacters: false),
                    WebDestination.allows(url)
                else { continue }
                link = url.absoluteString
            }
            result.append(Address(range: NSRange(raw.startIndex..<raw.endIndex, in: text), value: link))
            if result.count > ReadingOrder.maximum { break }
        }
        return result
    }
}
