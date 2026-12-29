import SwiftUI

// This is only a view of the live browser. Never append a "sent" message
// for an unsent draft or copy a signed-in URL into the transcript.
struct BrowserSessionSummary: Equatable {
    let host: String
    let status: String
    let running: Bool
    let paused: Bool
    let bot: String
    let loading: Bool
}

struct BrowserDraft: View {
    let session: BrowserSessionSummary
    let draft: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !draft.trimmed.isEmpty {
                VStack(alignment: .trailing, spacing: 5) {
                    Text("Draft").font(.caption).foregroundStyle(.secondary).padding(.trailing, 6)
                    Text(verbatim: draft)
                        .font(.body).lineSpacing(2).lineLimit(5)
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 15).padding(.vertical, 10)
                        .background(.primary, in: .rect(cornerRadius: 21))
                        .accessibilityIdentifier("web.chat.draft")
                }
                .padding(.leading, 55).frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Image(systemName: session.running ? "sparkle.magnifyingglass" : "globe")
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .background(.background, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(3).truncationMode(.middle)
                }
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 19))
            .padding(.trailing, 34)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("web.chat.session")
        }
    }

    private var title: String {
        if session.running { return "\(session.bot) is browsing" }
        if session.paused { return "Browsing paused" }
        return session.loading ? "Opening website" : "Viewing website"
    }

    private var detail: String {
        if (session.running || session.paused) && !session.status.isEmpty { return session.status }
        return session.host
    }
}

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
