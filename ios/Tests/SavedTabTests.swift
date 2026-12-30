import Foundation
import Testing

@testable import OpenBotCore

@Test func onlyReviewedReadingAddressesAreSavedAndOldQueriesStayOffDisk() throws {
    let original = try #require(URL(string: "https://news.example.org/a?q=private-search#section"))
    let pages = try SavedTabs([original, URL(string: "https://example.net/b")!])
    #expect(pages.addresses.map(\.absoluteString) == ["https://news.example.org/a", "https://example.net/b"])
    let encoded = String(decoding: try JSONEncoder().encode(pages), as: UTF8.self)
    #expect(!encoded.contains("private-search"))
    #expect(!encoded.contains("section"))
    #expect(throws: BotError.self) { try SavedTabs([]) }
    #expect(throws: BotError.self) { try SavedTabs([original, pages.addresses[0]]) }
    #expect(throws: BotError.self) { try SavedTabs((0..<5).map { URL(string: "https://example.org/\($0)")! }) }
    for item in [
        "https://example.org/login", "https://example.org/revoke", "https://example.org/download.pdf",
        "https://example.org/start?token=private", "https://example.org/auth?code=one",
        "https://example.org/route;sid=secret", "https://example.org/log-out",
        "file:///example.txt", "http://example.org/", "https://127.0.0.1/", "https://user@example.org/",
    ] {
        let url = try #require(URL(string: item))
        #expect(throws: BotError.self) { try SavedTabs([url]) }
    }
    let injected = try JSONDecoder().decode(
        SavedTabs.self, from: Data(#"{"addresses":["https://example.org/?code=q"]}"#.utf8))
    #expect(!injected.valid)
}

@Test func tabsSurviveRelaunchOnlyForTheSelectedProfileAndItsCurrentMembers() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    var state = Workspace()
    let id = try #require(state.primaryID)
    let other = Room(name: "Research assistant", saveWebsiteData: true)
    state.rooms.append(other)
    let personal = try SavedTabs([URL(string: "https://example.org/menu")!])
    let shared = try SavedTabs([URL(string: "https://example.net/prices")!])
    #expect(throws: BotError.self) { try state.keepTabs(personal, profile: id, from: id, replacing: nil) }
    state.edit(id) { $0.saveWebsiteData = true }
    try state.keepTabs(personal, profile: id, from: id, replacing: nil)
    try state.setSharedBrowserAccess(true, for: id)
    let profile = try #require(state.sharedBrowser?.id)
    try state.keepTabs(shared, profile: profile, from: id, replacing: nil)
    #expect(state.savedTabs(profile, from: other.id) == nil)
    try state.setSharedBrowserAccess(true, for: other.id)
    try disk.save(state)
    var restored = try disk.load()
    #expect(restored.savedTabs(id, from: id) == personal)
    #expect(restored.savedTabs(profile, from: other.id) == shared)
    #expect(restored.savedTabs(id, from: other.id) == nil)
    #expect(try restored.duplicate(id).keptTabs == nil)
    #expect(throws: BotError.self) {
        try restored.keepTabs(nil, profile: profile, from: id, replacing: personal)
    }
    try restored.setSharedBrowserAccess(false, for: other.id)
    #expect(restored.savedTabs(profile, from: other.id) == nil)
    #expect(throws: BotError.self) {
        try restored.keepTabs(nil, profile: profile, from: other.id, replacing: shared)
    }
    restored.edit(id) { $0.saveWebsiteData = false }
    #expect(restored.savedTabs(id, from: id) == nil)
    restored.edit(id) { $0.saveWebsiteData = true }
    #expect(restored.savedTabs(id, from: id) == personal)
    #expect(restored.savedTabs(profile, from: id) == shared)
}

@Test func clearingASiteForgetsSubdomainsOnlyWithinThatStore() throws {
    var state = Workspace()
    let host = try #require(state.primaryID)
    state.edit(host) { $0.saveWebsiteData = true }
    try state.setSharedBrowserAccess(true, for: host)
    let profile = try #require(state.sharedBrowser?.id)
    let sites = try SavedTabs(
        ["example.org", "www.example.org", "notexample.org", "example.com"].map {
            URL(string: "https://\($0)/article")!
        })
    for id in [host, profile] { try state.keepTabs(sites, profile: id, from: host, replacing: nil) }
    state.forgetTabs(profile: profile, site: "EXAMPLE.ORG")
    #expect(
        state.savedTabs(profile, from: host)?.addresses.compactMap(\.host) == ["notexample.org", "example.com"])
    #expect(state.savedTabs(host, from: host) == sites)
    state.forgetTabs(profile: profile)
    #expect(state.savedTabs(profile, from: host) == nil)
    try state.keepTabs(nil, profile: host, from: host, replacing: sites)
    #expect(state.savedTabs(host, from: host) == nil)
}
