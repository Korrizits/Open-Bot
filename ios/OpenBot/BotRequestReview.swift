import SwiftUI

// Render the immutable request that sendDelegation revalidates. Provider
// keys never enter the view, including when inspecting the address.
struct BotRequestReview: View {
    let review: DelegationReview
    let chat: UUID
    let close: () -> Void
    @Environment(Workshop.self) private var app
    @State private var problem: String?
    @State private var sent = false

    private var busy: BotIdentity? {
        [review.stamp.sender, review.stamp.recipient].first { app.running($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    BotRoute(sender: review.stamp.sender, recipient: review.stamp.recipient)
                        .listRowBackground(Color.clear)
                }
                if let connection = review.connection {
                    external(connection)
                } else {
                    let local = review.generation.localModel
                    Section {
                        Label(local.name, systemImage: "lock.fill").font(.headline)
                            .accessibilityIdentifier("bot.local")
                        Text(local.detail).font(.subheadline).foregroundStyle(.secondary)
                    } header: {
                        Text("On this iPhone")
                    }
                }
                Section("Message") {
                    Text(verbatim: review.message)
                        .textSelection(.enabled).accessibilityIdentifier("bot.message")
                }
                BotMaterialSections(material: review.draft.material)
                Section {
                    Text(verbatim: review.generation.instructions)
                        .font(.footnote).textSelection(.enabled)
                        .accessibilityIdentifier("bot.instructions")
                } header: {
                    Text("Instructions for \(review.stamp.recipient.name)")
                } footer: {
                    Text("No other chat history, files or sender preferences are included.")
                }
            }
            confirmation
        }
        .navigationTitle("Review message")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Cancel", action: close).accessibilityIdentifier("bot.decline")
            }
        }
        .problem($problem)
    }

    private func external(_ connection: Connection) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(connection.name, systemImage: "network").font(.headline)
                Text(verbatim: connection.model)
                    .font(.subheadline.weight(.medium))
                    .textSelection(.enabled)
                Text(verbatim: connection.base + "/" + connection.format.suffix)
                    .font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("bot.endpoint")
            }
            Text(
                "This connection receives the message, any selected excerpts and the instructions below. A proxy can forward them. Providers may retain data or charge for use."
            )
            .font(.subheadline)
        } header: {
            Text("External model · \(connection.format.rawValue)")
        }
    }

    private var confirmation: some View {
        VStack(spacing: 10) {
            if let busy, !sent {
                Text("Wait for \(busy.name) to finish or stop its reply before sending.")
                    .font(.footnote).multilineTextAlignment(.center)
            } else {
                Text("The message and reply will be saved in both chats.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button {
                guard !sent else { return }
                do {
                    try app.sendDelegation(review, approved: true)
                    sent = true
                    ActivityHub.shared.followReply(app, room: chat)
                    close()
                } catch {
                    problem = (error as? BotError)?.message ?? "Couldn’t save the request. Nothing was sent."
                }
            } label: {
                Label("Send once", systemImage: "arrow.up.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(sent || busy != nil)
            .accessibilityIdentifier("bot.send")
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }
}
