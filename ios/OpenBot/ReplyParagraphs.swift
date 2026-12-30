import SwiftUI

struct ReplyParagraphs: View {
    let layout: ReplyLayout

    private func inline(_ text: String) -> Text {
        guard
            let attributed = try? AttributedString(
                markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
        else { return Text(verbatim: text) }
        return Text(attributed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(layout.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    inline(text).font(.headline)
                case .paragraph(let text):
                    inline(text)
                case .item(let label, let body):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: label)
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 15, alignment: .trailing)
                        inline(body)
                    }
                case .code(let language, let contents):
                    VStack(alignment: .leading, spacing: 6) {
                        if !language.isEmpty {
                            Text(verbatim: language).font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ScrollView(.horizontal) {
                            Text(verbatim: contents)
                                .font(.footnote.monospaced())
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.bottom, 4)
                        }
                    }
                    .padding(10)
                    .background(.background, in: .rect(cornerRadius: 12))
                }
            }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
