import Foundation
import Testing

@testable import OpenBotCore

@Test func savedPageFormatsListsAndPreservesCodeWithoutActiveNonWebLinks() throws {
    let input = """
        ## Check
        - **Water**
        - [Map](https://example.org/trail)
        - [Unsafe](javascript:alert)

        ```text
        **literal**
        ```
        """
    let parts = PageTypeset.layout(input)
    #expect(parts.map(\.style) == [.heading, .body, .code])
    let body = try #require(parts.first(where: { $0.style == .body }))
    #expect(body.attributed.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.org/trail"])
    let printable = PageTypeset.printText(input)
    #expect(printable.contains("• Water"))
    #expect(printable.contains("https://example.org/trail"))
    #expect(printable.contains("**literal**"))
    #expect(!printable.contains("javascript:"))
}

@Test func readerRemovesOnlyAnExactRepeatedHeadingAndPreservesOriginal() throws {
    let original = "**Day hike**\n\nWater and a [map](https://example.org)"
    let page = try PageRevision(title: "Day hike", text: original)
    #expect(page.readingText == "Water and a [map](https://example.org)")
    #expect(page.text == original)
    #expect(page.markdown == "# Day hike\n\nWater and a [map](https://example.org)")
    #expect(try PageRevision(title: "Trip", text: original).readingText == original)
    #expect(try PageRevision(title: "Trip", text: "Trip").readingText == "Trip")
    #expect(try PageRevision(title: "Trip", text: "# Trip\n  Code").readingText == "  Code")
    #expect(try PageRevision(title: "Trip", text: "> Trip\nMore").readingText == "> Trip\nMore")
}

@Test @MainActor func pagesAreScopedKeepFiveRevisionsAndRejectStaleSaves() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let disk = WorkspaceDisk(directory: url)
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    let post = Post(role: .bot, text: "Initial plan\nPack a bag.")
    try app.change { $0.edit(id) { $0.posts = [post] } }
    let initial = try BotPage(title: BotPage.title(from: post.text), text: post.text, origin: post.id)
    try app.savePage(initial, room: id)
    #expect(throws: BotError.self) { try app.savePage(initial, room: id) }
    #expect(throws: BotError.self) {
        try app.savePage(BotPage(title: "Repeat", text: post.text, origin: post.id), room: id)
    }
    let copy = try app.state.duplicate(id)
    #expect(copy.savedPages.isEmpty)
    for n in 1...7 {
        var item = try #require(app.room(id)?.savedPages.first)
        let expected = item.current.id
        try item.replace(title: "Plan \(n)", text: "Revision \(n)", expected: expected)
        try app.savePage(item, room: id, expected: expected)
    }
    #expect(throws: BotError.self) { try app.savePage(initial, room: id, expected: initial.current.id) }
    #expect(throws: BotError.self) { try app.deletePage(initial, room: id) }
    try app.reset(id)
    let saved = try #require(disk.load().room(id)?.savedPages.first)
    #expect(saved.current.title == "Plan 7")
    #expect(saved.history.count == 5)
    #expect(saved.history.last?.title == "Plan 2")
    #expect(throws: BotError.self) { try app.attachPage(initial, excerpt: "old", to: id) }
    app.editDraft(id) { $0.text = "Keep this draft." }
    try app.attachPage(saved, excerpt: "Copy of revision", to: id)
    try app.deletePage(saved, room: id)
    let room = try #require(disk.load().room(id))
    #expect(room.savedPages.isEmpty && room.posts.isEmpty)
    #expect(room.draft.text == "Keep this draft.")
    #expect(room.draft.attachments.count == 1)
    #expect(room.documents.first?.text == "Copy of revision")
}

@Test func mixedLibraryOrdersFiltersAndDeduplicatesWithinTheRoom() throws {
    let link = "https://example.org/guide"
    var room = Room(name: "Test")
    let page = try BotPage(title: "Idea", text: "Useful content")
    try room.savePage(page)
    let record = try WebSource(title: "Cited site", url: URL(string: link)!, excerpt: "Jupiter")
    let date = Date().addingTimeInterval(99)
    room.posts = [
        Post(role: .user, text: "look \(link)", webSources: [record]),
        Post(role: .bot, text: "\(link) https://example.org/next https://example.org/last", date: date),
        Post(role: .user, text: "https://example.org/private", privateCommand: true),
        Post(role: .user, text: "https://example.org/failing", status: .failed),
        Post(role: .user, text: "repeated", webSources: [record]),
    ]
    room.documents = [
        Document(name: "Photo", kind: .image, byteCount: 5, text: "OCR result"),
        Document(name: "Notes", kind: .pdf, byteCount: 6, text: "Shared facts"),
    ]
    #expect(room.library().count == 7)
    #expect(room.library().first?.date == date)
    #expect(room.library(scope: .sites).count == 3)
    #expect(room.library(scope: .media, query: "OCR").count == 1)
    #expect(room.library(scope: .files, query: "facts").count == 1)
    #expect(room.library(scope: .sources, query: "Jupiter").count == 1)
    #expect(room.library(scope: .pages, query: "useful").count == 1)
    #expect(room.library(scope: .sites, query: "private").isEmpty)
    #expect(Room(name: "Other").library().isEmpty)
}

@Test func pagesUseSafeNamesAndOldWorkspacesRemainReadable() throws {
    let page = try BotPage(title: "../trip/path: report?", text: "Notes")
    #expect(!page.current.fileName.contains("/"))
    #expect(page.current.markdown.hasSuffix("\n\nNotes"))
    #expect(throws: BotError.self) { try BotPage(title: "Title\nsecond", text: "text") }
    #expect(throws: BotError.self) { try BotPage(title: "Empty", text: " ") }
    #expect(throws: BotError.self) { try BotPage(title: "Huge", text: String(repeating: "a", count: 64001)) }
    let original = try JSONEncoder().encode(Workspace())
    #expect(!String(decoding: original, as: UTF8.self).contains("\"pages\""))
    #expect(try JSONDecoder().decode(Workspace.self, from: original).rooms.first?.savedPages.isEmpty == true)
}
