import Foundation
import Testing

@testable import OpenBotCore

@Test func sharingBrowserStorageDoesNotInheritPersonalSessionsOrAdmitGuests() throws {
    var state = Workspace()
    let owner = try #require(state.primaryID)
    state.edit(owner) { $0.saveWebsiteData = true }
    let other = Room(name: "Reader", saveWebsiteData: true)
    let outside = Room(name: "Guest")
    let group = Room(name: "Group", isGroup: true)
    let hidden = Room(name: "Private", hidden: true)
    state.rooms += [other, outside, group, hidden]

    #expect(state.sharedWebsiteProfile(for: owner, researcher: nil) == nil)
    #expect(state.personalWebsiteProfile(for: owner, researcher: nil) == owner)
    #expect(state.personalWebsiteProfile(for: owner, researcher: other.id) == nil)
    try state.setSharedBrowserAccess(true, for: owner)
    let profile = try #require(state.sharedWebsiteProfile(for: owner, researcher: nil))
    #expect(!state.rooms.contains { $0.id == profile })
    #expect(state.sharedWebsiteProfile(for: owner, researcher: other.id) == nil)
    try state.setSharedBrowserAccess(true, for: other.id)
    #expect(state.sharedWebsiteProfile(for: owner, researcher: other.id) == profile)
    #expect(state.sharedWebsiteProfile(for: other.id, researcher: nil) == profile)
    #expect(state.sharedWebsiteProfile(for: outside.id, researcher: other.id) == nil)
    #expect(state.sharedWebsiteProfile(for: owner, researcher: outside.id) == nil)
    #expect(throws: BotError.self) { try state.setSharedBrowserAccess(true, for: group.id) }
    #expect(throws: BotError.self) { try state.setSharedBrowserAccess(true, for: hidden.id) }
    #expect(throws: BotError.self) { try state.setSharedBrowserAccess(true, for: UUID()) }

    var restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(state))
    try restored.recover()
    #expect(restored.sharedBrowser == state.sharedBrowser)
    restored.edit(other.id) { $0.hidden = true }
    restored.edit(other.id) { $0.hidden = false }
    #expect(restored.sharedWebsiteProfile(for: owner, researcher: other.id) == nil)
    #expect(restored.personalWebsiteProfile(for: other.id, researcher: nil) == other.id)
    restored.remove(owner)
    #expect(restored.sharedBrowser?.members.isEmpty == true)
    #expect(restored.sharedBrowser?.id == profile)
}

@Test func aSharedBrowserCannotAliasAStoredPersonalProfile() throws {
    var state = Workspace()
    let id = try #require(state.primaryID)
    state.sharedBrowser = SharedBrowser(id: id, members: [id])
    #expect(state.sharedWebsiteProfile(for: id, researcher: nil) == nil)
    #expect(throws: BotError.self) { try state.setSharedBrowserAccess(true, for: id) }
    try state.recover()
    #expect(state.sharedBrowser == nil)
}
