import Foundation
import Testing

@testable import OpenBotCore

@Test func mailAddressMustComeFromItsOwnerAndHeadersStayInert() throws {
    let seed = try #require(
        MailDraft.request(Draft(text: "Draft an email to paul+work@example.org about lunch.")))
    let output = """
        To: unintended@example.net
        Bcc: other@example.net
        **Subject:** Lunch on Tuesday

        Hi Paul,
        Does noon work?
        """
    let result = try seed.filled(with: output).checked()
    #expect(result.recipient == "paul+work@example.org")
    #expect(result.subject == "Lunch on Tuesday")
    #expect(result.body == "Hi Paul,\nDoes noon work?")
    #expect(!result.shareText.contains("example."))
    #expect(
        MailDraft.request(Draft(text: "Write an email to Pat"))?.filled(with: output).recipient.isEmpty == true)
    #expect(MailDraft.request(Draft(text: "What is an email header?")) == nil)
    #expect(MailDraft.request(Draft(text: "Draft an email to Sam", phoneData: "Private details")) == nil)
    #expect(throws: BotError.self) {
        try MailDraft(recipient: "one@example.com,two@example.com", body: "Hi").checked()
    }
    #expect(throws: BotError.self) { try MailDraft(subject: "Hello\nBcc: private", body: "Hi").checked() }
}

private struct MailEngine: Inference {
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        #expect(model == nil)
        #expect(generation.instructions.contains("Subject:"))
        return "Subject: Agenda\n\nHi Jo, here is the plan."
    }
}

@MainActor @Test func editedEmailSurvivesRelaunchWithoutEnteringModelHistory() async throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk, engine: MailEngine())
    let id = try #require(app.state.primaryID)
    app.editDraft(id) { $0.text = "Draft an email to jo@example.org with our plan." }
    try app.send(app.prepare(id, interactive: true))
    await app.operation(id)?.value
    let answer = try #require(app.room(id)?.posts.last)
    let original = try #require(answer.mail)
    #expect(original.recipient == "jo@example.org")
    #expect(original.subject == "Agenda")
    #expect(original.body == "Hi Jo, here is the plan.")
    let changed = MailDraft(recipient: "alternate@example.org", subject: "New time", body: "Local edits only")
    try app.editMail(changed, for: answer.id, replacing: original, in: id)
    #expect(throws: BotError.self) { try app.editMail(changed, for: answer.id, replacing: original, in: id) }
    let reopened = try Workshop(disk: disk, engine: MailEngine())
    #expect(reopened.room(id)?.post(answer.id)?.mail?.body == "Local edits only")
    #expect(reopened.room(id)?.post(answer.id)?.mail?.edited == true)
    reopened.editDraft(id) { $0.text = "Another topic" }
    let next = try reopened.prepare(id, interactive: true)
    let speaker = try #require(next.speakers.first)
    var updated = try #require(reopened.room(id))
    let request = Post(role: .user, text: "Another topic")
    updated.posts.append(request)
    let history = next.generation(in: updated, for: speaker, request: request.id).messages.map(\.text)
    #expect(history.contains(answer.text))
    #expect(
        !history.contains(where: { $0.contains("Local edits only") || $0.contains("alternate@example.org") }))
}

@Test @MainActor func handoffRecordsMailStatusAndRejectsStaleEditsAndSecondHandoffs() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    let draft = MailDraft(subject: "Test", body: "Original words")
    for result in [MailDraft.Handoff.saved, .queued] {
        let post = Post(role: .bot, text: "Original words", mail: draft)
        try app.change { $0.edit(id) { $0.posts.append(post) } }
        try app.handMailToSystem(result, for: post.id, replacing: draft, in: id)
        let saved = try #require(try disk.load().room(id)?.post(post.id)?.mail)
        #expect(saved.handoff == result && saved.body == draft.body)
        #expect(throws: BotError.self) { try app.editMail(draft, for: post.id, replacing: draft, in: id) }
        #expect(throws: BotError.self) { try app.editMail(draft, for: post.id, replacing: saved, in: id) }
        #expect(throws: BotError.self) {
            try app.handMailToSystem(result, for: post.id, replacing: saved, in: id)
        }
        #expect(throws: BotError.self) { try app.discardMail(for: post.id, replacing: saved, in: id) }
    }
}

@Test @MainActor func discardingADraftLeavesTheOriginalReplyAndRemovesOnlyLocalEdits() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    let draft = MailDraft(subject: "Hello", body: "Draft")
    let reply = Post(role: .bot, text: "Draft", mail: draft)
    try app.change { $0.edit(id) { $0.posts.append(reply) } }
    let next = MailDraft(subject: "Tomorrow", body: "Keep separate", edited: true)
    try app.editMail(next, for: reply.id, replacing: draft, in: id)
    #expect(throws: BotError.self) { try app.discardMail(for: reply.id, replacing: draft, in: id) }
    try app.discardMail(for: reply.id, replacing: next, in: id)
    let restored = try #require(try disk.load().room(id)?.post(reply.id))
    #expect(restored.mail == nil && restored.text == "Draft")
}
