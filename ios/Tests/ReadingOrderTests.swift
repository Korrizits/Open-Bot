import Foundation
import Testing

@testable import OpenBotCore

@Test func readingOrderIsBoundedAndRemovesRawLinksFromThePrompt() throws {
    let request = Draft(
        text: "Please compare 🌎 https://example.org/a?ref=one\nand https://example.net/b#id for cost.")
    let intent = try #require(WebIntent.suggest(request))
    let order = try #require(intent.readingOrder)
    #expect(intent.address == order.pages[0].absoluteString)
    #expect(order.pages[0].absoluteString == "https://example.org/a?ref=one")
    #expect(order.next(after: 1)?.absoluteString == "https://example.net/b#id")
    #expect(order.next(after: 2) == nil)
    #expect(intent.pageLimit == 2)
    #expect(order.question == "compare 🌎 source [1] and source [2] for cost.")
    var trail = BrowserTrail(question: order.question, limit: intent.pageLimit)
    for (index, url) in order.pages.enumerated() {
        _ = try trail.add(page: url, title: "Page \(index)", text: "cost: \(index)", anchors: [])
    }
    let attached = try trail.draft(updating: request)
    #expect(attached.text == order.question)
    #expect(
        attached.webSources?.map(\.url.absoluteString) == ["https://example.org/a", "https://example.net/b"])
    #expect(attached.webSources?.count == 2)
}

@Test func linksBeforeAQuestionRetainTheOwnersInstructions() throws {
    let request = try ReadingOrder.parse("https://example.org https://example.net Which is cheaper?")
    let order = try #require(request)
    #expect(order.question == "source [1] source [2] Which is cheaper?")
    let links = try ReadingOrder.parse("https://example.org and https://example.net")
    let bare = try #require(links)
    #expect(bare.question == "Compare and summarize these sources.")
}

@Test func readingOrderRejectsMixedOrSensitiveDestinationsAndOrdinaryTextDoesNotBrowse() throws {
    for link in [
        "http://example.net", "https://localhost", "https://example.net/log-out",
        "https://example.org/?sid=one", "https://example.org/?ref=two", "https://example.net/checkout",
    ] {
        let message = Draft(text: "Compare https://example.org/ with \(link)")
        let intent = try #require(WebIntent.suggest(message))
        #expect(intent.invalidLinks != nil && intent.address.isEmpty)
        #expect(intent.readingOrder == nil && intent.requiresDraft(message))
        let workspace = Workspace()
        #expect(throws: BotError.self) { try Turn(workspace.rooms[0], in: workspace, draft: message) }
    }
    let list = (1...5).map { "https://example.org/\($0)" }.joined(separator: "\n")
    #expect(WebIntent.suggest(Draft(text: "Read\n" + list))?.invalidLinks != nil)
    #expect(WebIntent.suggest(Draft(text: "I like https://example.org and https://example.net")) == nil)
    #expect(WebIntent.suggest(Draft(text: "/note https://example.org https://example.net")) == nil)
}

@Test func readingOrderFollowsTheBotAssignmentButNeverAWebsiteInstruction() throws {
    var workspace = Workspace()
    let bot = Room(name: "Robin")
    workspace.rooms.append(bot)
    var lead = workspace.rooms[0]
    lead.draft = Draft(text: "Ask Robin to compare https://example.org and https://example.net")
    let routing = try BotMention.resolve(lead.draft, from: lead, in: workspace)
    let request = try #require(routing)
    let assigned = try WebIntent.assigned(request, from: lead, in: workspace)
    #expect(assigned?.researcher?.id == bot.id)
    #expect(assigned?.readingOrder?.pages.count == 2)
    #expect(assigned?.pageLimit == 2)
    #expect(assigned?.question.contains("example.net") == false)
}
