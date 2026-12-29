import SwiftUI

/// The original web view remains mounted while its sheet is collapsed. The
/// user can scroll the transcript and immediately reclaim a running session.
struct BrowserShelf: View {
    let title: String
    let status: String
    let tabs: Int
    let running: Bool
    let expand: () -> Void
    let takeOver: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: expand) {
                HStack(spacing: 10) {
                    if running {
                        ProgressView().frame(width: 32)
                    } else {
                        Image(systemName: "globe").font(.title2).frame(width: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).font(.subheadline.weight(.semibold)).truncationMode(.middle)
                        Text(verbatim: status.isEmpty ? (tabs == 1 ? "1 tab" : "\(tabs) tabs") : status)
                            .font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(
                        .secondary)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Expand browser").accessibilityIdentifier(
                "web.expandBrowser")
            if running {
                Button("Take over", action: takeOver)
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("web.shelf.takeOver")
            } else {
                Button("Close browser", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                    .accessibilityIdentifier("web.shelf.close")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 18)
    }
}
