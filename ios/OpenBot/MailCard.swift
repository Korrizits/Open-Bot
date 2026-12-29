import MessageUI
import SwiftUI

struct MailCard: View {
    let room: UUID
    let post: UUID
    let draft: MailDraft
    @State private var editing = false
    @State private var problem: String?
    @State private var preview: MailPreview?
    @Environment(Workshop.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill").foregroundStyle(.blue).font(.title3)
                Text("Mail").font(.subheadline.weight(.semibold))
                Spacer()
                Text(draft.edited ? "Saved on iPhone" : "Draft").font(.caption).foregroundStyle(.secondary)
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
            HStack(spacing: 12) {
                Button("Edit") { editing = true }.accessibilityIdentifier("mail.edit")
                ShareLink(item: draft.shareText) {
                    Label("Share draft", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                }
                Spacer()
                Button {
                    do {
                        guard MFMailComposeViewController.canSendMail() else {
                            throw BotError(
                                "Set up an account in Mail or use Share draft to choose another app.")
                        }
                        preview = MailPreview(draft: try draft.checked())
                    } catch { problem = error.localizedDescription }
                } label: {
                    Text("Review in Mail").font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .accessibilityIdentifier("mail.review")
            }
            .font(.subheadline.weight(.medium))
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
                recipient: selection.draft.recipient)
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
