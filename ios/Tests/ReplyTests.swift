import Foundation
import Testing

@testable import OpenBotCore

@Test func cardsUseOnlyExplicitWebDestinations() throws {
    let references = SiteReference.links(
        in: """
            See [maps](https://example.org/trail-map), then the same https://example.org/trail-map.
            Another (https://guide.example.org/walk_(park)) and http://more.example.org/.
            """)
    #expect(references.map(\.host) == ["example.org", "guide.example.org"])
    #expect(references.first?.title == "trail map")
    #expect(references.last?.url.path == "/walk_(park)")
    #expect(SiteReference.links(in: "openbot-live://session/fake file:///tmp/a.txt example.com").isEmpty)
    let source = try #require(URL(string: "https://example.org/"))
    var target = try #require(URLComponents(url: source, resolvingAgainstBaseURL: false))
    target.user = "author"
    let embedded = try #require(target.url)
    #expect(SiteReference(embedded) == nil)
    #expect(SiteReference.links(in: embedded.absoluteString).isEmpty)
    let tooLong = "https://example.org/" + String(repeating: "a", count: 4096)
    #expect(SiteReference.links(in: tooLong).isEmpty)
}

@Test func exportUsesOnlyTheFinishedResponse() {
    let text = String(repeating: "Review the trail. 🌅\n", count: 7)
    var reply = Post(role: .bot, text: text)
    #expect(ReplyContents.card(reply)?.text == text)
    #expect(ReplyContents.card(reply)?.byteCount == text.utf8.count)
    reply.status = .streaming
    #expect(ReplyContents.card(reply) == nil)
    reply.status = .interrupted
    #expect(ReplyContents.card(reply) == nil)
    reply.status = .done
    reply.role = .user
    #expect(ReplyContents.card(reply) == nil)
    reply.role = .local
    #expect(ReplyContents.card(reply)?.title == "Offline result")
    reply.text = "Done."
    #expect(ReplyContents.card(reply) == nil)
    #expect(ReplyContents(reply).text == "Done.")
}

@Test func routineFileCardNamesComeOnlyFromTheSavedSchedule() throws {
    let receipt = RoutineReceipt(
        routineID: UUID(), name: "../../旅行.計画/\u{202e}abc ", scheduled: nil, expected: 1)
    let content = "1. **Pack** a raincoat\n2. Pick up lunch"
    let result = Post(role: .bot, text: content, routine: receipt)
    let card = try #require(ReplyContents.card(result))
    #expect(card.title == "旅行 計画 abc")
    #expect(card.text == content)
    #expect(ReplyContents.card(Post(role: .user, text: content, routine: receipt)) == nil)
    let raw = RoutineReceipt(routineID: UUID(), name: "..///.. ", scheduled: nil, expected: 1)
    #expect(ReplyContents.card(Post(role: .local, text: "OK", routine: raw))?.title == "Routine result")
}
