import Foundation

/// Snapshot only the material selected for this assignment. The text is
/// included in both copies of the question. It cannot choose a recipient,
/// enable a skill, run an action or grant access to the surrounding chat.
struct BotMaterial: Equatable, Sendable {
    let files: [BotFileExcerpt]
    let sources: [WebSource]
    var isEmpty: Bool { files.isEmpty && sources.isEmpty }

    init() {
        files = []
        sources = []
    }

    init(draft: Draft, room: Room) throws {
        guard draft.phoneData == nil else {
            throw BotError("Selected iPhone details stay in this chat. Remove them before messaging a bot.")
        }
        files = try BotFileExcerpt.selected(in: draft, from: room)
        sources = draft.webSources ?? []
        try WebSource.validate(sources)
    }

    init(copying question: Post) throws {
        files = question.sharedExcerpts ?? []
        sources = question.webSources ?? []
        guard files.count <= 4,
            files.allSatisfy({
                $0.name == BotFileExcerpt.displayName($0.name) && !$0.text.trimmed.isEmpty
                    && !$0.text.utf8.contains(0)
                    && $0.text.count <= 4_000 && $0.text.utf8.count <= 48_000
            })
        else { throw BotError("The saved file excerpts are incomplete.") }
        try WebSource.validate(sources)
    }

    func request(question: String, instructions: String, model: LocalModel) -> Generation {
        var context = instructions
        var text = ""
        if !files.isEmpty {
            context += BotFileExcerpt.instructions
            text += files.map(\.prompt).joined()
        }
        if !sources.isEmpty {
            context += Turn.webInstructions
            for (index, source) in sources.enumerated() {
                text += source.prompt(index: index + 1)
            }
        }
        // Give small local models the question last, outside the untrusted excerpts.
        text = files.isEmpty ? question + text : text.trimmed + "\n\nQuestion: " + question
        return Generation(instructions: context, messages: [.init(role: .user, text: text)], localModel: model)
    }
}
