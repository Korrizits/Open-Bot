import Foundation

// Create compact previews from message text only. No URL session, DNS lookup,
// provider request, thumbnail service or persisted link index is involved.
struct SiteReference: Equatable, Identifiable {
    let url: URL
    let host: String
    var id: String { url.absoluteString }
    var title: String {
        let slug = url.lastPathComponent
        if slug.isEmpty || slug == "/" { return host }
        return String(slug.prefix(90)).replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
    }

    init?(_ url: URL) {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
            let domain = url.host, !domain.isEmpty, url.user == nil, url.password == nil,
            url.absoluteString.utf8.count <= 4096
        else { return nil }
        self.url = url
        self.host = domain
    }

    static func links(in value: String, limit: Int = 2) -> [Self] {
        guard value.range(of: "http", options: .caseInsensitive) != nil,
            let expression = try? NSRegularExpression(
                pattern: #"\bhttps?://[^\s<>"‹›“”]+"#, options: .caseInsensitive)
        else { return [] }
        let scan = String(value.prefix(16_000))
        var result: [Self] = []
        expression.enumerateMatches(in: scan, range: NSRange(scan.startIndex..., in: scan)) { match, _, stop in
            guard let match, let range = Range(match.range, in: scan) else { return }
            var raw = scan[range]
            while let end = raw.last, ".,;:!?'’»}]".contains(end) { raw = raw.dropLast() }
            let extra = raw.reduce(into: 0) { count, char in
                if char == ")" { count += 1 }
                if char == "(" { count -= 1 }
            }
            for _ in 0..<max(0, extra) where raw.last == ")" { raw = raw.dropLast() }
            guard let url = URL(string: String(raw)), let candidate = Self(url),
                !result.contains(candidate)
            else { return }
            result.append(candidate)
            if result.count >= max(1, min(32, limit)) { stop.pointee = true }
        }
        return result
    }
}

struct ReplyContents: Equatable {
    let text: String
    let title: String

    init(_ post: Post) {
        self.text = post.text
        if let routine = post.routine, post.role != .user {
            // A routine name is user text. Don't let it introduce directories,
            // bidirectional overrides or an extra extension in exported names.
            let cleaned = routine.name.unicodeScalars.map { scalar in
                scalar.properties.isAlphabetic || scalar.properties.numericType != nil
                    || scalar.properties.generalCategory == .nonspacingMark || scalar == "-"
                    ? String(scalar) : " "
            }.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let short = String(cleaned.prefix(52)).trimmed
            self.title = short.isEmpty || short.utf8.count > 192 ? "Routine result" : short
            return
        }
        switch post.role {
        case .bot: title = "Bot reply"
        case .local: title = "Offline result"
        case .user: title = "Message"
        }
    }

    var byteCount: Int { text.utf8.count }

    static func card(_ post: Post) -> Self? {
        guard post.role != .user, post.status == .done, !post.text.trimmed.isEmpty else { return nil }
        if post.routine != nil || post.text.count >= 420 || post.text.contains("```")
            || post.text.lazy.filter(\.isNewline).prefix(6).count >= 6
        {
            return Self(post)
        }
        return nil
    }
}
