import Foundation

extension Workspace {
    var shareRecipients: [ShareRecipient] {
        visible.filter { !$0.isGroup }.map { room in
            ShareRecipient(
                id: room.id, name: room.name, primary: room.id == primaryID, local: room.modelID == nil)
        }
    }

    func receivedShare(_ id: UUID) -> Bool {
        rooms.contains { room in room.documents.contains { $0.shareID == id } }
    }

    // Never fall through to an external route when the owner switched a
    // model, hid a bot or deleted the original recipient after sharing.
    func localRecipient(for item: SharePackage) -> UUID? {
        guard item.sendLocally, item.kind != .link, let chosen = item.recipient, chosen.local,
            let current = room(chosen.id), !current.hidden, !current.isGroup, current.modelID == nil,
            current.name == chosen.name
        else { return nil }
        return current.id
    }
}

extension Workshop {
    func openSharedLink(_ item: SharePackage, in id: UUID) throws {
        guard let url = try item.checked().link, let chat = room(id), !chat.hidden, !chat.isGroup else {
            throw BotError("Choose a private chat for this website.")
        }
        guard chat.draft == Draft() else {
            throw BotError("Finish this draft first or choose another chat.")
        }
        let note = item.note.split(whereSeparator: \.isNewline).joined(separator: " ").trimmed
        let prompt = "Read " + url.absoluteString + (note.isEmpty ? "" : " " + note)
        guard let request = WebIntent.suggest(Draft(text: prompt)), request.address == url.absoluteString else {
            throw BotError("Choose one website and use a shorter note without other links.")
        }
        try change { state in
            state.edit(id) { $0.draft.text = prompt }
            state.welcomed = true
        }
    }
}
