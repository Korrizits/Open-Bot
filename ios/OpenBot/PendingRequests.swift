import SwiftUI

/// The content of a waiting assignment stays with its author. The
/// recipient can decline a queued request without interrupting current work.
struct PendingRequests: View {
    let chat: UUID
    let thread: UUID?
    @Environment(Workshop.self) private var app

    private var items: [BotMailbox.Pending] {
        app.mailbox.waiting.filter {
            if $0.chat == chat { return $0.thread == thread }
            return thread == nil && $0.required.contains(chat)
        }
    }

    var body: some View {
        if let first = items.first {
            HStack(spacing: 10) {
                Image(systemName: "clock").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(
                        first.chat == chat
                            ? "Waiting for \(first.recipient.name)" : "Request from \(first.sender.name)"
                    )
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    if items.count > 1 {
                        Text("\(items.count) requests in line")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Starts when both bots are free.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if items.count == 1 {
                    Button {
                        app.mailbox.stop(first, in: app)
                    } label: {
                        Text("Cancel").font(.subheadline.weight(.medium))
                            .frame(minWidth: 62, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.tint)
                    .accessibilityLabel("Cancel queued request")
                    .accessibilityIdentifier("bot.cancelQueued")
                } else {
                    Menu {
                        ForEach(items) { item in
                            Button("Cancel \(item.sender.name) → \(item.recipient.name)", role: .destructive) {
                                app.mailbox.stop(item, in: app)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Manage queued requests")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 17))
            .padding(.horizontal, 15)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("bot.queue")
        }
    }
}
