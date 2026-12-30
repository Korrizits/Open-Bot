import SwiftUI

struct PageBody: View {
    let text: String
    let chat: UUID
    let thread: UUID?
    @State private var browse: WebIntent?
    @State private var link: SiteReference?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(PageTypeset.layout(text)) { block in
                switch block.style {
                case .title: Text(block.attributed).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                case .heading:
                    Text(block.attributed).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                case .code:
                    ScrollView(.horizontal) {
                        Text(verbatim: block.text).font(.system(.subheadline, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false).padding(14)
                    }
                    .background(.quaternary, in: .rect(cornerRadius: 14))
                case .body: Text(block.attributed).font(.body).lineSpacing(5)
                }
            }
        }
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let reference = SiteReference(url) else { return .discarded }
                if let intent = WebIntent.documentLink(url) {
                    browse = intent
                    return .handled
                }
                link = reference
                return .handled
            }
        )
        .sheet(item: $browse) { WebResearchView(roomID: chat, intent: $0, thread: thread) }
        .alert("Open in your browser?", isPresented: .hasValue($link), presenting: link) { destination in
            Button("Open") { UIApplication.shared.open(destination.url) }
            Button("Cancel", role: .cancel) {}
        } message: { destination in
            Text(verbatim: destination.url.absoluteString)
        }
    }
}
