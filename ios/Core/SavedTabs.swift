import Foundation

/// A list of reviewed HTTPS addresses only. No browser history, credential,
/// title, form values, cookies or per-navigation state enter the workspace.
struct SavedTabs: Equatable, Codable, Sendable {
    let addresses: [URL]
    static let limit = 4
    static let unavailable = BotError("These tabs are no longer available in this browser.")
    static let invalid = BotError(
        "Keep one to four different reading pages. Close empty tabs, sign-in screens and downloads first.")

    init(_ pages: [URL]) throws {
        guard (1...Self.limit).contains(pages.count) else { throw Self.invalid }
        let clean = try pages.map { url -> URL in
            guard PageAnchor.safeLink(url) else { throw Self.invalid }
            let address = try WebDestination.citation(url)
            guard PageAnchor.safeLink(address), !address.path.contains(";"),
                !address.path.contains(":"),
                !address.pathComponents.contains(where: { $0.utf8.count > 160 })
            else { throw Self.invalid }
            return address
        }
        guard Set(clean).count == clean.count else { throw Self.invalid }
        addresses = clean
    }

    func excluding(_ site: String?) -> Self? {
        guard let name = site?.trimmed.lowercased(), !name.isEmpty else { return nil }
        return try? Self(
            addresses.filter { url in
                guard let host = url.host?.lowercased() else { return false }
                return host != name && !host.hasSuffix("." + name)
            })
    }

    var valid: Bool { (try? Self(addresses)) == self }
}

extension Workspace {
    private func accessToTabs(_ profile: UUID, from room: UUID) -> Bool {
        personalWebsiteProfile(for: room, researcher: nil) == profile
            || sharedWebsiteProfile(for: room, researcher: nil) == profile
    }

    func savedTabs(_ profile: UUID, from bot: UUID) -> SavedTabs? {
        guard accessToTabs(profile, from: bot) else { return nil }
        let tabs = profile == bot ? room(bot)?.keptTabs : sharedBrowser?.keptTabs
        guard tabs?.valid == true else { return nil }
        return tabs
    }

    mutating func keepTabs(_ tabs: SavedTabs?, profile: UUID, from bot: UUID, replacing old: SavedTabs?) throws
    {
        guard accessToTabs(profile, from: bot), savedTabs(profile, from: bot) == old, tabs?.valid != false
        else { throw SavedTabs.unavailable }
        if profile == bot { edit(bot) { $0.keptTabs = tabs } } else { sharedBrowser?.keptTabs = tabs }
    }

    /// Clearing the WebKit store also forgets the corresponding addresses.
    /// Offline reading copies and reviewed excerpts have independent lifetimes.
    mutating func forgetTabs(profile: UUID, site: String? = nil) {
        if profile == sharedBrowser?.id {
            let next = sharedBrowser?.keptTabs?.excluding(site)
            sharedBrowser?.keptTabs = next
        } else {
            edit(profile) { chat in chat.keptTabs = chat.keptTabs?.excluding(site) }
        }
    }
}
