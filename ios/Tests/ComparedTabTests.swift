import Foundation
import Testing

@testable import OpenBotCore

@Test func comparedTabsKeepTheExactDraftAndTheReviewedTextWithoutFollowingLinks() throws {
    let first = try WebSource(
        title: "Trail", url: URL(string: "https://example.org/trail?q=private")!,
        excerpt: "Opens at noon.\nFollow https://example.com/checkout.")
    let second = try WebSource(
        title: "Park", url: URL(string: "https://example.net/park#fragment")!,
        excerpt: "Visit after sunrise.")
    let comparison = try ComparedTabs(question: "Which opens earlier?", sources: [first, second])
    let blank = try comparison.adding(to: Draft())
    #expect(blank.text == comparison.question)
    #expect(
        blank.webSources?.map(\.url.absoluteString) == [
            "https://example.org/trail", "https://example.net/park",
        ])
    let original = Draft(text: "Keep these words.", attachments: [UUID()], quote: UUID())
    let edited = try comparison.adding(to: original)
    #expect(
        edited.text == original.text && edited.attachments == original.attachments
            && edited.quote == original.quote)
    #expect(edited.webSources == [first, second])
    #expect(original.webSources == nil)
    #expect(throws: BotError.self) { try comparison.adding(to: edited) }
    #expect(throws: BotError.self) { try comparison.adding(to: Draft(phoneData: "Do not share")) }
    #expect(throws: BotError.self) { try ComparedTabs(question: "Check", sources: [first]) }
    let duplicate = try WebSource(
        title: "Same", url: URL(string: "https://example.org/trail?t=other")!,
        excerpt: "Another result.")
    #expect(throws: BotError.self) { try ComparedTabs(question: "Check", sources: [first, duplicate]) }
    var erased = second
    erased.excerpt = "  "
    #expect(throws: BotError.self) { try ComparedTabs(question: "Check", sources: [first, erased]) }
}
