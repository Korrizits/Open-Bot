import SwiftUI

struct PrivateMentions: View {
    let room: Room
    let insert: (String) -> Void
    @Environment(Workshop.self) private var app

    var body: some View {
        let suggestions = BotMention.suggestions(in: room, workspace: app.state)
        if !suggestions.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(suggestions) { item in
                        Button {
                            insert(item.replacement)
                        } label: {
                            HStack(spacing: 6) {
                                if let bot = app.room(item.id) { Portrait(room: bot, size: 21) }
                                Text(verbatim: "@" + item.name).font(.subheadline.weight(.medium))
                            }
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .accessibilityIdentifier("bot.mention." + item.name)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct BotMessageLink: View {
    let chat: UUID
    let post: Post
    let stamp: DelegationStamp
    let navigate: (UUID?, UUID?) -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    private var peer: Room? {
        guard let identity = stamp.peer(of: chat), let bot = app.room(identity.id),
            !bot.hidden, !bot.isGroup, bot.post(post.id)?.delegation == stamp
        else { return nil }
        return bot
    }

    var body: some View {
        HStack(spacing: 0) {
            link
            if post.status == .streaming, app.running(chat) {
                // A recipient may have an unsent draft in its composer.
                // Keep Stop beside the reply even when Send is also visible.
                Button {
                    app.stop(chat)
                } label: {
                    Image(systemName: "stop.circle.fill").font(.title2)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop this request in both chats")
                .accessibilityIdentifier("bot.stop")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .modifier(TranscriptCard())
    }

    private var link: some View {
        let caption = post.byline ?? stamp.recipient.name
        let destination = peer
        return Button {
            if let destination { navigate(destination.id, post.id) }
        } label: {
            HStack(spacing: 9) {
                if let author = app.room(post.author), !typeSize.isAccessibilitySize {
                    Portrait(room: author, size: 30).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: caption).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if post.role == .bot {
                        Text(verbatim: stamp.via).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                Spacer(minLength: 0)
                if destination != nil {
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(.quaternary, in: .circle)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(destination == nil)
        .accessibilityLabel(caption + ", " + stamp.via)
        .accessibilityHint(destination.map { "Open this message in \($0.name)" } ?? "Other chat unavailable")
        .accessibilityIdentifier(post.role == .user ? "bot.open.request" : "bot.open.reply")
    }
}
