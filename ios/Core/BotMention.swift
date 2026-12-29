import Foundation

// Only the owner's unsent text reaches this parser. An interactive chat can
// dispatch the question directly. Other entry points never confer that right.
struct BotMention: Equatable, Sendable {
    let recipient: UUID
    let question: String

    struct Suggestion: Identifiable, Equatable {
        let id: UUID
        let name: String
        let replacement: String
    }

    static func suggestions(in room: Room, workspace: Workspace) -> [Suggestion] {
        let text = room.draft.text
        guard !room.isGroup, !room.hidden, text.contains("@"), text.count <= 32_000,
            let index = markers(in: text).last, !isCommand(room.draft)
        else { return [] }
        let tail = text[text.index(after: index)...]
        guard tail.first?.isWhitespace != true, tail.last?.isWhitespace != true else { return [] }
        let prefix = String(tail).key
        return workspace.destinations(from: room.id).compactMap { bot in
            guard bot.name.key.hasPrefix(prefix) else { return nil }
            return Suggestion(
                id: bot.id, name: bot.name, replacement: String(text[...index]) + bot.name + " ")
        }
    }

    static func resolve(_ draft: Draft, from room: Room, in workspace: Workspace) throws -> Self? {
        guard !room.isGroup else { return nil }
        let text = draft.text.trimmed
        guard !text.isEmpty else { return nil }
        guard text.count <= 32_000 else { throw BotError("Keep the message under 32,000 characters.") }
        let lead = introduction(in: text)
        guard lead != nil || text.contains("@"), !isCommand(draft) else { return nil }

        let marks = markers(in: text)
        // A longer name always wins, including when a shorter name is also
        // present. Resolve hidden and group names before excluding them so a
        // request for "@Sam Lee" can never silently go to "@Sam".
        let names = workspace.rooms.sorted { $0.name.count > $1.name.count }
        let start = lead?.index ?? text.startIndex
        let leadingMention = start < text.endIndex && text[start] == "@"
        let address = leadingMention ? text.index(after: start) : start
        var matches: [(Room, Range<String.Index>)] = []
        if let lead, !leadingMention, let (bot, end) = match(names, in: text, at: address),
            lead.allows(text[end...])
        {
            matches.append((bot, text.startIndex..<end))
        }
        for mark in marks {
            let explicit = mark == start || mark == text.startIndex
            let after = text.index(after: mark)
            if let (bot, end) = match(names, in: text, at: after) {
                matches.append((bot, (explicit ? text.startIndex : mark)..<end))
            } else if explicit || text[after...].lowercased().hasPrefix("everyone") {
                throw BotError("Choose one visible bot after @. Use a group to ask everyone.")
            }
        }
        guard let (bot, range) = matches.first else { return nil }
        guard matches.count == 1 else {
            throw BotError("Choose one bot per message or start a group chat.")
        }
        guard !room.hidden, !bot.hidden, !bot.isGroup, bot.id != room.id else {
            throw BotError("Choose another visible bot. Use a group to ask more than one.")
        }

        let before = String(text[..<range.lowerBound]).trimmed
        var after = String(text[range.upperBound...]).trimmed
        if before.isEmpty, let first = after.first, ",:;—–-，：".contains(first) {
            after = String(after.dropFirst()).trimmed
        }
        if before.isEmpty, lead != nil, after.lowercased().hasPrefix("to ") {
            after = String(after.dropFirst(3)).trimmed
        }
        let question = [before, after].filter { !$0.isEmpty }.joined(separator: " ")
        return Self(recipient: bot.id, question: question)
    }

    private static func isCommand(_ draft: Draft) -> Bool {
        if OfflineTool.parse(draft.text) != nil { return true }
        if draft.quote != nil || !draft.attachments.isEmpty { return false }
        return LocalCommand.parse(draft.text, personal: true) != nil
    }

    // Ignore email addresses, pasted code, escaped handles and Markdown
    // quotes. Text inserted by Select Text is a quote, never a recipient.
    private static func markers(in text: String) -> [String.Index] {
        var result: [String.Index] = []
        var code = false
        var quoted = false
        var first = true
        for index in text.indices {
            let character = text[index]
            if character.isNewline {
                first = true
                quoted = false
                continue
            }
            if first && !character.isWhitespace {
                first = false
                quoted = character == ">"
            }
            if quoted { continue }
            if character == Character("\u{60}") {
                code.toggle()
                continue
            }
            guard !code, character == "@" else { continue }
            if index != text.startIndex {
                let previous = text[text.index(before: index)]
                guard previous.isWhitespace || "([{,".contains(previous) else { continue }
            }
            result.append(index)
        }
        return result
    }

    private static func match(_ bots: [Room], in text: String, at start: String.Index) -> (Room, String.Index)?
    {
        for bot in bots where !bot.name.isEmpty {
            guard
                let range = text.range(
                    of: bot.name, options: [.anchored, .caseInsensitive, .widthInsensitive],
                    range: start..<text.endIndex, locale: Locale(identifier: "en_US_POSIX"))
            else { continue }
            let end = range.upperBound
            if end == text.endIndex || text[end].isWhitespace { return (bot, end) }
            guard ",:;!?。.，：！？…—–-)]}".contains(text[end]) else { continue }
            // A dotted or hyphenated handle must not resolve to its prefix.
            let next = text.index(after: end)
            if ".-".contains(text[end]), next != text.endIndex, !text[next].isWhitespace { continue }
            return (bot, end)
        }
        return nil
    }

    private struct Introduction {
        let index: String.Index
        let needsVerb: Bool

        func allows(_ rest: Substring) -> Bool {
            guard needsVerb else { return true }
            // "Have Scout review..." is a request. "Have Scout's papers
            // arrived?" and "Have Scout and Lou met?" are ordinary questions.
            let words = rest.split(whereSeparator: \.isWhitespace)
            let verb = words.drop(while: { $0.lowercased() == "to" }).first?.lowercased()
            guard let verb else { return false }
            return [
                "answer", "assess", "audit", "check", "compare", "critique", "design", "draft", "edit",
                "evaluate", "explain", "find", "fix", "give", "help", "improve", "list", "look", "make",
                "plan", "prepare", "read", "research", "respond", "review", "revise", "rewrite", "solve",
                "suggest", "summarize", "summarise", "translate", "verify", "write",
            ].contains(verb)
        }
    }

    private static func introduction(in text: String) -> Introduction? {
        var cursor = text.startIndex
        func consume(_ prefix: String) -> Bool {
            guard
                let part = text.range(
                    of: prefix, options: [.anchored, .caseInsensitive], range: cursor..<text.endIndex)
            else { return false }
            cursor = part.upperBound
            while cursor < text.endIndex && text[cursor].isWhitespace {
                cursor = text.index(after: cursor)
            }
            return true
        }
        _ = consume("please ")
        _ = consume("can you ") || consume("could you ") || consume("would you ")
        _ = consume("please ")
        let needsVerb = consume("have ") || consume("get ") || consume("let ")
        guard needsVerb || consume("ask ") || consume("message ") || consume("tell ") else { return nil }
        return Introduction(index: cursor, needsVerb: needsVerb)
    }
}

extension Workspace {
    func destinations(from id: UUID) -> [Room] {
        visible.filter { !$0.isGroup && $0.id != id }
    }
}
