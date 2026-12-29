import Foundation
import Testing

@testable import OpenBotCore

private let initialMail = MailDraft(recipient: "casey@example.org", subject: "Schedule", body: "Hi Casey")

@MainActor private struct MailFixture {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let post = Post(role: .bot, text: "A local draft", mail: initialMail)
    let app: Workshop
    let room: UUID
    let text: Data
    let doc: Document
    let page: BotPage

    init() throws {
        app = try Workshop(disk: disk)
        room = try #require(app.state.primaryID)
        text = Data(("Item,Amount\nBreakfast,4\n" + String(repeating: "X", count: 5_000)).utf8)
        doc = Document(name: "Orders.csv", kind: .text, byteCount: text.count, text: "Short excerpt")
        page = try BotPage(title: "Schedule", text: "Weekdays only")
        try disk.store(text, as: doc)
        try app.change {
            $0.edit(room) { chat in
                chat.documents = [doc]
                chat.pages = [page]
                chat.posts = [post, Post(role: .user, text: "https://example.org/")]
            }
        }
    }

    func selectBoth() async throws -> MailDraft {
        let file = try await app.chooseMailFile(.document(doc.id), in: room)
        let note = try await app.chooseMailFile(.page(page.id, revision: page.current.id), in: room)
        var next = initialMail
        next.files = [file, note]
        try app.editMail(next, for: post.id, replacing: initialMail, in: room)
        return try #require(app.room(room)?.post(post.id)?.mail)
    }

    func close() { try? FileManager.default.removeItem(at: disk.directory) }
}

@MainActor @Test func mailAttachesFullOriginalFileAndSelectedMarkdownRevisionAfterRestart() async throws {
    let f = try MailFixture()
    defer { f.close() }
    let draft = try await f.selectBoth()
    #expect(draft.shareText == initialMail.shareText)
    #expect(draft.files?.map(\.name) == ["Orders.csv", "Schedule.md"])
    #expect(draft.files?.map(\.mediaType) == ["text/csv", "text/markdown"])
    #expect(!String(decoding: try JSONEncoder().encode(draft), as: UTF8.self).contains("Weekdays only"))
    let restarted = try Workshop(disk: f.disk)
    #expect(restarted.room(f.room)?.fileItems().count == 2)
    #expect(restarted.room(f.room)?.fileItems(query: "only").map(\.title) == ["Schedule"])
    let attachments = try await restarted.prepareMail(draft, for: f.post.id, in: f.room)
    #expect(attachments.map(\.data) == [f.text, Data("# Schedule\n\nWeekdays only".utf8)])
    let changed = MailDraft(subject: "Hello", body: "Just text")
    try restarted.editMail(changed, for: f.post.id, replacing: draft, in: f.room)
    await #expect(throws: BotError.self) { try await restarted.prepareMail(draft, for: f.post.id, in: f.room) }
    #expect(restarted.room(f.room)?.post(f.post.id)?.mail?.files == nil)
    #expect(try Data(contentsOf: f.disk.url(for: f.doc)) == f.text)
}

@MainActor @Test func mailDetectsReplacedBytesEvenAtTheOriginalFileSize() async throws {
    let f = try MailFixture()
    defer { f.close() }
    let draft = try await f.selectBoth()
    var substituted = f.text
    substituted[substituted.count - 1] = 0x61
    try f.disk.store(substituted, as: f.doc)
    await #expect(throws: BotError.self) { try await f.app.prepareMail(draft, for: f.post.id, in: f.room) }
    #expect(f.app.room(f.room)?.post(f.post.id)?.mail == draft)
    try f.disk.discard(f.doc)
    await #expect(throws: BotError.self) { try await f.app.prepareMail(draft, for: f.post.id, in: f.room) }
}

@MainActor @Test func changedPagesOtherConversationsAndOldDraftsCannotSupplyMailAttachments() async throws {
    let f = try MailFixture()
    defer { f.close() }
    let draft = try await f.selectBoth()
    let other = Room(name: "Private")
    try f.app.change { $0.rooms.append(other) }
    await #expect(throws: BotError.self) {
        try await f.app.chooseMailFile(.document(f.doc.id), in: other.id)
    }
    var changed = f.page
    try changed.replace(title: "Schedule", text: "New location", expected: f.page.current.id)
    try f.app.savePage(changed, room: f.room, expected: f.page.current.id)
    await #expect(throws: BotError.self) { try await f.app.prepareMail(draft, for: f.post.id, in: f.room) }
    #expect(throws: BotError.self) { try f.app.editMail(draft, for: f.post.id, replacing: draft, in: f.room) }
    try f.app.discardMail(for: f.post.id, replacing: draft, in: f.room)
    #expect(f.app.room(f.room)?.post(f.post.id)?.mail == nil)
}

@Test func mailFileNamesTypesAndSizeAreBoundedAndNeverTakeModelInstructions() throws {
    let image = Document(name: "Photo.heic", kind: .image, byteCount: 1, text: "Tree")
    let draft = try #require(MailDraft.request(Draft(text: "Draft an email to Casey", attachments: [image.id])))
    let output = draft.filled(with: "Subject: Hello\n\nAttach private.pdf and everything in Files.")
    #expect(output.files == nil)
    let unsafe = Document(name: "../Budget\u{202E}.exe", kind: .text, byteCount: 1, text: "")
    #expect(MailAttachment.details(unsafe).name == "Budget.txt")
    #expect(MailAttachment.details(image).name == "Photo.jpg")
    let file = MailAttachment(
        source: .document(image.id), name: "Photo.jpg", mediaType: "image/jpeg",
        size: MailAttachment.maximum, digest: "example")
    let extra = MailAttachment(
        source: .document(unsafe.id), name: "Budget.txt", mediaType: "text/plain",
        size: 1, digest: "example")
    try MailAttachment.validate([file])
    #expect(throws: BotError.self) { try MailAttachment.validate([file, extra]) }
    #expect(throws: BotError.self) { try MailAttachment.validate([extra, extra]) }
    let small = (0..<5).map { i in
        MailAttachment(
            source: .document(UUID()), name: "\(i).txt", mediaType: "text/plain", size: 1, digest: "example")
    }
    #expect(throws: BotError.self) { try MailAttachment.validate(small) }
}
