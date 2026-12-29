import Foundation
import Testing

@testable import OpenBotCore

private struct Addresses {
    let state: Workspace
    let sender = Room(name: "Scout")
    let short = Room(name: "Sam")
    let editor = Room(name: "Sam Lee")
    let hidden = Room(name: "Sam Lee Jr", hidden: true)

    init() {
        var workspace = Workspace()
        workspace.rooms = [
            sender, short, editor, hidden,
            Room(name: "Editors", isGroup: true, members: [short.id, editor.id]),
        ]
        state = workspace
    }

    func resolve(_ prompt: String) throws -> BotMention? {
        try BotMention.resolve(Draft(text: prompt), from: sender, in: state)
    }
}

@Test func privateMentionsPreserveTextAndPreferFullNames() throws {
    let contacts = Addresses()
    let request = BotMention(recipient: contacts.editor.id, question: "Review Plan A")
    for prompt in [
        "@Sam Lee Review Plan A", "@sam lee: Review Plan A", "Review Plan A @Sam Lee",
        "Ask @Sam Lee to Review Plan A", "Please have Sam Lee Review Plan A",
        "Could you please ask Sam Lee to Review Plan A", "Can you message @Sam Lee, Review Plan A",
    ] {
        #expect(try contacts.resolve(prompt) == request)
    }
    #expect(try contacts.resolve("@sam!")?.recipient == contacts.short.id)
    #expect(try contacts.resolve("Have Sam review this")?.question == "review this")
    #expect(try contacts.resolve("@Sam Lee")?.question.isEmpty == true)
}

@Test func privateMentionsIgnoreQuotesCommandsAndAmbiguousProse() throws {
    let contacts = Addresses()
    for prompt in [
        "Try a@sam.com", "See https://example.org/@Sam", "Build \u{60}@Sam\u{60} for me",
        "> @Sam is quoted\nMy comment", "Have Sam and Jenny met?", "Have Sam's papers arrived?",
        "/note ask @Sam tomorrow", "Remember I work with @Sam", "Explain this @unrelated handle",
    ] {
        #expect(try contacts.resolve(prompt) == nil)
    }
    let instruction = "What changed?\n> @Sam is quoted\n\n@Sam Lee"
    #expect(try contacts.resolve(instruction)?.recipient == contacts.editor.id)
}

@Test func privateMentionsFailClosedAndKeepGroupRouting() throws {
    let contacts = Addresses()
    for prompt in [
        "@Scout answer", "@Sam Lee Jr help", "@Editors review", "@Sam check @Sam Lee",
        "@everyone answer", "@Sam.not-a-bot please", "@Unknown answer", "Ask @Unknown to help",
    ] {
        #expect(throws: BotError.self) { try contacts.resolve(prompt) }
    }
    let group = try #require(contacts.state.rooms.last)
    let groupDraft = Draft(text: "@Sam Lee and @Sam")
    #expect(try BotMention.resolve(groupDraft, from: group, in: contacts.state) == nil)
    #expect(
        try Turn(group, in: contacts.state, draft: groupDraft).speakers.map(\.id)
            == [contacts.editor.id, contacts.short.id])
}

@Test func mentionCompletionOnlyOffersOtherVisibleBots() {
    let contacts = Addresses()
    var sender = contacts.sender
    sender.draft.text = "Ask @sam l"
    let choices = BotMention.suggestions(in: sender, workspace: contacts.state)
    #expect(choices.map(\.id) == [contacts.editor.id])
    #expect(choices.first?.replacement == "Ask @Sam Lee ")
    sender.draft.text = "@"
    #expect(
        Set(BotMention.suggestions(in: sender, workspace: contacts.state).map(\.id))
            == [contacts.editor.id, contacts.short.id])
    for value in ["ask@sa", "> @sa", "/note @sa", "@Sam Lee "] {
        sender.draft.text = value
        #expect(BotMention.suggestions(in: sender, workspace: contacts.state).isEmpty)
    }
}
