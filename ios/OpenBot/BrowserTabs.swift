import SwiftUI
import WebKit

/// Tabs belong to one presentation, never to the whole app. A private
/// store is shared only within the current window and is released on exit.
@MainActor @Observable final class BrowserTabs {
    static let maximum = SavedTabs.limit
    private var deferred: [UUID: URL] = [:]
    private(set) var selected: ResearchBrowser
    private(set) var others: [ResearchBrowser] = []
    var all: [ResearchBrowser] { [selected] + others }
    var canOpen: Bool { others.count + 1 < Self.maximum }

    init(profile: UUID? = nil) { selected = ResearchBrowser(profile: profile) }

    var empty: Bool { others.isEmpty && selected.address == nil && !selected.loading }
    var readyToCompare: Bool {
        all.filter { $0.readable && !$0.loading && $0.failure == nil }.count > 1
    }

    func address(for tab: ResearchBrowser) -> URL? {
        deferred[tab.tabID] ?? tab.currentURL ?? tab.address
    }

    func snapshot() throws -> SavedTabs {
        guard let profile = selected.profile else { throw SavedTabs.unavailable }
        return try SavedTabs(
            all.map { tab in
                guard tab.profile == profile,
                    deferred[tab.tabID] != nil || (tab.readable && !tab.loading && tab.failure == nil),
                    let url = address(for: tab)
                else { throw SavedTabs.invalid }
                return url
            })
    }

    // A restored tab starts making network requests only when selected.
    // A new sheet, switching profiles or reading this list never visits a site.
    func reopen(_ group: SavedTabs, profile: UUID) throws {
        guard group.valid, empty, profile == selected.profile, let first = group.addresses.first else {
            throw SavedTabs.unavailable
        }
        for url in group.addresses.dropFirst() {
            let tab = ResearchBrowser(profile: profile, sharingSessionWith: selected)
            others.append(tab)
            deferred[tab.tabID] = url
        }
        selected.visit(first)
    }

    private func activate() {
        if let url = deferred.removeValue(forKey: selected.tabID) { selected.visit(url) }
    }

    func reset(profile: UUID?) {
        all.forEach { $0.stop() }
        others = []
        deferred.removeAll()
        selected = ResearchBrowser(profile: profile)
    }

    func select(_ next: ResearchBrowser) {
        guard next !== selected, others.contains(where: { $0 === next }) else { return }
        park()
        others.removeAll { $0 === next }
        selected = next
        activate()
    }

    private func park() {
        selected.page.pauseAllMediaPlayback()
        if selected.loading { selected.stop() }
        others.insert(selected, at: 0)
    }

    func add() {
        guard canOpen else { return }
        let next = ResearchBrowser(profile: selected.profile, sharingSessionWith: selected)
        park()
        selected = next
    }

    func close(_ tab: ResearchBrowser) {
        guard all.contains(where: { $0 === tab }) else { return }
        tab.stop()
        deferred.removeValue(forKey: tab.tabID)
        if selected === tab {
            if others.isEmpty {
                selected = ResearchBrowser(profile: tab.profile)
            } else {
                selected = others.removeFirst()
                activate()
            }
        } else {
            others.removeAll { $0 === tab }
        }
    }
}

struct BrowserTabsSheet: View {
    let tabs: BrowserTabs
    let saved: [Document]
    let roomID: UUID
    let original: Draft?
    let compare: (InspectedPages) -> Void
    let reopened: () -> Void
    let select: (ResearchBrowser) -> Void
    let add: () -> Void
    let close: (ResearchBrowser) -> Void
    let read: (Document) -> Void
    @Environment(\.dismiss) private var dismiss

    private func tabTitle(_ tab: ResearchBrowser) -> String {
        if let title = (tab.pdf?.title ?? tab.page.title)?.trimmed, !title.isEmpty {
            return String(title.prefix(180))
        }
        return tabs.address(for: tab)?.host ?? "New tab"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(tabs.all, id: \.tabID) { tab in
                        HStack(spacing: 13) {
                            Button {
                                select(tab)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: tab === tabs.selected ? "checkmark.circle.fill" : "globe")
                                        .foregroundStyle(tab === tabs.selected ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: tabTitle(tab))
                                            .font(.body.weight(.medium)).lineLimit(2)
                                        if let host = tabs.address(for: tab)?.host, host != tabTitle(tab) {
                                            Text(verbatim: host).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }.contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("web.tab")
                            Button {
                                close(tab)
                            } label: {
                                Image(systemName: "xmark").frame(width: 40, height: 44)
                            }
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Close \(tabs.address(for: tab)?.host ?? "new tab")")
                        }
                        .buttonStyle(.plain)
                    }
                    Button("New tab", systemImage: "plus", action: add)
                        .disabled(!tabs.canOpen).accessibilityIdentifier("web.tab.add")
                    if let original, tabs.readyToCompare, original.phoneData == nil, !original.hasWebSources {
                        NavigationLink {
                            CompareBrowserTabs(tabs: tabs, original: original, add: compare)
                        } label: {
                            Label("Compare tabs", systemImage: "rectangle.split.2x1")
                        }.accessibilityIdentifier("web.tabs.compare")
                    }
                } header: {
                    Text(tabs.selected.profile == nil ? "Private tabs" : "Open tabs")
                } footer: {
                    Text("Up to four tabs share this session. Closing the browser closes all tabs.")
                }
                if let profile = tabs.selected.profile {
                    KeepBrowserTabs(tabs: tabs, profile: profile, owner: roomID, reopened: reopened)
                }
                Section {
                    ForEach(saved) { file in
                        Button {
                            read(file)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: String(file.name.dropLast(4))).lineLimit(2)
                                HStack {
                                    Text(verbatim: file.webAddress?.host ?? "")
                                    Spacer()
                                    Text(file.date, style: .date)
                                }.font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("web.offline")
                    }
                    if saved.isEmpty {
                        Text("Open a page and choose Save for offline from Browser settings.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Saved for offline")
                } footer: {
                    Text(
                        "Open a saved copy to choose passages without revisiting the website. Manage these text files in the chat’s Files list."
                    )
                }
            }
            .navigationTitle("Tabs").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("web.tabs.done")
                }
            }
        }
    }
}
