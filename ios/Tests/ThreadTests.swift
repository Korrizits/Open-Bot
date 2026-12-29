import Foundation
import Testing

@testable import OpenBotCore

private actor ThreadRecorder: Inference {
    private(set) var calls: [Generation] = []
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        calls.append(generation)
        let result = "Answer \(calls.count)"
        await update(result)
        return result
    }
}

@MainActor private struct ThreadFixture {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let engine = ThreadRecorder()
    let app: Workshop
    let root: Post
    let alternate: Post
    let id: UUID
    let robin = Room(name: "Robin", draft: Draft(text: "Unsent research"), specialty: "Research")

    init() throws {
        var state = Workspace()
        var chat = Room(name: "Scout")
        id = chat.id
        root = Post(role: .bot, text: "Take the ridge path.", author: id, authorName: chat.name)
        alternate = Post(role: .user, text: "Unrelated client")
        chat.posts = [Post(role: .user, text: "Which trail?"), root, alternate]
        chat.draft = Draft(text: "Private unsent main draft")
        state.primaryID = id
        state.rooms = [chat, robin]
        try disk.save(state)
        app = try Workshop(disk: disk, engine: engine)
    }

    func close() {
        app.stop(id)
        try? FileManager.default.removeItem(at: disk.directory)
    }

    func send(_ text: String, thread: UUID? = nil, interactive: Bool = false) async throws {
        app.editDraft(id, thread: thread) { $0.text = text }
        try app.send(app.prepare(id, interactive: interactive, thread: thread))
        await app.operation(id)?.value
    }
}

@Test @MainActor func voiceMemosFollowTheRequestedReplyAndRetainTheirTranscriptAfterRelaunch() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    try await f.send("Could you please send me a voice memo about the route?", thread: f.root.id)
    let reply = try #require(f.app.conversation(f.id, at: f.root.id)?.posts.last)
    #expect(reply.showsMemo)
    #expect(reply.text == "Answer 1")
    #expect(await f.engine.calls.last?.instructions.contains(VoiceMemo.instruction) == true)
    let restored = try Workshop(disk: f.disk, engine: f.engine)
    #expect(restored.room(f.id)?.post(reply.id)?.showsMemo == true)
    try restored.showMemo(false, for: reply.id, in: f.id)
    #expect(restored.room(f.id)?.post(reply.id)?.voiceMemo == nil)
    #expect(restored.room(f.id)?.post(reply.id)?.text == reply.text)
    #expect(throws: BotError.self) { try restored.showMemo(true, for: f.alternate.id, in: f.id) }
    #expect(throws: BotError.self) { try restored.showMemo(true, for: reply.id, in: f.robin.id) }
    try restored.showMemo(true, for: f.root.id, in: f.id)
    #expect(restored.room(f.id)?.post(f.root.id)?.showsMemo == true)
    #expect(restored.room(f.id)?.draft.text == "Private unsent main draft")
    #expect(restored.room(f.id)?.documents.isEmpty == true)
}

@Test @MainActor func threadRepliesSurviveRestartAndStayOutOfOtherModelContexts() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    try await f.send("How far is that?", thread: root)
    try await f.send("What about tomorrow?", thread: root)
    let chat = try #require(f.app.room(f.id))
    #expect(chat.mainTranscript.posts.count == 3)
    #expect(chat.draft.text == "Private unsent main draft")
    #expect(chat.threadDrafts == nil)
    #expect(chat.threads[root]?.replies == 4)
    #expect(chat.threads[root]?.latest?.text == "Answer 2")
    let slice = try #require(chat.conversation(at: root))
    #expect(
        slice.posts.map(\.text) == [
            "Take the ridge path.", "How far is that?", "Answer 1", "What about tomorrow?", "Answer 2",
        ])
    f.app.editDraft(f.id, thread: root) { $0 = Draft(text: "Return later", quote: slice.posts.last?.id) }
    f.app.flush()
    let restored = try Workshop(disk: f.disk, engine: f.engine)
    #expect(restored.conversation(f.id, at: root)?.draft.text == "Return later")
    #expect(restored.room(f.id)?.threads[root]?.hasDraft == true)
    #expect(restored.room(f.id)?.draft == chat.draft)
    try await f.send("A second branch", thread: f.alternate.id)
    try await f.send("Back in main")
    let calls = await f.engine.calls.map { $0.messages.map(\.text).joined(separator: "\n") }
    #expect(calls.count == 4)
    #expect(calls[0].contains(f.root.text) && !calls[0].contains("Which trail"))
    #expect(calls[1].contains("How far") && calls[1].contains("Answer 1") && !calls[1].contains("Unrelated"))
    #expect(!calls[2].contains(f.root.text) && !calls[2].contains("Answer 2"))
    #expect(
        calls[3].contains("Unrelated") && !calls[3].contains("Answer") && !calls[3].contains("second branch"))
    #expect(f.app.room(f.id)?.threads.count == 2)
}

@Test @MainActor func threadDraftAttachmentsAreIsolatedAndDeletionRemovesStaleReferences() throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    let doc = Document(name: "note.txt", kind: .text, byteCount: 3, text: "sky")
    try f.app.attach(doc, bytes: Data("sky".utf8), to: f.id, thread: root)
    #expect(f.app.room(f.id)?.draft.attachments.isEmpty == true)
    #expect(f.app.conversation(f.id, at: root)?.draft.attachments == [doc.id])
    #expect(f.app.room(f.id)?.threads[root]?.replies == 0)
    try f.app.delete(doc, in: f.id)
    #expect(f.app.room(f.id)?.threadDrafts == nil)
    f.app.editDraft(f.id, thread: root) { $0.text = "Try this" }
    let stale = try f.app.prepare(f.id, thread: root)
    f.app.editDraft(f.id, thread: root) { $0.text = "Edited" }
    #expect(throws: BotError.self) { try f.app.send(stale, approved: true) }
    try f.app.reset(f.id)
    #expect(f.app.room(f.id)?.threadDrafts == nil)
    #expect(f.app.conversation(f.id, at: root) == nil)
    #expect(throws: BotError.self) { try f.app.send(stale, approved: true) }
}

@Test @MainActor func threadCannotExposePrivateContentOrMoveQuotesAcrossConversations() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    let restricted = [
        Post(role: .user, text: "Remember", privateCommand: true),
        Post(role: .local, text: "Local"),
        Post(role: .bot, text: "Failure", status: .failed),
        Post(role: .user, text: "Phone", phoneData: "Location"),
        Post(role: .bot, text: "Phone answer", answersPhoneData: true),
        Post(role: .bot, text: "Nested", threadID: root),
    ]
    try f.app.change { workspace in
        workspace.edit(f.id) { $0.posts.append(contentsOf: restricted) }
    }
    for item in restricted {
        #expect(!item.canStartThread)
        #expect(f.app.conversation(f.id, at: item.id) == nil)
    }
    f.app.editDraft(f.id, thread: root) { $0 = Draft(text: "Bad quote", quote: f.alternate.id) }
    #expect(throws: BotError.self) { try f.app.prepare(f.id, thread: root) }
    f.app.editDraft(f.id) { $0.quote = restricted.last?.id }
    #expect(throws: BotError.self) { try f.app.prepare(f.id) }
    #expect(await f.engine.calls.isEmpty)
}

@Test @MainActor func threadBotMessagesMirrorIntoRecipientChatAndReturnToSenderThread() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    try await f.send("Ask Robin to review the map", thread: root, interactive: true)
    let peer = try #require(f.app.room(f.robin.id))
    let owner = try #require(f.app.room(f.id))
    let slice = try #require(owner.conversation(at: root))
    #expect(slice.posts.count == 5)
    #expect(owner.mainTranscript.posts.count == 3)
    #expect(peer.mainTranscript.posts.count == 2)
    #expect(peer.draft == f.robin.draft)
    for item in peer.posts {
        #expect(item.threadID == nil && item.delegation != nil)
        #expect(owner.post(item.id)?.threadID == root)
        #expect(owner.post(item.id)?.text == item.text)
    }
    let calls = await f.engine.calls
    #expect(calls[0].messages.map(\.text) == ["review the map"])
    #expect(calls[1].messages.first?.text.contains(f.root.text) == true)
    #expect(owner.draft.text == "Private unsent main draft")
}

@Test @MainActor func threadExplicitExchangeConsumesOnlyTheReviewedThreadDraft() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    f.app.editDraft(f.id, thread: root) { $0.text = "Can you check the map?" }
    var draft = try #require(try f.app.state.delegation(.compose, in: f.id, thread: root))
    draft.recipient = f.robin.id
    let request = try f.app.state.review(draft)
    #expect(request.message == "Can you check the map?")
    try f.app.sendDelegation(request, approved: true)
    await f.app.operation(f.id)?.value
    #expect(f.app.room(f.id)?.threads[root]?.replies == 2)
    #expect(f.app.room(f.id)?.draft.text == "Private unsent main draft")
    #expect(f.app.room(f.id)?.threadDrafts == nil)
    #expect(f.app.room(f.robin.id)?.posts.count == 2)
    #expect(f.app.room(f.robin.id)?.draft == f.robin.draft)
    #expect(throws: BotError.self) { try f.app.sendDelegation(request, approved: true) }
}

@Test @MainActor func threadLocalCommandsUseTheirOwnFilesAndNotes() async throws {
    let f = try ThreadFixture()
    defer { f.close() }
    let root = f.root.id
    try await f.send("/note trip to coast", thread: root)
    try await f.send("/notes", thread: root)
    #expect(f.app.conversation(f.id, at: root)?.posts.last?.text.contains("coast") == true)
    try await f.send("/notes")
    #expect(f.app.room(f.id)?.posts.last?.text.contains("coast") == false)
    let file = Document(name: "note", kind: .text, byteCount: 7, text: "red fox")
    try f.app.attach(file, bytes: Data("red fox".utf8), to: f.id, thread: root)
    try await f.send("/stats", thread: root)
    #expect(f.app.conversation(f.id, at: root)?.posts.last?.text.contains("2 words") == true)
    #expect(await f.engine.calls.isEmpty)
}

@Test @MainActor func threadGroupDefaultsToParentBotAndRespectsExplicitMentions() throws {
    let f = try ThreadFixture()
    defer { f.close() }
    var group = Room(name: "Team", isGroup: true, members: [f.id, f.robin.id], posts: [f.root])
    try f.app.saveProfile(group, creating: true)
    try f.app.change { state in state.edit(group.id) { $0.posts = [f.root] } }
    let root = f.root.id
    func recipients(_ text: String) throws -> [UUID] {
        group[draftFor: root] = Draft(text: text)
        return try Turn(group, in: f.app.state, draft: group[draftFor: root], thread: root).speakers.map(\.id)
    }
    #expect(try recipients("Go on") == [f.id])
    #expect(try recipients("@Robin check") == [f.robin.id])
    #expect(try recipients("@everyone") == [f.id, f.robin.id])
}
