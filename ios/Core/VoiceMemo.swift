import Foundation

/// Memo messages keep their original transcript. Speech is generated on
/// this device only when the listener presses play or chooses to export.
enum VoiceMemo {
    static let characterLimit = 3_000
    static let instruction = """

        Write the words to speak in a short voice memo. Use natural sentences and avoid markup.
        The iPhone will speak the text. Do not claim that a recording was delivered anywhere else.
        """

    static func requested(by draft: Draft) -> Bool {
        let question = draft.text.key.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let prefixes = [
            "send me a voice memo", "make a voice memo", "record a voice memo", "send a voice memo",
            "send me a voice note", "make a voice note", "record a voice note", "send a voice note",
            "answer with a voice memo", "reply with a voice memo", "reply as a voice memo",
            "respond with a voice memo", "answer in a voice memo", "read this aloud", "/voice",
        ]
        let start =
            ["can you please ", "could you please ", "can you ", "could you ", "please "]
            .first(where: question.hasPrefix) ?? ""
        let request = question.dropFirst(start.count)
        return prefixes.contains { prefix in
            guard request.hasPrefix(prefix) else { return false }
            let boundary = request.dropFirst(prefix.count).first
            return boundary == nil || boundary?.isWhitespace == true || boundary?.isPunctuation == true
        }
    }
}

extension Post {
    var canMakeMemo: Bool {
        role == .bot && status == .done && !text.trimmed.isEmpty
            && mail == nil && meeting == nil && !privateCommand
    }

    var showsMemo: Bool { voiceMemo == true && canMakeMemo }
}

extension Workshop {
    func showMemo(_ visible: Bool, for message: UUID, in id: UUID) throws {
        try change { workspace in
            guard let room = workspace.rooms.firstIndex(where: { $0.id == id }),
                let index = workspace.rooms[room].posts.firstIndex(where: { $0.id == message }),
                workspace.rooms[room].posts[index].canMakeMemo
            else { throw BotError("Choose a completed bot reply.") }
            workspace.rooms[room].posts[index].voiceMemo = visible ? true : nil
        }
    }
}
