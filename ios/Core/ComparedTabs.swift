import Foundation

/// A comparison is evidence for a new draft, never permission to send, call a
/// provider, follow a link, submit a form or grant access to a browser profile.
struct ComparedTabs: Equatable, Sendable {
    let question: String
    let sources: [WebSource]

    init(question: String, sources: [WebSource]) throws {
        self.question = try question.checked("a question about these pages", limit: 2_000)
        try WebSource.validate(sources)
        guard sources.count >= 2, Set(sources.map(\.url)).count == sources.count else {
            throw BotError(
                "Choose two to four different pages. Addresses that differ only in search parameters count as one page."
            )
        }
        self.sources = sources
    }

    func adding(to original: Draft) throws -> Draft {
        guard !original.hasWebSources, original.phoneData == nil else {
            throw BotError("Use a draft without existing web excerpts or iPhone details.")
        }
        var draft = original
        if draft.text.trimmed.isEmpty { draft.text = question }
        for source in sources { try draft.addSource(source) }
        return draft
    }
}
