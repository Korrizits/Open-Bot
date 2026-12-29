import SwiftUI

struct PhoneDataCard: View {
    let text: String
    let update: ((String?) -> Void)?
    @State private var opened = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                opened = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "iphone").font(.title2).frame(width: 29)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("From this iPhone").font(.subheadline.weight(.medium))
                        Text(verbatim: text).lineLimit(1).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier(update == nil ? "phone.savedData" : "phone.draftData")
            if let update {
                Button {
                    update(nil)
                } label: {
                    Label("Remove iPhone details", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        .foregroundStyle(.secondary).frame(width: 38, height: 44)
                }
                .accessibilityIdentifier("phone.remove")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 17))
        .sheet(isPresented: $opened) {
            PhoneDataEditor(draft: text, update: update)
        }
    }
}

private struct PhoneDataEditor: View {
    @State var draft: String
    let update: ((String?) -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if update != nil {
                        TextEditor(text: $draft).frame(minHeight: 220).accessibilityIdentifier(
                            "phone.details")
                        Text("\(draft.count) / \(SelectedDetails.limit)").font(.caption).foregroundStyle(
                            .secondary)
                    } else {
                        Text(verbatim: draft).textSelection(.enabled)
                    }
                } footer: {
                    Text(
                        "These details and the reply stay out of later model requests. Changes here affect only this message."
                    )
                }
            }
            .navigationTitle("Selected details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(update == nil ? "Done" : "Cancel") { dismiss() }
                        .accessibilityIdentifier("phone.cancelDetails")
                }
                if let update {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            update(draft.trimmed)
                            dismiss()
                        }
                        .disabled(draft.trimmed.isEmpty || draft.count > SelectedDetails.limit)
                        .accessibilityIdentifier("phone.saveDetails")
                    }
                }
            }
        }
    }
}
