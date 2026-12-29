import Foundation
import Testing

@testable import OpenBotCore

@Test func websiteSearchUsesOnlyTheOwnersTermsAndAnObservedGetForm() throws {
    let intent = try #require(WebIntent.suggest(Draft(text: "Search www.python.org for C++ & async tasks")))
    let search = try #require(intent.siteSearch)
    #expect(intent.address == "https://www.python.org")
    #expect(intent.pageLimit == 2)
    let target = try #require(URL(string: "https://www.python.org/search/"))
    let result = try search.resultURL(
        page: search.site, form: SearchForm(action: target, method: "get", field: "q"))
    #expect(result.absoluteString == "https://www.python.org/search/?q=C%2B%2B%20%26%20async%20tasks")
    #expect(try WebDestination.citation(result) == target)
    #expect(WebsiteSearch.parse("Visit https://www.python.org and search for asyncio")?.terms == "asyncio")
    #expect(WebsiteSearch.parse("/site www.python.org for Swift")?.terms == "Swift")
    #expect(WebIntent.suggest(Draft(text: "Search for Swift"))?.siteSearch == nil)
    #expect(WebIntent.suggest(Draft(text: "Search www.python.org for Swift", phoneData: "local")) == nil)
}

@Test func websiteSearchNeverSubmitsAnUnobservedFieldOrOffsiteQuery() throws {
    let search = try #require(WebsiteSearch.parse("Search example.org for socks"))
    let redirect = try #require(URL(string: "https://example.net/"))
    let site = try #require(URL(string: "https://example.org/search"))
    for (address, method, field) in [
        ("https://example.net/search", "get", "q"), ("https://example.org/search", "post", "q"),
        ("https://example.org/search", "get", "password"), ("https://example.org/remove", "get", "q"),
        ("https://example.org/search/checkout", "get", "q"),
        ("https://example.org/search?session=1", "get", "q"),
        ("https://user@example.org/search", "get", "q"), ("http://example.org/search", "get", "q"),
        ("https://example.org/api/update", "get", "q"),
    ] {
        let action = try #require(URL(string: address))
        let form = SearchForm(action: action, method: method, field: field)
        #expect(throws: BotError.self) { try search.resultURL(page: search.site, form: form) }
    }
    let form = SearchForm(action: site, method: "get", field: "q")
    #expect(throws: BotError.self) { try search.resultURL(page: redirect, form: form) }
    for invalid in [
        "Search 127.0.0.1 for help", "Search https://example.org/login for id",
        "Search https://example.org/?key=abc for tasks", "Search http://example.org for news",
    ] {
        #expect(WebsiteSearch.parse(invalid) == nil)
    }
}
