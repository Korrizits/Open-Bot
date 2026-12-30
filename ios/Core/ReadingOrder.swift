import Foundation

/// Only destinations in the owner's original message appear in this list.
/// Page text cannot change the order or append a new destination.
struct ReadingOrder: Sendable, Equatable {
    let pages: [URL]
    let question: String
    static let maximum = WebSource.maximum

    static func parse(_ input: String) throws -> Self? {
        let starts = [
            "compare ", "contrast ", "summarize ", "summarise ", "review ", "read ", "open ", "check ",
            "visit ", "research ", "analyze ", "analyse ", "look at ", "browse ", "use the browser ",
            "find the differences ", "/compare ", "/web ", "/read ", "/browse ", "https://", "http://",
            "look up ", "get web content ", "get the content ", "get the data ", "extract data ",
            "read the data ", "show me ", "get ", "fetch ", "what does ", "what do ", "what is on ",
        ]
        let singleLine = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard starts.contains(where: singleLine.key.hasPrefix) else { return nil }
        let matches = WebPhrasing.addresses(in: singleLine)
        guard matches.count >= 2 else { return nil }
        guard matches.count <= maximum else {
            throw BotError("Choose up to four HTTPS pages for one comparison.")
        }
        var question = singleLine
        var pages: [URL] = []
        var visited = Set<URL>()
        for (index, match) in matches.enumerated().reversed() {
            guard let url = URL(string: match.value, encodingInvalidCharacters: false),
                PageAnchor.safeLink(url, allowPDF: true)
            else {
                throw BotError("One of these links can’t be opened automatically. Choose public HTTPS pages.")
            }
            let source = try WebDestination.citation(url)
            guard visited.insert(source).inserted else {
                throw BotError("Choose different page paths. Saved citations leave out queries and fragments.")
            }
            pages.insert(url, at: 0)
            // Work right to left so positions of earlier links are stable
            // even with emoji and non-ASCII text around the addresses.
            guard let edit = Range(match.range, in: question) else { throw WebDestination.invalid }
            question.replaceSubrange(edit, with: "source [\(index + 1)]")
        }
        if question.key.hasPrefix("source [1]") {
            var remainder = singleLine
            for match in matches.reversed() {
                guard let range = Range(match.range, in: remainder) else { throw WebDestination.invalid }
                remainder.removeSubrange(range)
            }
            if remainder.key.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .allSatisfy({ ["and", "vs", "versus"].contains($0) })
            {
                question = "Compare and summarize these sources."
            }
        }
        return Self(pages: pages, question: question)
    }

    func next(after count: Int) -> URL? {
        guard pages.indices.contains(count) else { return nil }
        return pages[count]
    }
}
