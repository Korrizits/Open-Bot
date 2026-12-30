import SwiftUI

/// Saving is a separate, explicit step from opting into website data.
struct KeepBrowserTabs: View {
    let tabs: BrowserTabs
    let profile: UUID
    let owner: UUID
    let reopened: () -> Void
    @Environment(Workshop.self) private var app
    @State private var problem: String?
    @State private var removing: SavedTabs?

    private var kept: SavedTabs? { app.state.savedTabs(profile, from: owner) }
    private var shared: Bool { profile != owner }

    var body: some View {
        Section {
            if let kept {
                addresses(kept)
                if tabs.empty {
                    Button("Reopen tabs", systemImage: "arrow.up.forward.app") {
                        do {
                            guard app.state.savedTabs(profile, from: owner) == kept else {
                                throw SavedTabs.unavailable
                            }
                            try tabs.reopen(kept, profile: profile)
                            reopened()
                        } catch { problem = error.localizedDescription }
                    }.accessibilityIdentifier("web.tabs.restore")
                }
            }
            if !tabs.empty {
                Button {
                    do {
                        guard tabs.selected.profile == profile else { throw SavedTabs.unavailable }
                        let snapshot = try tabs.snapshot()
                        let previous = kept
                        try app.change {
                            try $0.keepTabs(snapshot, profile: profile, from: owner, replacing: previous)
                        }
                    } catch { problem = error.localizedDescription }
                } label: {
                    Label(kept == nil ? "Save open tabs" : "Update saved tabs", systemImage: "bookmark")
                }.accessibilityIdentifier("web.tabs.save")
            }
            if let kept {
                Button("Forget saved tabs", systemImage: "trash", role: .destructive) { removing = kept }
                    .accessibilityIdentifier("web.tabs.forget")
            }
        } header: {
            Text(shared ? "Saved in shared browser" : "Saved for this chat")
        } footer: {
            if !tabs.empty {
                Text("Saving keeps website addresses without query strings or fragments and replaces any previous list.")
                if shared {
                    Text("Bots with shared browser access can reopen these paths.")
                }
            }
            if kept != nil {
                Text(
                    tabs.empty
                        ? "The first tab opens now. Other pages load when you select them. Sign-ins can expire."
                        : "Reopen the browser with an empty tab to restore this list. You can save a new set at any time."
                )
            } else {
                Text("Save website addresses to pick up later. This is separate from offline copies.")
            }
        }
        .confirmationDialog(
            "Forget the saved addresses?", isPresented: .hasValue($removing), titleVisibility: .visible,
            presenting: removing
        ) { original in
            Button("Forget tabs", role: .destructive) {
                do {
                    try app.change { try $0.keepTabs(nil, profile: profile, from: owner, replacing: original) }
                } catch { problem = error.localizedDescription }
            }
        } message: { _ in
            Text(
                shared
                    ? "This forgets the saved list for every bot in this browser. Open tabs stay open."
                    : "Open tabs and sign-ins stay in this browser.")
        }
        .problem($problem)
    }

    private func addresses(_ set: SavedTabs) -> some View {
        ForEach(set.addresses, id: \.self) { url in
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: url.host ?? "Website").font(.subheadline.weight(.medium))
                Text(verbatim: url.absoluteString).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine).accessibilityIdentifier("web.tabs.address")
        }
    }
}
