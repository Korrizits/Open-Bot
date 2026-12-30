import SwiftUI

/// Bind every extraction to a tab, navigation and profile. A login or another
/// navigation invalidates the whole comparison, including earlier excerpts.
struct InspectedTab: Identifiable, Equatable {
    let document: WebDocument
    let profile: UUID?
    var id: UUID { document.id }
    var site: URL { document.url }

    @MainActor init?(_ tab: ResearchBrowser) {
        guard tab.readable, !tab.loading, tab.failure == nil, let url = tab.currentURL,
            WebDestination.allows(url)
        else { return nil }
        document = WebDocument(id: tab.tabID, url: url, revision: tab.epoch)
        profile = tab.profile
    }

    @MainActor func current(in tabs: BrowserTabs) throws -> ResearchBrowser {
        guard tabs.selected.profile == profile, let tab = tabs.all.first(where: { $0.tabID == id }),
            InspectedTab(tab) == self
        else {
            throw BotError("A tab changed. Choose the pages again.")
        }
        return tab
    }
}

@MainActor struct InspectedPages {
    let selection: [InspectedTab]
    let comparison: ComparedTabs

    func validate(in tabs: BrowserTabs) throws {
        guard selection.count == comparison.sources.count else { throw SavedTabs.unavailable }
        for (item, source) in zip(selection, comparison.sources) {
            _ = try item.current(in: tabs)
            guard try WebDestination.citation(item.site) == source.url else { throw SavedTabs.unavailable }
        }
    }

    static func inspect(_ selection: [InspectedTab], in tabs: BrowserTabs, question: String) async throws
        -> Self
    {
        let request = try question.checked("a question about the pages", limit: 2_000)
        guard (2...SavedTabs.limit).contains(selection.count),
            Set(selection.map(\.id)).count == selection.count
        else {
            throw BotError("Choose two to four different tabs.")
        }
        var pages = [WebSource]()
        for item in selection {
            try Task.checkCancellation()
            let tab = try item.current(in: tabs)
            let page = try await tab.capture()
            _ = try item.current(in: tabs)
            guard item.site == page.url else { throw SavedTabs.unavailable }
            let text = WebSource.excerpt(from: page.content, question: request, limit: 1_200)
            pages.append(try WebSource(title: page.title, url: page.url, excerpt: text, fetched: page.date))
        }
        try Task.checkCancellation()
        let result = try Self(selection: selection, comparison: ComparedTabs(question: request, sources: pages))
        try result.validate(in: tabs)
        return result
    }
}

struct CompareBrowserTabs: View {
    let tabs: BrowserTabs
    let original: Draft
    let add: (InspectedPages) -> Void
    @Environment(\.scenePhase) private var scene
    @State private var proposed = "Compare these pages. What matches and what differs?"
    @State private var selected: Set<UUID> = []
    @State private var preview: InspectedPages?
    @State private var excerpts: [WebSource] = []
    @State private var problem: String?
    @State private var loading: Task<Void, Never>?
    @State private var initialized = false
    private var question: String {
        original.text.trimmed.isEmpty ? proposed.trimmed : String(original.text.trimmed.prefix(2_000))
    }
    private var available: [InspectedTab] { tabs.all.compactMap { InspectedTab($0) } }
    private var chosen: [InspectedTab] { available.filter { selected.contains($0.id) } }

    var body: some View {
        Group {
            if let preview {
                review(preview)
            } else {
                List {
                    Section {
                        ForEach(available) { item in
                            Button {
                                if !selected.insert(item.id).inserted { selected.remove(item.id) }
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(
                                        systemName: selected.contains(item.id)
                                            ? "checkmark.circle.fill" : "circle"
                                    )
                                    .font(.title3).foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: item.site.host ?? "Page").font(.headline)
                                        Text(
                                            verbatim: (try? WebDestination.citation(item.site))?.absoluteString
                                                ?? ""
                                        )
                                        .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.contentShape(.rect)
                            }.buttonStyle(.plain)
                                .accessibilityValue(selected.contains(item.id) ? "Selected" : "Choose")
                                .accessibilityIdentifier("web.compare.choice")
                        }
                    } header: {
                        Text("Choose at least two pages")
                    } footer: {
                        Text(
                            "Reads the loaded pages on this iPhone. Your session and open tabs stay in the browser."
                        )
                    }
                    Section {
                        if original.text.trimmed.isEmpty {
                            TextField("Ask a question", text: $proposed, axis: .vertical).lineLimit(2...5)
                        } else {
                            Text(verbatim: original.text).lineLimit(5)
                        }
                    } header: {
                        Text("Question in chat")
                    }
                    Section {
                        if loading == nil {
                            Button("Preview excerpts", systemImage: "doc.text.magnifyingglass", action: inspect)
                                .disabled(chosen.count < 2 || question.isEmpty)
                                .accessibilityIdentifier("web.compare.preview")
                        } else {
                            ProgressView("Reading tabs…")
                        }
                    }
                }.disabled(loading != nil)
            }
        }
        .navigationTitle("Compare tabs").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !initialized {
                selected = [tabs.selected.tabID]
                initialized = true
            }
        }
        .onDisappear { loading?.cancel() }
        .onChange(of: scene) { _, phase in if phase != .active { loading?.cancel() } }
        .problem($problem)
    }

    private func inspect() {
        guard loading == nil else { return }
        let selection = chosen
        loading = Task {
            defer { loading = nil }
            do {
                let result = try await InspectedPages.inspect(selection, in: tabs, question: question)
                try Task.checkCancellation()
                guard scene == .active else { return }
                excerpts = result.comparison.sources
                preview = result
            } catch is CancellationError {
            } catch {
                problem = (error as? BotError)?.message ?? "A page couldn’t be read. Open it and try again."
            }
        }
    }

    private func review(_ result: InspectedPages) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "Review the text before adding it to your draft. Remove private details from signed-in pages."
                )
                .font(.subheadline).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 275))], alignment: .leading, spacing: 14) {
                    ForEach($excerpts) { $source in
                        VStack(alignment: .leading, spacing: 6) {
                            Label {
                                Text(verbatim: source.url.host ?? "Page").lineLimit(1)
                            } icon: {
                                Image(systemName: "globe")
                            }
                            .font(.subheadline.weight(.semibold))
                            Text(verbatim: source.title).font(.subheadline).lineLimit(2)
                            TextEditor(text: $source.excerpt).scrollContentBackground(.hidden)
                                .font(.subheadline).frame(height: 138)
                                .accessibilityIdentifier("web.compare.excerpt")
                            Text("\(source.excerpt.count) / \(WebSource.excerptLimit)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(14).background(
                            Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 19))
                    }
                }
                Button("Choose different tabs") {
                    preview = nil
                    excerpts = []
                }
            }.padding(18)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add to draft") {
                do {
                    let comparison = try ComparedTabs(question: result.comparison.question, sources: excerpts)
                    let final = InspectedPages(selection: result.selection, comparison: comparison)
                    try final.validate(in: tabs)
                    _ = try comparison.adding(to: original)
                    add(final)
                } catch { problem = error.localizedDescription }
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
            .accessibilityIdentifier("web.compare.add")
            .padding(12).frame(maxWidth: .infinity).background(.bar)
        }
    }
}
