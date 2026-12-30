import Foundation
import Testing

@testable import OpenBotCore

@Test func webPhrasingRecognizesNaturalBrowserPromptsAndHidesQueries() throws {
    for message in [
        "Can you please get the web content from example.org/news?ref=123",
        "Please could you open (example.org/news?ref=123)?",
        "Would you use your browser to find example.org/news?ref=123",
        "/read example.org/news?ref=123", "example.org/news?ref=123",
        "What does example.org/news?ref=123 say about coffee?",
    ] {
        let intent = try #require(WebIntent.suggest(Draft(text: message)))
        #expect(intent.address == "https://example.org/news?ref=123")
        #expect(!intent.question.contains("123"))
        #expect(!intent.question.contains("example.org"))
    }
    let links = WebPhrasing.addresses(in: "Review (https://en.wikipedia.org/wiki/Swift_(bird)).")
    #expect(links.map(\.value) == ["https://en.wikipedia.org/wiki/Swift_(bird)"])
}

@Test func webPhrasingLeavesOrdinaryMessagesAndSensitiveDraftsAlone() {
    for text in [
        "We like example.org.", "Read notes.pdf", "Please read sample.swift",
        "Check inbox@example.org", "Open file:///tmp/notes.txt", "Check 127.0.0.1",
        "Open example.org:444", "Look at notes.txt", "example.local", "help@site.org",
        "Read foo.nip.io", "Look at example.org\nin this quotation", "hello.edge",
    ] {
        #expect(WebIntent.suggest(Draft(text: text)) == nil)
    }
    let title = "Please open example.org"
    #expect(WebIntent.suggest(Draft(text: title, phoneData: "private")) == nil)
    #expect(WebIntent.suggest(Draft(text: title, attachments: [UUID()])) == nil)
}

@Test func webPhrasingKeepsComparisonsAndSiteQueriesSeparate() throws {
    let pages = try #require(
        WebIntent.suggest(
            Draft(
                text:
                    "Could you use your browser to compare 🌙 example.org and example.net/places?tag=2025 for me?"
            )))
    #expect(
        pages.readingOrder?.pages.map(\.absoluteString) == [
            "https://example.org", "https://example.net/places?tag=2025",
        ])
    #expect(pages.question == "compare 🌙 source [1] and source [2] for me?")
    #expect(WebIntent.suggest(Draft(text: "Compare example.org with http://example.net"))?.invalidLinks != nil)
    #expect(
        WebIntent.suggest(Draft(text: "Please compare example.org/a?one and example.org/a?two"))?.invalidLinks
            != nil)
    #expect(WebIntent.suggest(Draft(text: "Could you search example.org for me"))?.siteSearch?.terms == "me")
    #expect(WebIntent.suggest(Draft(text: "Use the browser to find new places"))?.address == "new places")
    #expect(WebIntent.suggest(Draft(text: "Please research online about the Moon"))?.address == "the Moon")
}

@Test func webPhrasingHonorsOnePageConstraintsBeforeConsideringMoreLinks() throws {
    for request in [
        "Read only example.org", "Open example.org and don't follow any links",
        "Read example.org without opening links", "Summarize example.org but do not click any link",
        "Can you check example.org and don’t follow links?", "Get data from example.org. No other pages.",
    ] {
        let task = try #require(WebIntent.suggest(Draft(text: request)))
        #expect(task.pageLimit == 1)
        #expect(WebPhrasing.stayOnPage(task.question))
    }
    let follow = try #require(WebIntent.suggest(Draft(text: "Follow the hiking map link on example.org")))
    #expect(follow.pageLimit == 2)
    #expect(BrowserObservation.namedLinks(in: follow.question) == ["hiking map"])
    #expect(follow.address == "https://example.org")
    #expect(!WebPhrasing.stayOnPage(follow.question))
    #expect(!WebPhrasing.stayOnPage("Check the following sites without a summary."))
}
