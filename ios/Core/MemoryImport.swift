import Foundation

// Only a list of user-selected notes can be imported. Never interpret a chat
// export, credentials, commands, tools or provider settings as memories.
struct MemoryImport: Equatable, Sendable {
    let room: UUID
    let existing: [String]
    let choices: [String]
    let duplicates: Int
    var remaining: Int { max(0, 40 - existing.count) }

    init(text: String, destination: Room) throws {
        guard !destination.isGroup && !destination.hidden else { throw BotError("Choose a visible bot.") }
        guard text.utf8.count <= 128_000 else { throw BotError("Import a list smaller than 128 KB.") }
        let raw = text.trimmed
        let items: [String]
        if raw.hasPrefix("[") || raw.hasPrefix("{") {
            let data = Data(raw.utf8)
            if let array = try? JSONDecoder().decode([String].self, from: data) {
                items = array
            } else if let object = try? JSONDecoder().decode([String: [String]].self, from: data),
                object.count == 1, let memories = object["memories"]
            {
                items = memories
            } else {
                throw BotError("Choose a JSON list of strings or a plain text list of memories.")
            }
        } else {
            items = raw.split(whereSeparator: \.isNewline).map { line in
                let item = String(line).trimmed
                if ["- ", "* ", "• "].contains(where: item.hasPrefix) { return String(item.dropFirst(2)) }
                return item
            }
        }
        guard items.count <= 300 else { throw BotError("Preview up to 300 notes at a time.") }
        var values: [String] = []
        var seen = Set(destination.memories.map(\.key))
        var repeats = 0
        for (index, item) in items.enumerated() {
            guard !item.trimmed.isEmpty else { continue }
            guard let note = try? item.checked("a memory", limit: 600) else {
                throw BotError("Shorten note \(index + 1) to 600 characters and remove any null characters.")
            }
            if seen.insert(note.key).inserted { values.append(note) } else { repeats += 1 }
        }
        guard !values.isEmpty else {
            throw BotError(repeats > 0 ? "This bot already has those memories." : "Add a note to preview.")
        }
        room = destination.id
        existing = destination.memories
        choices = values
        duplicates = repeats
    }
}

extension Workshop {
    func importMemory(_ preview: MemoryImport, selecting indexes: Set<Int>) throws {
        guard !indexes.isEmpty, indexes.count <= preview.remaining,
            indexes.allSatisfy(preview.choices.indices.contains)
        else { throw BotError("Choose memories that fit in the remaining space.") }
        guard let current = room(preview.room), !current.isGroup, !current.hidden,
            current.memories == preview.existing
        else {
            throw BotError("This bot’s memory changed. Preview the list again.")
        }
        try change { state in
            try state.edit(preview.room) { bot in
                for index in indexes.sorted() {
                    _ = try LocalCommand.remember(preview.choices[index]).perform(in: &bot, running: false)
                }
            }
        }
    }
}
