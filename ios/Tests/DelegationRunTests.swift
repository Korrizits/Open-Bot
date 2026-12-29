import Foundation
import Testing

@testable import OpenBotCore

private actor Inbox: Inference {
    struct Delivery: Equatable {
        let context: Generation
        let model: Connection?
    }

    private(set) var deliveries: [Delivery] = []
    private var blocked: CheckedContinuation<Void, Never>?

    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        deliveries.append(Delivery(context: generation, model: model))
        let question = generation.messages.last?.text
        if question == "hold" {
            await update("Partial")
            await withCheckedContinuation { blocked = $0 }
            // A misbehaving provider can still emit after cancellation.
            await update("Stale token")
            return "Late reply"
        }
        if question == "fail" {
            await update("First line")
            throw BotError("The provider declined this request.")
        }
        if generation.instructions.contains("Rewrite the user's text") {
            return "How should I review the trail?"
        }
        // The response itself must never trigger a forward or local command.
        return "@Scout /note do not send this again"
    }

    func waitForPartial() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while blocked == nil {
            if ContinuousClock.now >= deadline { throw BotError("Missing request") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func finish() {
        blocked?.resume()
        blocked = nil
    }
}

@MainActor private struct ExchangeFixture {
    let engine = Inbox()
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let app: Workshop
    let sender: UUID
    let recipient: UUID
    let prompt: UUID
    let model = Connection(
        name: "Recipient API", format: .messages,
        base: "https://example.org/v1", model: "recipient-fixture")

    init(_ question: String = "review") throws {
        let other = Connection(
            name: "Source API", format: .chat, base: "https://example.net/v1",
            model: "source-fixture")
        let original = Post(role: .user, text: "Original prompt")
        let source = Room(
            name: "Scout", instructions: "Source details", modelID: other.id,
            memories: ["Source memory"], draft: Draft(text: "@Robin " + question), posts: [original])
        let destination = Room(
            name: "Robin", instructions: "Receiver details", modelID: model.id,
            memories: ["Receiver memory"], skills: [Skill(name: "Review", instructions: "Compare routes")],
            draft: Draft(text: "Notes for later"), posts: [Post(role: .user, text: "Unrelated history")])
        var workspace = Workspace()
        workspace.rooms = [source, destination]
        workspace.primaryID = source.id
        workspace.models = [model, other]
        try disk.save(workspace)
        app = try Workshop(disk: disk, engine: engine)
        sender = source.id
        recipient = destination.id
        prompt = original.id
        app.focus(sender)
    }

    func clean() { try? FileManager.default.removeItem(at: disk.directory) }

    func request(_ start: DelegationStart = .mention, from id: UUID? = nil) throws -> DelegationDraft {
        let result = try app.state.delegation(start, in: id ?? sender)
        return try #require(result)
    }

    func review() throws -> DelegationReview { try app.state.review(request()) }
}

@Test @MainActor func delegationSharesOneApprovedGenerationAndNoLaterContext() async throws {
    let chats = try ExchangeFixture()
    defer { chats.clean() }
    let app = chats.app
    let review = try chats.review()
    let before = app.state
    #expect(throws: BotError.self) { try app.sendDelegation(review) }
    #expect(throws: BotError.self) { try app.prepare(chats.sender) }
    #expect(await chats.engine.deliveries.isEmpty)
    #expect(app.state == before)
    try app.sendDelegation(review, approved: true)
    #expect(app.running(chats.sender) && app.running(chats.recipient))
    await app.operation(chats.recipient)?.value
    #expect(!app.running(chats.sender) && !app.running(chats.recipient))
    let calls = await chats.engine.deliveries
    #expect(calls == [Inbox.Delivery(context: review.generation, model: chats.model)])

    let source = try #require(app.room(chats.sender))
    let target = try #require(app.room(chats.recipient))
    #expect(!source.draft.ready && target.draft.text == "Notes for later")
    #expect(!source.unread && target.unread)
    #expect(source.posts.suffix(2) == target.posts.suffix(2))
    #expect(source.posts.count == 3 && target.posts.count == 3)
    #expect(source.posts[1].author == source.id)
    #expect(source.posts[2].author == target.id)
    #expect(source.posts[2].text.hasPrefix("@Scout"))
    #expect(source.posts.dropFirst().allSatisfy { !$0.partOfHistory })
    #expect(source.exportText().contains("Scout → Robin") && source.lastPreview.contains("Robin → Scout"))
    #expect(throws: BotError.self) { try app.sendDelegation(review, approved: true) }
    let restored = try Workshop(disk: chats.disk, engine: chats.engine)
    #expect(restored.state == app.state)
    for room in [source, target] {
        // A regular retry or a stale quoted message must not copy another
        // bot's output into subsequent requests to either configured model.
        let draft = Draft(text: "Next", quote: room.posts.last?.id)
        let turn = try Turn(room, in: app.state, draft: draft)
        let speaker = try #require(turn.speakers.first)
        var snapshot = room
        let next = Post(role: .user, text: "Next", quote: draft.quote)
        snapshot.posts.append(next)
        let followup = turn.generation(in: snapshot, for: speaker, request: next.id)
        #expect(followup.messages.map(\.text) == [room.posts[0].text, "Next"])
    }
    #expect(await chats.engine.deliveries.count == 1)
}

@Test @MainActor func delegationRejectsStaleApprovalsAndRetainsDrafts() async throws {
    let chats = try ExchangeFixture()
    defer { chats.clean() }
    let app = chats.app
    let initial = app.state
    var draft = try chats.request()
    draft.includeMemories = true
    let preview = try app.state.review(draft)
    let changes: [(inout Workspace) -> Void] = [
        { $0.edit(chats.sender) { $0.draft.text = "Changed" } },
        { $0.edit(chats.sender) { $0.name = "Someone else" } },
        { $0.edit(chats.recipient) { $0.instructions = "Different context" } },
        { $0.edit(chats.recipient) { $0.memories.append("Late memory") } },
        { $0.edit(chats.recipient) { $0.skills[0].enabled = false } },
        { $0.edit(chats.recipient) { $0.selection = .local(.apple) } },
        { $0.models[0].base = "https://example.net/v1" },
        { $0.models[0].model = "different" },
        { $0.remove(chats.recipient) },
    ]
    for change in changes {
        try app.change {
            $0 = initial
            change(&$0)
        }
        let before = app.state
        #expect(throws: BotError.self) { try app.sendDelegation(preview, approved: true) }
        #expect(app.state == before)
    }
    #expect(await chats.engine.deliveries.isEmpty)
    try app.change { $0 = initial }
    var selection = try chats.request(.message(chats.prompt))
    selection.recipient = chats.recipient
    let send = try app.state.review(selection)
    app.editDraft(chats.recipient) { $0.text = "Edited independently" }
    try app.sendDelegation(send, approved: true)
    await app.operation(chats.sender)?.value
    #expect(app.room(chats.sender)?.draft == initial.room(chats.sender)?.draft)
    #expect(app.room(chats.recipient)?.draft.text == "Edited independently")
}

@Test @MainActor func delegationRewriteUsesOnlyLocalModelAndRequiresFreshConsent() async throws {
    let chats = try ExchangeFixture()
    defer { chats.clean() }
    let app = chats.app
    let before = app.state
    var request = try chats.request()
    request.includeMemories = true
    let improved = try await app.rewriteDelegation(request)
    #expect(improved.contains("review the trail"))
    #expect(app.state == before)
    let submitted = await chats.engine.deliveries
    #expect(submitted.count == 1)
    let rewrite = try #require(submitted.first)
    #expect(rewrite.model == nil)
    #expect(rewrite.context.messages == [Exchange(role: .user, text: request.text)])
    #expect(
        !rewrite.context.instructions.contains("memory") && !rewrite.context.instructions.contains("details"))
    #expect(!app.running(chats.recipient))
    request.text = improved
    let preview = try app.state.review(request)
    #expect(preview.generation.instructions.contains("Receiver memory"))
    #expect(throws: BotError.self) { try app.sendDelegation(preview) }
}

@Test @MainActor func delegationStopFromEitherChatRejectsLateTokens() async throws {
    enum Action: CaseIterable { case stopHere, stopThere, redirect, forgetModel, reset, delete }
    for action in Action.allCases {
        let chats = try ExchangeFixture("hold")
        defer { chats.clean() }
        let app = chats.app
        let review = try chats.review()
        try app.sendDelegation(review, approved: true)
        let task = app.operation(chats.sender)
        try await chats.engine.waitForPartial()
        for id in review.rooms {
            #expect(app.room(id)?.posts.last?.text == "Partial")
            #expect(app.room(id)?.posts.last?.status == .streaming)
        }
        // A cold start before completion never resends or loses provenance.
        let reopened = try Workshop(disk: chats.disk, engine: chats.engine)
        for id in review.rooms {
            #expect(!reopened.running(id))
            #expect(reopened.room(id)?.posts.last?.status == .interrupted)
            #expect(reopened.room(id)?.posts.last?.delegation == review.stamp)
        }
        var another = try chats.request(.message(chats.prompt))
        another.recipient = chats.recipient
        let busy = try app.state.review(another)
        #expect(throws: BotError.self) { try app.sendDelegation(busy, approved: true) }
        #expect(app.running(chats.sender))
        switch action {
        case .stopHere: app.stop(chats.sender)
        case .stopThere: app.stop(chats.recipient)
        case .redirect:
            app.editDraft(chats.recipient) { $0.text = "/stats one two" }
            try app.send(app.prepare(chats.recipient))
        case .forgetModel: try app.removeModel(chats.model.id)
        case .reset: try app.reset(chats.sender)
        case .delete: try app.erase(chats.recipient)
        }
        await chats.engine.finish()
        await task?.value
        for id in review.rooms {
            #expect(!app.running(id))
            guard let room = app.room(id), !room.posts.isEmpty else { continue }
            #expect(room.posts[2].status == .interrupted)
            #expect(room.posts[2].text == "Partial")
        }
        #expect(await chats.engine.deliveries.count == 1)
    }
}

@Test @MainActor func delegationFailureRetryAndResetKeepBothChatsIndependent() async throws {
    let chats = try ExchangeFixture("fail")
    defer { chats.clean() }
    let app = chats.app
    try app.sendDelegation(chats.review(), approved: true)
    await app.operation(chats.sender)?.value
    let answer = try #require(app.room(chats.recipient)?.posts.last)
    #expect(answer.status == .failed && answer.text.contains("First line") && answer.text.contains("declined"))
    #expect(answer == app.room(chats.sender)?.posts.last)
    let retry = try chats.request(.retry(answer.id), from: chats.recipient)
    #expect(retry.isRetry && retry.recipient == chats.recipient && retry.sender.id == chats.sender)
    #expect(retry.text == "fail" && !retry.includeMemories)
    let reviewed = try app.state.review(retry)
    try app.selectModel(.local(.qwen), for: chats.recipient)
    #expect(throws: BotError.self) { try app.sendDelegation(reviewed, approved: true) }
    let localRetry = try app.state.review(retry)
    #expect(localRetry.connection == nil && localRetry.generation.localModel == .qwen)
    #expect(throws: BotError.self) { try app.sendDelegation(localRetry) }
    try app.reset(chats.sender)
    #expect(throws: BotError.self) { try app.sendDelegation(localRetry, approved: true) }
    #expect(throws: BotError.self) { try chats.request(.retry(answer.id), from: chats.recipient) }
    #expect(await chats.engine.deliveries.count == 1)
}

@Test @MainActor func delegationSaveFailurePreventsDispatch() async throws {
    let chats = try ExchangeFixture()
    defer { chats.clean() }
    let before = chats.app.state
    let review = try chats.review()
    // Make the scratch workspace impossible to replace atomically.
    let index = chats.disk.directory.appending(path: "workspace.json")
    try FileManager.default.removeItem(at: index)
    try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try chats.app.sendDelegation(review, approved: true) }
    #expect(chats.app.state == before)
    #expect(!chats.app.running(chats.recipient))
    #expect(await chats.engine.deliveries.isEmpty)
}

@Test @MainActor func delegationFollowUpReversesDirectionOnlyAfterNewApproval() async throws {
    let chats = try ExchangeFixture()
    defer { chats.clean() }
    let app = chats.app
    let initial = try chats.review()
    try app.sendDelegation(initial, approved: true)
    await app.operation(chats.sender)?.value
    let answer = try #require(app.room(chats.recipient)?.posts.last)
    let forward = try chats.request(.followUp(answer.id))
    #expect(forward.recipient == chats.recipient && forward.recipientLocked)
    let reverse = try chats.request(.followUp(answer.id), from: chats.recipient)
    #expect(reverse.sender.id == chats.recipient && reverse.recipient == chats.sender)
    #expect(reverse.text.contains("> " + answer.text))
    #expect(!reverse.text.contains("Original prompt"))
    let next = try app.state.review(reverse)
    #expect(next.connection?.model == "source-fixture")
    #expect(next.generation.messages.count == 1)
    #expect(next.generation.instructions.contains("Source details"))
    #expect(!next.generation.instructions.contains("Receiver details"))
    #expect(throws: BotError.self) { try app.sendDelegation(next) }
    #expect(await chats.engine.deliveries.count == 1)
    try app.sendDelegation(next, approved: true)
    await app.operation(chats.recipient)?.value
    #expect(await chats.engine.deliveries.count == 2)
    #expect(app.room(chats.recipient)?.draft.text == "Notes for later")
    try app.reset(chats.recipient)
    #expect(throws: BotError.self) { try app.state.review(forward) }
}
