import Foundation
import Testing

@testable import OpenBotCore

@Test @MainActor func offlineWebCopyKeepsBodyOutOfWorkspaceDraftAndOtherChats() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let chat = try #require(app.state.primaryID)
    let other = Room(name: "Robin")
    try app.saveProfile(other, creating: true)
    app.editDraft(chat) { $0.text = "Still writing" }
    let text = String(repeating: "Readable article. ", count: 1000) + "Only in the saved file."
    let url = try #require(URL(string: "https://example.org/guide?session=sample#topic"))
    let date = Date(timeIntervalSince1970: 123456)
    let copy = try ReadingCopy(title: "A / Guide: Today", url: url, content: text, date: date)
    try app.saveReadingCopy(copy, to: chat)
    #expect(app.room(chat)?.draft == Draft(text: "Still writing"))
    #expect(app.room(chat)?.posts.isEmpty == true)
    #expect(app.room(other.id)?.readingList.isEmpty == true)
    let file = try #require(app.room(chat)?.readingList.first)
    #expect(file.webAddress?.absoluteString == "https://example.org/guide")
    #expect(file.name == "A - Guide- Today.txt")
    #expect(file.text.count == WebSource.excerptLimit)
    #expect(!file.text.contains("Only in"))
    let reopened = try Workshop(disk: disk)
    #expect(try reopened.readOffline(file, in: chat) == text)
    #expect(throws: BotError.self) { try reopened.readOffline(file, in: other.id) }
    #expect(throws: BotError.self) { try reopened.saveReadingCopy(copy, to: chat) }
    try reopened.delete(file, in: chat)
    #expect(!FileManager.default.fileExists(atPath: disk.url(for: file).path))
    #expect(throws: BotError.self) { try reopened.readOffline(file, in: chat) }
}

@Test func offlineWebCopyRequiresAReadableBoundedDocumentFromAnAllowedSite() throws {
    let address = try #require(URL(string: "https://example.org"))
    for content in ["  ", "Input\u{0}field", String(repeating: "a", count: ReadingCopy.limit + 1)] {
        #expect(throws: BotError.self) {
            try ReadingCopy(title: "Title", url: address, content: content, date: .now)
        }
    }
    #expect(throws: BotError.self) {
        try ReadingCopy(title: "Title", url: URL(fileURLWithPath: "/tmp/local"), content: "Text", date: .now)
    }
}
