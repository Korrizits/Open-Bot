import ContactsUI
import SwiftUI

struct ContactChoice: Identifiable, Sendable {
    struct Field: Identifiable, Sendable {
        let id = UUID()
        let label: String
        let value: String
    }
    let id = UUID()
    let name: String
    let fields: [Field]

    static var keys: [CNKeyDescriptor] {
        [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPostalAddressesKey as CNKeyDescriptor, CNContactBirthdayKey as CNKeyDescriptor,
        ]
    }

    init(_ person: CNContact) {
        name = CNContactFormatter.string(from: person, style: .fullName) ?? "Contact"
        var values: [Field] = []
        func append(_ label: String?, _ fallback: String, _ text: String) {
            guard !text.trimmed.isEmpty else { return }
            let title = label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? fallback
            values.append(Field(label: title, value: text))
        }
        if person.isKeyAvailable(CNContactPhoneNumbersKey) {
            for phone in person.phoneNumbers { append(phone.label, "Phone", phone.value.stringValue) }
        }
        if person.isKeyAvailable(CNContactEmailAddressesKey) {
            for email in person.emailAddresses { append(email.label, "Email", email.value as String) }
        }
        if person.isKeyAvailable(CNContactPostalAddressesKey) {
            for address in person.postalAddresses {
                append(
                    address.label, "Address",
                    CNPostalAddressFormatter.string(from: address.value, style: .mailingAddress))
            }
        }
        if person.isKeyAvailable(CNContactBirthdayKey), var birthday = person.birthday {
            let withYear = birthday.year != nil
            if !withYear { birthday.year = 2000 }
            if let date = (birthday.calendar ?? .current).date(from: birthday) {
                let text =
                    withYear
                    ? date.formatted(date: .long, time: .omitted) : date.formatted(.dateTime.month(.wide).day())
                append(nil, "Birthday", text)
            }
        }
        fields = values
    }
}

struct SingleContactPicker: UIViewControllerRepresentable {
    let result: (ContactChoice?) -> Void
    func makeCoordinator() -> Delegate { Delegate(result) }
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let view = CNContactPickerViewController()
        view.delegate = context.coordinator
        view.displayedPropertyKeys = [
            CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactPostalAddressesKey,
            CNContactBirthdayKey,
        ]
        return view
    }
    func updateUIViewController(_ view: CNContactPickerViewController, context: Context) {}
    final class Delegate: NSObject, CNContactPickerDelegate {
        let result: (ContactChoice?) -> Void
        init(_ result: @escaping (ContactChoice?) -> Void) { self.result = result }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { result(nil) }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            result(ContactChoice(contact))
        }
    }
}

struct ChooseContactDetails: View {
    let contact: ContactChoice
    let attach: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen = Set<UUID>()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: contact.name).font(.title3.weight(.medium))
                    ForEach(contact.fields) { item in
                        Button {
                            if chosen.contains(item.id) {
                                chosen.remove(item.id)
                            } else {
                                chosen.insert(item.id)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: item.label).font(.caption).foregroundStyle(.secondary)
                                    Text(verbatim: item.value).foregroundStyle(.primary).multilineTextAlignment(
                                        .leading)
                                }
                                Spacer()
                                Image(systemName: chosen.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            }.contentShape(Rectangle())
                        }.accessibilityValue(chosen.contains(item.id) ? "Selected" : "Not selected")
                    }
                } footer: {
                    Text("Only the contact’s name and the fields you select will be added.")
                }
            }
            .navigationTitle("Choose details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to draft") {
                        let fields = contact.fields.filter { chosen.contains($0.id) }.map {
                            $0.label + " · " + $0.value
                        }
                        do {
                            try attach(([contact.name] + fields).joined(separator: "\n"))
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                }
            }
            .problem($problem)
        }
    }
}

// Search indexes only display names and handles. Contact properties are
// requested by identifier when the owner opens an individual result.
private actor ContactDirectory {
    struct Entry: Identifiable, Sendable {
        let id: String
        let name: String
    }
    private let store = CNContactStore()

    func list() async throws -> [Entry] {
        guard try await store.requestAccess(for: .contacts) else {
            throw BotError(
                "Allow Contacts in Settings or use Choose one contact without sharing your address book.")
        }
        try Task.checkCancellation()
        let request = CNContactFetchRequest(keysToFetch: [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        ])
        request.sortOrder = .userDefault
        var names: [Entry] = []
        try store.enumerateContacts(with: request) { person, stop in
            if Task.isCancelled {
                stop.pointee = true
                return
            }
            let name = CNContactFormatter.string(from: person, style: .fullName) ?? "Unnamed contact"
            names.append(Entry(id: person.identifier, name: name))
        }
        try Task.checkCancellation()
        return names
    }

    func details(_ id: String) throws -> ContactChoice {
        ContactChoice(try store.unifiedContact(withIdentifier: id, keysToFetch: ContactChoice.keys))
    }
}

struct ContactList: View {
    @State var search: String
    let attach: (String) throws -> Void
    @State private var directory = ContactDirectory()
    @State private var contacts: [ContactDirectory.Entry]?
    @State private var choice: ContactChoice?
    @State private var issue: String?
    @State private var version = 0
    @State private var attached = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open

    var body: some View {
        NavigationStack {
            Group {
                if let issue {
                    ContentUnavailableView {
                        Label("Contacts unavailable", systemImage: "person.crop.circle.badge.exclamationmark")
                    } description: {
                        Text(issue)
                    } actions: {
                        Button("Try again") { version += 1 }
                        Button("Open Settings") {
                            if let link = URL(string: UIApplication.openSettingsURLString) { open(link) }
                        }
                    }
                } else if let contacts {
                    let visible = contacts.filter {
                        search.trimmed.isEmpty || $0.name.localizedStandardContains(search.trimmed)
                    }
                    List(visible) { person in
                        Button {
                            Task {
                                do { choice = try await directory.details(person.id) } catch {
                                    issue = "The contact changed. Try again."
                                }
                            }
                        } label: {
                            HStack {
                                Text(verbatim: person.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }.contentShape(Rectangle())
                        }
                    }
                    .overlay { if visible.isEmpty { ContentUnavailableView.search(text: search) } }
                } else {
                    ProgressView("Opening Contacts…")
                }
            }
            .searchable(text: $search, prompt: "Search names")
            .navigationTitle("Contacts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: version) {
                issue = nil
                do { contacts = try await directory.list() } catch {
                    if !Task.isCancelled { issue = error.localizedDescription }
                }
            }
            .sheet(item: $choice, onDismiss: { if attached { dismiss() } }) { value in
                ChooseContactDetails(contact: value) { text in
                    try attach(text)
                    attached = true
                }
            }
        }
    }
}
