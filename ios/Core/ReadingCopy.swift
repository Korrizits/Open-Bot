import Foundation

/// Offline copies are user-selected documents, separate from WebKit data.
/// Only the bounded excerpt is indexed. The page body lives in a protected
/// file so that a large reading list does not inflate every chat save.
struct ReadingCopy: Sendable {
    let document: Document
    let data: Data
    static let limit = 120_000

    init(title: String, url: URL, content: String, date: Date) throws {
        let body = try content.checked("some readable page text", limit: Self.limit)
        guard body.utf8.count <= Self.limit * 4 else { throw BotError("Save a shorter selection.") }
        let source = try WebSource(
            title: title, url: url, excerpt: String(body.prefix(WebSource.excerptLimit)), fetched: date)
        let title = source.title.map {
            $0 == "/" || $0 == ":" || $0 == "\\" ? "-" : $0
        }
        data = Data(body.utf8)
        document = Document(
            name: String(title) + ".txt", kind: .text, byteCount: data.count,
            text: source.excerpt, date: date, webAddress: source.url)
    }
}

extension Room {
    var readingList: [Document] {
        documents.filter { $0.webAddress != nil }.sorted { $0.date > $1.date }
    }
}

extension Workshop {
    func saveReadingCopy(_ copy: ReadingCopy, to id: UUID) throws {
        guard let chat = room(id), chat.document(copy.document.id) == nil else {
            throw BotError("Choose a conversation and a new page first.")
        }
        try disk.store(copy.data, as: copy.document)
        do {
            try change { state in state.edit(id) { $0.documents.append(copy.document) } }
        } catch {
            try? disk.discard(copy.document)
            throw error
        }
    }

    func readOffline(_ document: Document, in chat: UUID) throws -> String {
        guard room(chat)?.document(document.id) == document, document.kind == .text, document.webAddress != nil,
            (1...ReadingCopy.limit * 4).contains(document.byteCount),
            let data = try? Data(contentsOf: disk.url(for: document)), data.count == document.byteCount,
            let content = String(data: data, encoding: .utf8)
        else { throw BotError("Couldn’t open the saved text. Check your Library and try again.") }
        return content
    }
}
