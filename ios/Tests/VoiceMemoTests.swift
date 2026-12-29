import Foundation
import Testing

@testable import OpenBotCore

@Test func voiceMemoOnlyRespondsToExplicitRequests() {
    for prompt in [
        "Send me a voice memo of the plan", "Please   record a voice note: take the train",
        "/voice Tell me a story", "Answer with a voice memo.", "Can you reply as a voice memo?",
        "Read this aloud\nHi",
    ] { #expect(VoiceMemo.requested(by: Draft(text: prompt))) }
    for prompt in [
        "", "Don’t send me a voice memo", "What does ‘make a voice memo’ mean?",
        "Tell me how to send a voice note.", "/voicemail", "Send me a voice memorial",
    ] { #expect(!VoiceMemo.requested(by: Draft(text: prompt))) }
}

@Test func voiceMemoNeverPlaysAnIncompleteReplyOrActionCard() throws {
    var post = Post(role: .bot, text: "Trail map.", voiceMemo: true)
    #expect(post.showsMemo)
    for status in [Post.Status.failed, .interrupted, .streaming] {
        post.status = status
        #expect(!post.showsMemo)
    }
    post.status = .done
    post.mail = MailDraft()
    #expect(!post.showsMemo)
    post.mail = nil
    post.role = .local
    #expect(!post.showsMemo)
    post.role = .user
    #expect(!post.showsMemo)
    post.role = .bot
    post.text = "  "
    #expect(!post.showsMemo)
    let old = try JSONEncoder().encode(Post(role: .bot, text: "Before the update"))
    #expect(!String(decoding: old, as: UTF8.self).contains("voiceMemo"))
    #expect(try JSONDecoder().decode(Post.self, from: old).voiceMemo == nil)
}
