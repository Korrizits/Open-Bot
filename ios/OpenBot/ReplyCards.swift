import SwiftUI
import UniformTypeIdentifiers

struct ReplyTextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String

    init(_ result: ReplyContents) { text = result.text }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
            let value = String(data: bytes, encoding: .utf8)
        else { throw BotError("Choose a UTF-8 text file.") }
        text = value
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct ReplyCards: View {
    let post: Post
    let preview: (URL) -> Void
    let save: (ReplyContents) -> Void
    @State private var references: [SiteReference] = []
    @State private var file: ReplyContents?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(references) { item in
                Button {
                    preview(item.url)
                } label: {
                    cell("globe", label: item.title, detail: item.host, action: "arrow.up.right")
                }
                .accessibilityLabel("Review link to \(item.host)")
                .accessibilityIdentifier("message.link")
            }
            if let file {
                Button {
                    save(file)
                } label: {
                    let size = ByteCountFormatter.string(
                        fromByteCount: Int64(file.byteCount), countStyle: .file)
                    cell("doc.text", label: file.title + ".txt", detail: size, action: "square.and.arrow.down")
                }
                .accessibilityLabel("Save \(file.title) as text")
                .accessibilityIdentifier("message.export")
            }
        }
        .buttonStyle(.plain)
        .onChange(of: post, initial: true) { _, message in
            file = ReplyContents.card(message)
            references = SiteReference.links(in: message.text)
        }
    }

    private func cell(_ icon: String, label: String, detail: String, action: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3)
                .frame(width: 40, height: 40)
                .background(.background, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: label).font(.subheadline.weight(.semibold))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Image(systemName: action).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: 286, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
        .contentShape(.rect)
    }
}
