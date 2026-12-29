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
