import SwiftUI

struct MemoryList: View {
    let id: UUID
    @Environment(Workshop.self) private var app
    @State private var text = ""
    @State private var importing = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                TextField("Add a preference or import a note", text: $text, axis: .vertical)
                    .lineLimit(2...10)
                Button("Add to memory") {
                    do {
                        try app.change { state in
                            try state.edit(id) { room in
                                _ = try LocalCommand.remember(text).perform(in: &room, running: false)
                            }
                        }
                        text = ""
                    } catch { problem = error.localizedDescription }
                }.disabled(text.trimmed.isEmpty)
                Button("Import memory", systemImage: "square.and.arrow.down") { importing = true }
                    .accessibilityIdentifier("memory.import")
            } footer: {
                Text(
                    "Or say “Remember that…” in chat. These notes are used in private conversations with this bot. Leave passwords and payment information out."
                )
            }
            Section {
                ForEach(app.room(id)?.memories ?? [], id: \.self) { memory in
                    Text(memory).textSelection(.enabled).swipeActions {
                        Button("Forget", role: .destructive) {
                            do {
                                try app.change { state in
                                    state.edit(id) { $0.memories.removeAll { $0 == memory } }
                                }
                            } catch { problem = error.localizedDescription }
                        }
                    }
                }
            } header: {
                Text("Saved memories")
            } footer: {
                Text(
                    "Forgetting a memory removes it from future instructions. The original chat remains until you reset it."
                )
            }
        }
        .navigationTitle("Memory")
        .sheet(isPresented: $importing) { ImportMemory(fixedBot: id) }
        .problem($problem)
    }
}

struct Skills: View {
    let id: UUID
    @Environment(Workshop.self) private var app
    @State private var editing: Skill?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(app.room(id)?.skills ?? []) { skill in
                    Button {
                        editing = skill
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(skill.name).font(.headline)
                                Text(skill.instructions).font(.subheadline).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if !skill.enabled { Text("Off").font(.caption).foregroundStyle(.secondary) }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            do {
                                try app.change { state in
                                    state.edit(id) { $0.skills.removeAll { $0.id == skill.id } }
                                }
                            } catch { problem = error.localizedDescription }
                        }
                    }
                }
                Button {
                    editing = Skill(name: "", instructions: "")
                } label: {
                    Label("New skill", systemImage: "plus")
                }
            } footer: {
                Text(
                    "Mention a skill by name to add its steps to that turn. Skills are instructions only. They don’t run scripts."
                )
            }
        }
        .navigationTitle("Skills")
        .sheet(item: $editing) { skill in SkillEditor(id: id, skill: skill) }
        .problem($problem)
    }
}

private struct SkillEditor: View {
    let id: UUID
    @State var skill: Skill
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Weekly brief", text: $skill.name) }
                Section("Steps") {
                    TextField(
                        "Summarize the key decisions and list next steps…", text: $skill.instructions,
                        axis: .vertical
                    )
                    .lineLimit(5...16)
                }
                Toggle("Enabled", isOn: $skill.enabled)
            }
            .navigationTitle("Skill").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try app.change { try $0.edit(id) { try $0.saveSkill(skill) } }
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(skill.name.trimmed.isEmpty || skill.instructions.trimmed.isEmpty)
                }
            }
            .problem($problem)
        }
    }
}
