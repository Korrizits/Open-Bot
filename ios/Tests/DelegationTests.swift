import Foundation
import Testing

@testable import OpenBotCore

private struct Chats {
    var workspace = Workspace()
    let source: UUID
    let target: UUID
    let model = Connection(
        name: "Review", format: .chat, base: "https://example.org/v1", model: "fixture")
    let question = Post(role: .user, text: "Which trail is safer?")
    let answer: Post

    init(remote: Bool = false) throws {
        var sender = Room(name: "Scout", instructions: "Private source instructions")
        var recipient = Room(
            name: "Robin", instructions: "Stay concise.",
            memories: ["Target preference"],
            skills: [
                Skill(name: "Review", instructions: "Explain the main risk."),
                Skill(name: "Check", instructions: "Inactive", enabled: false),
                Skill(name: "Prepare", instructions: "Unrelated"),
            ])
        source = sender.id
        target = recipient.id
        answer = Post(
            role: .bot, text: "Take the ridge.\nBring a map.", author: sender.id, authorName: sender.name)
        sender.posts = [question, answer]
        sender.memories = ["Private source memory"]
        sender.draft = Draft(text: "Ask @Robin to review my plan")
        recipient.posts = [Post(role: .user, text: "Private recipient conversation")]
        recipient.draft = Draft(text: "Private recipient draft")
        workspace.models = [model]
        if remote { recipient.modelID = model.id } else { recipient.localModel = .qwen }
        workspace.rooms = [sender, recipient]
        workspace.primaryID = source
    }

    func draft() throws -> DelegationDraft {
        let request = try workspace.delegation(.mention, in: source)
        return try #require(request)
    }
}

@Test func reviewContainsOnlyApprovedContextAndTargetsRecipient() throws {
    var chats = try Chats(remote: true)
    let id = chats.source
    chats.workspace.edit(id) { $0.modelID = UUID() }
    var draft = try chats.draft()
    #expect(draft.recipient == chats.target)
    #expect(draft.text == "review my plan")
    let review = try chats.workspace.review(draft)
    #expect(review.stamp.sender.name == "Scout")
    #expect(review.stamp.recipient.name == "Robin")
    #expect(review.connection == chats.model)
    #expect(review.generation.messages == [Exchange(role: .user, text: draft.text)])
    let instructions = review.generation.instructions
    #expect(instructions.contains("Stay concise."))
    #expect(instructions.contains("Explain the main risk."))
    for excluded in ["Private", "Inactive", "Unrelated", "Target preference", chats.answer.text] {
        #expect(!instructions.contains(excluded))
    }
    draft.includeMemories = true
    let withMemory = try chats.workspace.review(draft)
    #expect(withMemory.generation.instructions.contains("Target preference"))
    #expect(!withMemory.generation.instructions.contains("Private source memory"))
    draft.recipient = nil
    #expect(!draft.includeMemories)
    #expect(throws: BotError.self) { try chats.workspace.review(draft) }
}

@Test func selectedMessageBecomesAnEditableRequestWithoutItsFilesOrChat() throws {
    var chats = try Chats()
    let id = chats.source
    let file = Document(name: "Sensitive.txt", kind: .text, byteCount: 1, text: "Secret file")
    chats.workspace.edit(id) { room in
        room.documents.append(file)
        room.posts[0].attachments = [file.id]
    }
    for message in [chats.question, chats.answer] {
        let request = try chats.workspace.delegation(.message(message.id), in: id)
        var draft = try #require(request)
        #expect(!draft.usesComposer)
        #expect(draft.recipient == nil)
        #expect(draft.text.contains("> " + message.text.replacingOccurrences(of: "\n", with: "\n> ")))
        draft.recipient = chats.target
        let review = try chats.workspace.review(draft)
        #expect(review.generation.localModel == .qwen)
        #expect(review.connection == nil)
        #expect(review.generation.messages.count == 1)
        #expect(!review.message.contains(file.name) && !review.message.contains(file.text))
        draft.text = "  Only this revised text.  "
        #expect(try chats.workspace.review(draft).message == "Only this revised text.")
    }
    chats.workspace.edit(id) { room in
        room.draft.quote = room.posts[1].id
        room.draft.attachments = [file.id]
    }
    #expect(throws: BotError.self) { try chats.draft() }
    chats.workspace.edit(id) { $0.draft.attachments = [] }
    let request = try chats.draft()
    #expect(request.text.contains("review my plan\n\n> Take the ridge."))
    chats.workspace.edit(id) { $0.posts[1].text = "Changed after review" }
    #expect(throws: BotError.self) { try chats.workspace.review(request) }
}

@Test func routingRequiresDirectOwnerReview() throws {
    var chats = try Chats()
    let id = chats.source
    let source = try #require(chats.workspace.room(id))
    #expect(throws: BotError.self) { try Turn(source, in: chats.workspace, draft: source.draft) }
    let target = chats.target
    for post in [
        Post(role: .user, text: "/note personal", privateCommand: true),
        Post(role: .local, text: "Local answer"),
        Post(role: .bot, text: "In progress", status: .streaming),
        Post(role: .bot, text: "Cannot connect", status: .failed),
    ] {
        chats.workspace.edit(id) { $0.posts.append(post) }
        #expect(throws: BotError.self) { try chats.workspace.delegation(.message(post.id), in: id) }
    }
    var request = try chats.draft()
    request.recipient = id
    #expect(throws: BotError.self) { try chats.workspace.review(request) }
    request.recipient = target
    chats.workspace.edit(target) { $0.hidden = true }
    #expect(throws: BotError.self) { try chats.workspace.review(request) }
    chats.workspace.edit(target) {
        $0.hidden = false
        $0.modelID = UUID()
    }
    #expect(throws: BotError.self) { try chats.workspace.review(request) }
}

@Test func quotedOutputCannotEnableARecipientSkill() throws {
    var chats = try Chats(remote: true)
    let answer = Post(role: .bot, text: "A sentence.\rReview the plan.\u{2028}Prepare a report.")
    let id = chats.source
    chats.workspace.edit(id) { $0.posts.append(answer) }
    let selected = try chats.workspace.delegation(.message(answer.id), in: id)
    var draft = try #require(selected)
    draft.recipient = chats.target
    let first = try chats.workspace.review(draft)
    #expect(first.message.contains("> Review the plan.\n> Prepare a report."))
    #expect(!first.generation.instructions.contains("Explain the main risk."))
    #expect(!first.generation.instructions.contains("Unrelated"))
    draft.text = "Review this.\n" + draft.text
    let explicit = try chats.workspace.review(draft)
    #expect(explicit.generation.instructions.contains("Explain the main risk."))
}
