import SwiftUI
import WebKit

/// Tabs belong to one presentation, never to the whole app. A private
/// store is shared only within the current window and is released on exit.
@MainActor @Observable final class BrowserTabs {
    static let maximum = 4
    private(set) var selected: ResearchBrowser
    private(set) var others: [ResearchBrowser] = []
    var all: [ResearchBrowser] { [selected] + others }
    var canOpen: Bool { others.count + 1 < Self.maximum }

    init(profile: UUID? = nil) { selected = ResearchBrowser(profile: profile) }

    func reset(profile: UUID?) {
        all.forEach { $0.stop() }
        others = []
        selected = ResearchBrowser(profile: profile)
    }

    func select(_ next: ResearchBrowser) {
        guard next !== selected, others.contains(where: { $0 === next }) else { return }
        park()
        others.removeAll { $0 === next }
        selected = next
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
        if selected === tab {
            if others.isEmpty {
                selected = ResearchBrowser(profile: tab.profile)
            } else {
                selected = others.removeFirst()
            }
        } else {
            others.removeAll { $0 === tab }
        }
    }
}

struct BrowserTabsSheet: View {
    let tabs: BrowserTabs
    let saved: [Document]
    let select: (ResearchBrowser) -> Void
    let add: () -> Void
    let close: (ResearchBrowser) -> Void
    let read: (Document) -> Void
    @Environment(\.dismiss) private var dismiss

    private func tabTitle(_ tab: ResearchBrowser) -> String {
        if let title = (tab.pdf?.title ?? tab.page.title)?.trimmed, !title.isEmpty {
            return String(title.prefix(180))
        }
        return tab.address?.host ?? "New tab"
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
                                        if let host = tab.address?.host, host != tabTitle(tab) {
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
                            .accessibilityLabel("Close \(tab.address?.host ?? "new tab")")
                        }
                        .buttonStyle(.plain)
                    }
                    Button("New tab", systemImage: "plus", action: add)
                        .disabled(!tabs.canOpen).accessibilityIdentifier("web.tab.add")
                } header: {
                    Text(tabs.selected.profile == nil ? "Private tabs" : "Tabs in this chat")
                } footer: {
                    Text("Up to four tabs share this session. Closing the browser closes all tabs.")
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
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
