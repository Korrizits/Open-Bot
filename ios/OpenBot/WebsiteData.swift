import SwiftUI
import WebKit

// Only the unprivileged display name and storage categories are visible.
// This panel never reads a cookie value or passes site records to a bot.
@MainActor struct StoredWebsite: Identifiable {
    let id: String
    let records: [WKWebsiteDataRecord]

    var summary: String {
        let data = records.reduce(into: Set<String>()) { $0.formUnion($1.dataTypes) }
        var details: [String] = []
        if data.contains(WKWebsiteDataTypeCookies) { details.append("Cookies") }
        if !data.isDisjoint(with: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]) {
            details.append("Cache")
        }
        if !data.subtracting([
            WKWebsiteDataTypeCookies, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache,
        ]).isEmpty {
            details.append("Site storage")
        }
        return details.joined(separator: " · ")
    }

    static func list(in store: WKWebsiteDataStore) async -> [Self] {
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        return Dictionary(grouping: records, by: \.displayName)
            .map { Self(id: $0.key, records: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    func remove(from store: WKWebsiteDataStore) async {
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records)
    }
}

struct WebsiteData: View {
    @Binding var presented: Bool
    let store: WKWebsiteDataStore
    var shared = false
    let clear: @MainActor (StoredWebsite) async -> Void
    @State private var records: [StoredWebsite]?
    @State private var selection: StoredWebsite?
    @State private var busy = false
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let records {
                        if records.isEmpty {
                            Label("No saved website data", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary).accessibilityIdentifier("web.noData")
                        }
                        ForEach(records.filter { query.isEmpty || $0.id.localizedStandardContains(query) }) {
                            site in
                            HStack(spacing: 12) {
                                Image(systemName: "globe").font(.title3).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: site.id).font(.body.weight(.medium))
                                    Text(site.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    selection = site
                                } label: {
                                    Label("Remove \(site.id)", systemImage: "trash")
                                        .labelStyle(.iconOnly).frame(minWidth: 42, minHeight: 42)
                                }.buttonStyle(.borderless)
                            }
                        }
                    } else {
                        ProgressView("Reading website data…")
                    }
                } header: {
                    Text(shared ? "Saved in the shared browser" : "Saved by this chat")
                } footer: {
                    Text(
                        shared
                            ? "Removing a site signs all participating bots out of this shared session. Safari and personal sessions stay separate."
                            : "Removing a site may sign you out here. Safari, other chats and saved excerpts stay unchanged."
                    )
                }
            }
            .navigationTitle("Website data").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Website")
            .disabled(busy).interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presented = false }.disabled(busy).accessibilityIdentifier("web.data.done")
                }
            }
            .task { records = await StoredWebsite.list(in: store) }
            .confirmationDialog(
                "Remove \(selection?.id ?? "this site")?",
                isPresented: .hasValue($selection), titleVisibility: .visible, presenting: selection
            ) { site in
                Button("Remove website data", role: .destructive) {
                    busy = true
                    Task {
                        await clear(site)
                        records = await StoredWebsite.list(in: store)
                        busy = false
                    }
                }
            } message: { _ in
                Text("This closes the page and clears this site’s cookies, storage and cache.")
            }
        }
    }
}
