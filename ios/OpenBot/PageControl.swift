import Foundation
import WebKit

struct WebDocument: Hashable, Identifiable {
    let id: UUID
    let url: URL
    let revision: Int
}

struct PageOutline {
    var headings = [String]()
    var sections = [String]()
}

extension ResearchBrowser {
    var currentDocument: WebDocument? {
        guard readable, !loading, pdf == nil, failure == nil, let url = page.url,
            WebDestination.allows(url)
        else { return nil }
        return WebDocument(id: tabID, url: url, revision: epoch)
    }

    func outline(for document: WebDocument) async throws -> PageOutline {
        let record = try await move(nil, in: document)
        func entries(_ key: String) -> [String] {
            let values = (record[key] as? [String] ?? []).compactMap(PageInstruction.visibleLabel)
            let counts = Dictionary(grouping: values, by: \.key)
            return values.filter { counts[$0.key]?.count == 1 }
        }
        return PageOutline(headings: entries("headings"), sections: entries("sections"))
    }

    /// Handing control back, navigating or reloading invalidates any pending
    /// snapshot. A challenge always stays with the person using the browser.
    func perform(_ instruction: PageInstruction, in document: WebDocument) async throws -> String? {
        let record = try await move(instruction, in: document)
        try await Task.sleep(for: .milliseconds(360))
        try Task.checkCancellation()
        guard controlled, currentDocument == document else { throw Self.moved }
        return (record["focus"] as? String).flatMap(PageInstruction.visibleLabel)
    }

    private static var moved: BotError {
        BotError("The page changed. Review the new page and try again.")
    }

    private func move(_ instruction: PageInstruction?, in document: WebDocument) async throws -> [String: Any] {
        try Task.checkCancellation()
        guard document == currentDocument, controlled == (instruction != nil) else { throw Self.moved }
        if let phrase = instruction?.phrase, PageInstruction.visibleLabel(phrase) != phrase {
            throw BotError("Choose a short, visible heading or phrase.")
        }
        let output = try await page.callAsyncJavaScript(
            WebPageMoves.script,
            arguments: [
                "expected": document.url.absoluteString, "action": instruction?.action ?? "list",
                "phrase": instruction?.phrase ?? "",
            ], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard document == currentDocument, controlled == (instruction != nil),
            let record = output as? [String: Any],
            (record["url"] as? String).flatMap(URL.init(string:)) == document.url
        else { throw Self.moved }
        if record["protected"] as? Bool == true {
            throw BotError("Take over for sign-in, then return to a page without a password or challenge.")
        }
        switch record["error"] as? String {
        case nil: return record
        case "ambiguous":
            throw BotError("More than one section has that name. Choose the right one on the page.")
        case "missing":
            throw BotError("That text or section isn’t visible. Try a different phrase or open it on the page.")
        default: throw Self.moved
        }
    }
}
