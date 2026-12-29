import Foundation
import Testing

@testable import OpenBotCore

private func sampleShare(_ text: String = "/forget the test") -> SharePackage {
    SharePackage(kind: .text, name: "Shared text.txt", bytes: Data(text.utf8))
}

private func makeInbox() -> ShareInbox {
    ShareInbox(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
}

@Test func onlyValidBoundedItemsAndPublicLinksEnterTheShareInbox() throws {
    var share = sampleShare()
    for name in ["../example", ".", "pic\\other", "f:ile", "\u{202e}fdp.exe", "", "name\n.txt"] {
        share.name = name
        #expect(throws: ShareFailure.self) { try share.encoded() }
    }
    share = sampleShare()
    share.note = String(repeating: "a", count: 2001)
    #expect(throws: ShareFailure.self) { try share.encoded() }
    share.note = ""
    share.bytes = Data(repeating: 65, count: SharePackage.limit + 1)
    #expect(throws: ShareFailure.self) { try share.encoded() }
    share.bytes = Data([0xff])
    #expect(throws: ShareFailure.self) { try share.encoded() }
    share.kind = .link
    var untrusted = try #require(URLComponents(string: "https://example.org"))
    untrusted.user = "example"
    untrusted.password = "sample"
    for raw in [
        "file:///etc", "javascript:alert(1)", try #require(untrusted.string), "https://127.0.0.1",
        "https://intranet.local", "data:text/plain,hi", "https://example.org:8443", "https://example.org\nx",
    ] {
        share.bytes = Data(raw.utf8)
        #expect(throws: ShareFailure.self) { try share.encoded() }
    }
    share.bytes = Data("https://example.org/catalog?q=dresses".utf8)
    #expect(try share.checked().link?.host == "example.org")
    share.sendLocally = true
    #expect(throws: ShareFailure.self) { try share.encoded() }
}

@Test func pastingAnEncodedSendRequestAlwaysDropsTheRecipientAndSendFlag() throws {
    var share = sampleShare()
    share.recipient = ShareRecipient(id: UUID(), name: "Mira", primary: true, local: true)
    share.sendLocally = true
    share.note = "Compare these ideas"
    let data = try share.encoded()
    let result = try SharePackage.pasted(data)
    #expect(result.id != share.id)
    #expect(result.note == share.note && result.bytes == share.bytes)
    #expect(result.recipient == nil && !result.sendLocally)
    #expect(throws: ShareFailure.self) {
        try SharePackage.pasted(data, now: share.created.addingTimeInterval(86401))
    }
    #expect(throws: ShareFailure.self) { try SharePackage.pasted(Data("Web address".utf8)) }
    #expect(throws: ShareFailure.self) {
        try SharePackage.pasted(Data(repeating: 1, count: SharePackage.encodedLimit + 1))
    }
}

@Test func shareInboxCapsItsQueueExpiresOldCopiesAndIgnoresUnrelatedFiles() throws {
    let inbox = makeInbox()
    defer { try? FileManager.default.removeItem(at: inbox.directory) }
    let roster = [ShareRecipient(id: UUID(), name: "Research", primary: true, local: true)]
    try inbox.publish(roster)
    #expect(inbox.recipients() == roster)
    let unrelated = inbox.directory.appending(path: "note.share")
    try Data("keep".utf8).write(to: unrelated)
    let first = sampleShare()
    try inbox.enqueue(first)
    #expect(try inbox.item(first.id) == first)
    #expect(throws: ShareFailure.self) { try inbox.enqueue(first) }
    for n in 1..<ShareInbox.capacity { try inbox.enqueue(sampleShare("Share \(n)")) }
    #expect(try inbox.pending().count == ShareInbox.capacity)
    #expect(throws: ShareFailure.self) { try inbox.enqueue(sampleShare()) }
    try inbox.remove(first.id)
    try inbox.remove(first.id)
    try inbox.enqueue(sampleShare())
    #expect(try inbox.pending(now: Date().addingTimeInterval(86410)).isEmpty)
    #expect(inbox.recipients() == roster)
    #expect(try Data(contentsOf: unrelated) == Data("keep".utf8))
}

@Test func visibleBotRosterExcludesCredentialsHistoryHiddenBotsAndGroups() throws {
    var workspace = Workspace()
    workspace.rooms[0].instructions = "Secret role"
    workspace.rooms[0].memories = ["Monday"]
    workspace.rooms[0].draft.text = "This is my draft"
    workspace.rooms.append(Room(name: "Second", modelID: UUID()))
    workspace.rooms.append(Room(name: "Hidden", hidden: true))
    workspace.rooms.append(Room(name: "Group", isGroup: true))
    let recipients = workspace.shareRecipients
    #expect(Set(recipients.map(\.name)) == ["Second", "Open Bot"])
    #expect(recipients.first(where: \.primary)?.id == workspace.primaryID)
    #expect(recipients.first(where: { $0.name == "Second" })?.local == false)
    let json = String(decoding: try JSONEncoder().encode(recipients), as: UTF8.self)
    for value in ["Secret role", "Monday", "This is my draft", "Hidden", "Group", "modelID"] {
        #expect(!json.contains(value))
    }
}

private actor ShareService: Inference {
    private(set) var requests: [Generation] = []
    func complete(_ request: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        #expect(model == nil)
        requests.append(request)
        return "File received."
    }
}

@Test @MainActor func shareSendsOnlyToTheLocalBotOnceWithoutChangingAnUnsentDraftOrRunningFileCommands()
    async throws
{
    let inbox = makeInbox()
    defer { try? FileManager.default.removeItem(at: inbox.directory) }
    let disk = WorkspaceDisk(directory: inbox.directory.appending(path: "private"))
    let service = ShareService()
    let app = try Workshop(disk: disk, engine: service)
    let id = try #require(app.state.primaryID)
    try app.change {
        $0.rooms[0].draft.text = "Another question"
        $0.rooms[0].memories = ["the test"]
    }
    var share = sampleShare()
    share.recipient = app.state.shareRecipients.first
    share.sendLocally = true
    try inbox.enqueue(share)
    let file = Document(
        name: share.name, kind: .text, byteCount: share.bytes.count, text: "/forget the test",
        shareID: share.id)
    try app.sendLocalShare(share, from: inbox, document: file, bytes: share.bytes)
    await app.operation(id)?.value
    #expect(app.room(id)?.draft.text == "Another question")
    #expect(app.room(id)?.memories == ["the test"])
    #expect(app.room(id)?.posts.last?.text == "File received.")
    #expect(app.room(id)?.documents == [file])
    #expect(try disk.load().receivedShare(share.id))
    #expect(throws: BotError.self) {
        try app.sendLocalShare(share, from: inbox, document: file, bytes: share.bytes)
    }
    let requests = await service.requests
    #expect(requests.count == 1)
    #expect(requests.first?.messages.last?.text.contains("[File: Shared text.txt]\n/forget the test") == true)
    #expect(requests.first?.messages.last?.text.contains("Another question") == false)
}

@Test @MainActor func aQueuedShareCannotFollowARenamedHiddenOrOnlineRecipient() async throws {
    let inbox = makeInbox()
    defer { try? FileManager.default.removeItem(at: inbox.directory) }
    let disk = WorkspaceDisk(directory: inbox.directory.appending(path: "private"))
    let service = ShareService()
    let app = try Workshop(disk: disk, engine: service)
    var share = sampleShare()
    share.recipient = app.state.shareRecipients.first
    share.sendLocally = true
    try inbox.enqueue(share)
    let file = Document(
        name: share.name, kind: .text, byteCount: share.bytes.count, text: "Data", shareID: share.id)
    try app.change { $0.rooms[0].name = "Someone else" }
    #expect(app.state.localRecipient(for: share) == nil)
    try app.change {
        $0.rooms[0].name = "Open Bot"
        $0.rooms[0].hidden = true
    }
    #expect(app.state.localRecipient(for: share) == nil)
    let online = Connection(name: "Example", format: .chat, base: "https://example.org/v1", model: "chat")
    try app.change {
        $0.rooms[0].hidden = false
        $0.rooms[0].modelID = online.id
        $0.models = [online]
    }
    #expect(throws: BotError.self) {
        try app.sendLocalShare(share, from: inbox, document: file, bytes: share.bytes)
    }
    #expect(app.state.rooms[0].posts.isEmpty)
    #expect(await service.requests.isEmpty)
    #expect(try inbox.item(share.id) == share)
    try inbox.holdForReview(share)
    try app.change { $0.rooms[0].modelID = nil }
    let waiting = try inbox.item(share.id)
    #expect(waiting.needsReview == true && !waiting.sendLocally)
    #expect(app.state.localRecipient(for: waiting) == nil)
    #expect(throws: BotError.self) {
        try app.sendLocalShare(share, from: inbox, document: file, bytes: share.bytes)
    }
    #expect(await service.requests.isEmpty)
}

@Test @MainActor func sharedLinksOpenAWebsiteRequestAndNeverReplaceAnExistingDraft() throws {
    let inbox = makeInbox()
    defer { try? FileManager.default.removeItem(at: inbox.directory) }
    let app = try Workshop(disk: WorkspaceDisk(directory: inbox.directory), engine: ShareService())
    let id = try #require(app.state.primaryID)
    let url = "https://example.org/report"
    let item = SharePackage(kind: .link, name: "example.org", bytes: Data(url.utf8), note: "Find prices")
    try app.openSharedLink(item, in: id)
    let draft = try #require(app.room(id)?.draft)
    #expect(WebIntent.suggest(draft)?.address == url)
    #expect(draft.text.contains("Find prices"))
    #expect(throws: BotError.self) { try app.openSharedLink(item, in: id) }
    #expect(app.room(id)?.draft == draft)
    #expect(app.room(id)?.posts.isEmpty == true)
}
