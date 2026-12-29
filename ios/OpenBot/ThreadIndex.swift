import SwiftUI

extension ThreadSummary {
    fileprivate var label: String {
        if replies == 0 { return "Draft" }
        if replies == 1 { return "1 reply" }
        return "\(replies) replies"
    }
}

struct ThreadLink: View {
    let summary: ThreadSummary
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right")
                Text(summary.label).fontWeight(.semibold)
                if summary.hasDraft && summary.replies > 0 {
                    Text("Draft").foregroundStyle(.secondary)
                } else if let latest = summary.latest {
                    if latest.status == .streaming {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(latest.date, style: .time).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
            }
            .font(.footnote)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.tint)
        .accessibilityIdentifier("thread.open")
    }
}

struct ThreadIndex: View {
    let room: Room
    let select: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss

    private var ordered: [ThreadSummary] {
        room.threads.values.sorted {
            if $0.hasDraft != $1.hasDraft { return $0.hasDraft }
            return ($0.latest?.date ?? $0.root.date) > ($1.latest?.date ?? $1.root.date)
        }
    }

    var body: some View {
        NavigationStack {
            List(ordered) { item in
                Button {
                    select(item.id)
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(item.root.authorName ?? "You").fontWeight(.semibold)
                            Spacer()
                            Text(item.label).foregroundStyle(.secondary)
                        }.font(.footnote)
                        Text(item.root.text).font(.body).lineLimit(2)
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.turn.down.right").font(.caption)
                            Text(item.preview).lineLimit(2)
                        }.font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("thread.item")
            }
            .overlay {
                if ordered.isEmpty {
                    ContentUnavailableView(
                        "No threads yet", systemImage: "bubble.left.and.bubble.right",
                        description: Text("Touch and hold a message, then choose Reply in Thread."))
                }
            }
            .navigationTitle("Threads").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
