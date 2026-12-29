import MessageUI
import SwiftUI

struct MailCard: View {
    let room: UUID
    let post: UUID
    let draft: MailDraft
    @State private var editing = false
    @State private var discarding = false
    @State private var problem: String?
    @State private var preview: MailPreview?
    @Environment(Workshop.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill").foregroundStyle(.blue).font(.title3)
                Text("Mail").font(.subheadline.weight(.semibold))
                Spacer()
                Group {
                    switch draft.handoff {
                    case .saved: Label("Saved in Mail", systemImage: "tray")
                    case .queued: Label("Queued in Mail", systemImage: "paperplane")
                    case nil: Text(draft.edited ? "Saved on iPhone" : "Draft")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if !draft.subject.isEmpty {
                Text(verbatim: draft.subject).font(.headline).lineLimit(3)
            }
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("To").font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: draft.recipient.isEmpty ? "Choose in Mail" : draft.recipient)
                    .font(.subheadline).lineLimit(2).truncationMode(.middle)
            }
            Divider()
            Text(verbatim: draft.body).lineLimit(10).lineSpacing(3)
                .font(.subheadline).textSelection(.enabled)
            if draft.handoff != nil {
                Text("Original draft shown. Check Mail for the latest version and sending status.").font(
                    .caption
                ).foregroundStyle(.secondary)
            } else {
                let layout =
                    dynamicType.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    Button {
                        editing = true
                    } label: {
                        Text("Edit").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }.accessibilityIdentifier("mail.edit")
                    ShareLink(item: draft.shareText) {
                        Label("Share draft", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    Button(role: .destructive) {
                        discarding = true
                    } label: {
                        Label("Discard draft", systemImage: "trash").labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }.accessibilityIdentifier("mail.discard")
                    if !dynamicType.isAccessibilitySize { Spacer(minLength: 2) }
                    Button {
                        do {
                            guard MFMailComposeViewController.canSendMail() else {
                                throw BotError(
                                    "Set up an account in Mail or use Share draft to choose another app.")
                            }
                            preview = MailPreview(draft: try draft.checked())
                        } catch { problem = error.localizedDescription }
                    } label: {
                        Text("Review in Mail").font(.subheadline.weight(.semibold)).foregroundStyle(
                            Color(uiColor: .systemBackground))
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.primary)
                    .accessibilityIdentifier("mail.review")
                }
                .font(.subheadline.weight(.medium)).tint(.primary)
            }
        }
        .alert("Discard this draft?", isPresented: $discarding) {
            Button("Keep draft", role: .cancel) {}
            Button("Discard draft", role: .destructive) {
                do { try app.discardMail(for: post, replacing: draft, in: room) } catch {
                    problem = error.localizedDescription
                }
            }
        } message: {
            Text("The original bot reply will stay in chat. Your edits will be removed.")
        }
        .padding(15).frame(maxWidth: 310, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(.quaternary, lineWidth: 1) }
        .sheet(isPresented: $editing) {
            EditMailDraft(initial: draft) { revised in
                try app.editMail(revised, for: post, replacing: draft, in: room)
            }
        }
        .sheet(item: $preview) { selection in
            MailEditor(
                bodyText: selection.draft.body, subject: selection.draft.subject,
                recipient: selection.draft.recipient
            ) { result in
                do {
                    switch result {
                    case .saved, .sent:
                        try app.handMailToSystem(
                            result == .sent ? .queued : .saved, for: post, replacing: draft, in: room)
                    case .cancelled: break
                    case .failed: problem = "Mail couldn’t finish. Check your Outbox before trying again."
                    @unknown default: problem = "Check the draft in Mail."
                    }
                } catch {
                    problem = "Mail finished, but this card couldn’t update. Check Mail before trying again."
                }
            }
        }
        .problem($problem)
    }
}

private struct MailPreview: Identifiable {
    let id = UUID()
    let draft: MailDraft
}

private struct EditMailDraft: View {
    @State private var value: MailDraft
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    let save: (MailDraft) throws -> Void

    init(initial: MailDraft, save: @escaping (MailDraft) throws -> Void) {
        _value = State(initialValue: initial)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Recipient", text: $value.recipient).textContentType(.emailAddress)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().accessibilityIdentifier("mail.recipient")
                    TextField("Subject", text: $value.subject).accessibilityIdentifier("mail.subject")
                }
                Section {
                    TextEditor(text: $value.body).frame(minHeight: 220).accessibilityLabel("Email body")
                        .accessibilityIdentifier("mail.body")
                } footer: {
                    Text("Save keeps your changes in this chat. Review in Mail to choose recipients and send.")
                }
            }
            .navigationTitle("Edit draft").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try save(value)
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }.disabled(value.body.trimmed.isEmpty).accessibilityIdentifier("mail.save")
                }
            }
            .problem($problem)
        }
    }
}
