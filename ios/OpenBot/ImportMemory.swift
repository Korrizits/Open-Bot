import SwiftUI
import UniformTypeIdentifiers

struct ImportMemory: View {
    var fixedBot: UUID?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var target: UUID?
    @State private var text = ""
    @State private var preview: MemoryImport?
    @State private var chosen: Set<Int> = []
    @State private var file = false
    @State private var loading = false
    @State private var problem: String?

    private var rooms: [Room] { app.state.bots.filter { !$0.hidden } }
    private var bot: Room? { app.room(fixedBot ?? target) }

    var body: some View {
        NavigationStack {
            Form {
                if let preview {
                    selection(preview)
                } else {
                    Section {
                        if fixedBot == nil {
                            Picker("Import into", selection: $target) {
                                ForEach(rooms) { item in
                                    Text(item.name).tag(Optional(item.id))
                                }
                            }
                        } else if let bot {
                            LabeledContent("Import into", value: bot.name)
                        }
                        TextEditor(text: $text).frame(minHeight: 185).accessibilityLabel("Memory list")
                            .accessibilityIdentifier("memory.text")
                        if loading {
                            ProgressView("Reading…")
                        } else {
                            Button("Choose a file", systemImage: "doc") { file = true }
                        }
                    } header: {
                        Text("Paste your notes or preferences")
                    } footer: {
                        Text(
                            "Use one note per line or a JSON list. Import only preferences you want this bot to use. Avoid passwords, keys and private account details."
                        )
                    }
                    Button("Preview memories") {
                        do {
                            guard let bot else { throw BotError("Choose a bot.") }
                            chosen = []
                            preview = try MemoryImport(text: text, destination: bot)
                        } catch { problem = error.localizedDescription }
                    }.disabled(loading || text.trimmed.isEmpty || bot == nil)
                        .accessibilityIdentifier("memory.preview")
                }
            }
            .navigationTitle("Import memory").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(preview == nil ? "Cancel" : "Back") {
                        if preview == nil { dismiss() } else { preview = nil }
                    }
                }
                if let preview {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import") {
                            do {
                                try app.importMemory(preview, selecting: chosen)
                                dismiss()
                            } catch { problem = error.localizedDescription }
                        }.disabled(chosen.isEmpty || chosen.count > preview.remaining)
                            .accessibilityIdentifier("memory.confirm")
                    }
                }
            }
            .onAppear {
                if target == nil {
                    target = rooms.first(where: { $0.id == app.state.primaryID })?.id ?? rooms.first?.id
                }
            }
            .fileImporter(
                isPresented: $file,
                allowedContentTypes: [.plainText, .json, UTType(filenameExtension: "md") ?? .plainText]
            ) { result in
                guard case .success(let url) = result else { return }
                loading = true
                Task {
                    defer { loading = false }
                    do { text = try await Self.read(url) } catch {
                        problem = "Choose a UTF-8 text, Markdown or JSON file up to 128 KB."
                    }
                }
            }
            .problem($problem)
        }
    }

    @ViewBuilder private func selection(_ review: MemoryImport) -> some View {
        Section {
            LabeledContent(bot?.name ?? "Bot", value: "\(chosen.count) selected · \(review.remaining) spaces")
            if review.duplicates > 0 {
                Text("Skipped \(review.duplicates) duplicates.").foregroundStyle(.secondary)
            }
            if review.remaining == 0 {
                Text("Forget an old memory before adding another.").foregroundStyle(.secondary)
            } else {
                Button(chosen.isEmpty ? "Select all" : "Deselect all") {
                    chosen = chosen.isEmpty ? Set(review.choices.indices) : []
                }.disabled(chosen.isEmpty && review.choices.count > review.remaining)
            }
        } footer: {
            Text(
                "Only checked notes are saved. They may be included in future prompts to this bot’s model, including online connections you approve."
            )
        }
        ForEach(review.choices.indices, id: \.self) { index in
            Button {
                if !chosen.insert(index).inserted { chosen.remove(index) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: chosen.contains(index) ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(
                            chosen.contains(index) ? Color.accentColor : Color.secondary)
                    Text(verbatim: review.choices[index]).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain)
                .disabled(!chosen.contains(index) && chosen.count >= review.remaining)
                .accessibilityAddTraits(chosen.contains(index) ? .isSelected : [])
                .accessibilityIdentifier("memory.choice.\(index)")
        }
    }

    @concurrent private static func read(_ url: URL) async throws -> String {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 128_001), data.count <= 128_000,
            let decoded = String(data: data, encoding: .utf8)
        else { throw BotError("Invalid file.") }
        return decoded
    }
}
