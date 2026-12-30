import SwiftUI

/// Read exactly the text the helper received. No file picker, Quick Look
/// access, active Markdown links or route back to the original file here.
struct BotFileCard: View {
    let file: BotFileExcerpt
    let index: Int
    @State private var opened = false

    private var kind: (symbol: String, title: String) {
        switch file.kind {
        case .text: ("doc.text", "Text excerpt")
        case .pdf: ("doc.richtext", "PDF excerpt")
        case .image: ("photo", "Image text and labels")
        }
    }

    var body: some View {
        Button {
            opened = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 38)
                    .background(.quaternary, in: .rect(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.name).font(.subheadline.weight(.medium))
                        .lineLimit(1).truncationMode(.middle)
                    Text(verbatim: kind.title).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .modifier(TranscriptCard())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 310, alignment: .leading)
        .accessibilityIdentifier("bot.excerpt.\(index)")
        .sheet(isPresented: $opened) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        Label(kind.title, systemImage: kind.symbol).font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(verbatim: file.name).font(.title3.weight(.semibold))
                        Text(verbatim: file.text).lineSpacing(3).textSelection(.enabled)
                            .accessibilityIdentifier("bot.excerpt.text")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
                .navigationTitle("Shared excerpt").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { opened = false }.accessibilityIdentifier("bot.excerpt.close")
                    }
                }
            }
        }
    }
}

/// Only the text in these sections can accompany the question.
struct BotMaterialSections: View {
    let material: BotMaterial

    var body: some View {
        if !material.files.isEmpty {
            Section {
                ForEach(Array(material.files.enumerated()), id: \.offset) { _, file in
                    DisclosureGroup {
                        Text(verbatim: file.text).font(.subheadline).textSelection(.enabled)
                    } label: {
                        Label {
                            Text(verbatim: file.name).lineLimit(2)
                        } icon: {
                            Image(systemName: "doc.text")
                        }
                    }
                }
            } header: {
                Text("File excerpts")
            } footer: {
                Text(
                    "The file names and extracted text will be saved in both chats. Original files and images stay on this phone."
                )
            }
        }
        if !material.sources.isEmpty {
            Section {
                ForEach(material.sources) { source in
                    DisclosureGroup {
                        Text(verbatim: source.url.absoluteString).font(.footnote).foregroundStyle(.secondary)
                        Text(verbatim: source.excerpt).font(.subheadline).textSelection(.enabled)
                    } label: {
                        Label {
                            Text(verbatim: source.title).lineLimit(2)
                        } icon: {
                            Image(systemName: "globe")
                        }
                    }
                }
            } header: {
                Text("Web excerpts")
            } footer: {
                Text(
                    "Both chats will keep the selected titles, links and text. No browser sign-in or cookie is shared."
                )
            }
        }
    }
}
