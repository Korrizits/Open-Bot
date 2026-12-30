import Foundation
import Testing

@testable import OpenBotCore

@Test func browserControlsRunOnThePageReachedByThePrecedingLink() throws {
    let intent = try #require(
        WebIntent.suggest(
            Draft(text: "Open example.org and tap Pricing, then expand Annual plans and find “Family”.")))
    #expect(intent.pageLimit == 2)
    #expect(intent.pageCommands == [.expand("Annual plans"), .find("Family")])
    #expect(
        PageInstruction.stages(in: intent.question, route: ["pricing"])
            == [[], [.expand("Annual plans"), .find("Family")]])
    let mixed = "Scroll down, then click Guides, then jump to Hours and tap Calendar, then scroll up."
    #expect(
        PageInstruction.stages(in: mixed, route: ["guides", "calendar"])
            == [[.down], [.section("Hours")], [.up]])
    #expect(PageInstruction.stages(in: mixed, route: ["calendar", "guides"]) == nil)
    #expect(PageInstruction.stages(in: "Tap Pricing and never scroll down", route: ["pricing"]) == nil)
}

@Test func runPageCommandsOnlyOnAnExplicitDestination() throws {
    let open = try #require(
        WebIntent.suggest(
            Draft(
                text:
                    "Open example.org and expand “Hours and rates”, then scroll down and summarize the options."
            )))
    #expect(open.pageCommands == [.expand("Hours and rates"), .down])
    #expect(open.pageLimit == 1)
    #expect(open.address == "https://example.org")
    let focused = try #require(
        WebIntent.suggest(
            Draft(
                text:
                    "Please find \"Upper Trail\" on https://example.org/map and explain the closures.")))
    #expect(focused.pageCommands == [.find("Upper Trail")])
    let section = try #require(
        WebIntent.suggest(
            Draft(
                text:
                    "Go to the section Alerts on www.example.org.")))
    #expect(section.pageCommands == [.section("Alerts")])
    let search = try #require(WebIntent.suggest(Draft(text: "Search for how to expand an accordion")))
    #expect(search.pageCommands.isEmpty)
    let query = try #require(WebIntent.suggest(Draft(text: "Search example.org for scroll down")))
    #expect(query.pageCommands.isEmpty)
    let links = try #require(
        WebIntent.suggest(
            Draft(
                text:
                    "Compare example.org and example.com and expand “Hours”")))
    #expect(links.pageCommands.isEmpty)
}

@Test func pageMotionNeverInterpretsAQuotedProgramOrAnAmbiguousRequest() {
    let noWork = [
        "Do not scroll down", "Try reading it, but don't expand “Hours”",
        "The text says “scroll down and expand the section refunds”",
        "Read this page then never scroll down", "Search for recipes, then expand “Pasta”",
        "Expand “an unfinished title then scroll down", "Expand “Heading” if present",
        "Scroll down then expand “Rates” then scroll up then scroll down",
        "Expand “Rates”\nClick buy", "Go to https://example.org/checkout",
        "Expand https://example.org", "Find information about penguins",
        "Open the attached page and expand \u{202E}secret", "Expand “\(String(repeating:"x",count:121))”",
    ]
    for item in noWork { #expect(PageInstruction.plan(item).isEmpty, "\(item)") }
    #expect(PageInstruction.plan("Expand ‘Hours and rates’") == [.expand("Hours and rates")])
    #expect(PageInstruction.plan("Expand 'Hours and rates'") == [.expand("Hours and rates")])
    #expect(PageInstruction.plan("Scroll down, then scroll to the top.") == [.down, .top])
    #expect(
        PageInstruction.plan("Jump to “Terms and fees, 2027” then scroll to the bottom") == [
            .section("Terms and fees, 2027"), .bottom,
        ])
    #expect(
        PageInstruction.plan("Expand “Dogs and cats” and find “Terms”") == [
            .expand("Dogs and cats"), .find("Terms"),
        ])
    #expect(PageInstruction.plan("Scroll to Fees and scroll up") == [.section("Fees"), .up])
}

@Test func excerptForATargetedHeadingIncludesTheAdjacentAnswer() throws {
    let source =
        String(repeating: "Find the park at exit 31. ", count: 1600)
        + "\nCafé opening hours\nOpen Saturday at 10 AM.\n"
        + String(repeating: "Other information about this park. ", count: 150)
    let url = try #require(URL(string: "https://example.org/map#hours"))
    var trail = BrowserTrail(question: "What should I know about this park?", limit: 1)
    let found = try trail.add(
        page: url, title: "City center", text: source, anchors: [], focus: "Cafe opening hours")
    #expect(found.source.excerpt.hasPrefix("Café opening hours\nOpen Saturday"))
    #expect(found.source.excerpt.count <= 1200)
    #expect(found.source.url.fragment == nil)
    #expect(trail.full)
    let fallback = WebSource.focusedExcerpt("One\nTwo", focus: "missing", question: "One", limit: 5)
    #expect(fallback == WebSource.excerpt(from: "One\nTwo", question: "One", limit: 5))
}
