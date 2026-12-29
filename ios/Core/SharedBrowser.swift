import Foundation

// A fresh WebKit profile is deliberately separate from every personal
// profile. Joining shares no existing cookies and copies no browser data.
struct SharedBrowser: Equatable, Codable, Sendable {
    let id: UUID
    var members: Set<UUID> = []
    var keptTabs: SavedTabs?
}

extension Workspace {
    mutating func setSharedBrowserAccess(_ enabled: Bool, for bot: UUID) throws {
        guard enabled else {
            sharedBrowser?.members.remove(bot)
            return
        }
        guard let room = room(bot), !room.isGroup, !room.hidden else {
            throw BotError("Choose an available bot for the shared browser.")
        }
        if sharedBrowser == nil { sharedBrowser = SharedBrowser(id: UUID()) }
        guard let id = sharedBrowser?.id, self.room(id) == nil else {
            throw BotError("The shared browser cannot reuse a chat’s personal website storage.")
        }
        sharedBrowser?.members.insert(bot)
    }

    // Access is checked for the task owner AND researcher. A question sent
    // by a nonmember can never borrow a member's saved sign-in.
    func sharedWebsiteProfile(for owner: UUID, researcher: UUID?) -> UUID? {
        guard let profile = sharedBrowser, room(profile.id) == nil else { return nil }
        for member in [owner, researcher].compactMap({ $0 }) {
            guard profile.members.contains(member), let chat = room(member), !chat.hidden, !chat.isGroup else {
                return nil
            }
        }
        return profile.id
    }

    func personalWebsiteProfile(for owner: UUID, researcher: UUID?) -> UUID? {
        guard researcher == nil, let room = room(owner), !room.hidden, room.saveWebsiteData == true else {
            return nil
        }
        return owner
    }
}
