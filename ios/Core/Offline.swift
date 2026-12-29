import Foundation

// Extractive tools use the original sentences. They remain usable even when
// the system language model has not finished downloading. No network fallback.
enum OfflineTool: String, CaseIterable, Equatable, Sendable {
    case summary, actions, stats, note, notes, help

    var label: String {
        switch self {
        case .summary: "Summarize"
        case .actions: "Extract tasks"
        case .stats: "Word count"
        case .note: "Save a note"
        case .notes: "Show notes"
        case .help: "Offline help"
        }
    }

    static func parse(_ text: String) -> (Self, String)? {
        let parts = text.trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let command = parts.first, command.first == "/",
            let tool = Self(rawValue: command.dropFirst().lowercased())
        else { return nil }
        return (tool, parts.count == 2 ? String(parts[1]).trimmed : "")
    }

    static let guide = """
        On-device tools

        /summary picks key sentences.
        /actions finds task lines.
        /stats counts words and characters.
        /note saves a note in this conversation.
        /notes lists saved notes.

        Add text after a command, attach a document, or reply to a message. These tools work without Apple Intelligence.
        """

    func run(_ input: String, room: Room) -> String {
        switch self {
        case .help: return Self.guide
        case .notes:
            let notes = room.posts.compactMap { item -> String? in
                guard item.role == .user && item.privateCommand,
                    let (tool, text) = Self.parse(item.text), tool == .note, !text.isEmpty
                else { return nil }
                return text
            }
            if notes.isEmpty { return "No notes in this chat yet. Use /note followed by text." }
            return notes.suffix(20).map { "• " + String($0.prefix(500)) }.joined(separator: "\n")
        case .note:
            return input.isEmpty
                ? "Use /note followed by text." : "Saved in this chat. Use /notes to see your notes."
        default: break
        }
        let draft = room.draft
        let excerpts = draft.attachments.compactMap(room.document).map(\.text)
        let quote = room.post(draft.quote)?.text ?? ""
        let source = ([input, quote] + excerpts).filter { !$0.isEmpty }.joined(separator: "\n")
        if source.isEmpty { return "Add some text, attach a document, or reply to a message and try again." }
        return calculate(source)
    }

    func calculate(_ source: String) -> String {
        switch self {
        case .stats:
            let words = source.split(whereSeparator: \.isWhitespace).count
            return "\(words.formatted()) words · \(source.count.formatted()) characters"
        case .summary:
            let sentences = Self.lines(source)
            let stop = Set(
                "the a an and of to in is are it on be with by i for this we they or as have at was that".split(
                    separator: " "
                ).map(String.init))
            let parts = sentences.map { sentence in
                Set(
                    sentence.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter {
                        !stop.contains($0)
                    })
            }
            var counts: [String: Int] = [:]
            for words in parts { for word in words { counts[word, default: 0] += 1 } }
            let score = parts.map { words in
                Double(words.reduce(0) { $0 + (counts[$1] ?? 0) }) / sqrt(Double(max(words.count, 1)))
            }
            let top = score.indices.sorted { a, b in score[a] == score[b] ? a < b : score[a] > score[b] }
            let ordered = top.prefix(3).sorted().map { "• " + String(sentences[$0].prefix(500)) }
            return "Key excerpts\n" + ordered.joined(separator: "\n")
        case .actions:
            let found = Self.lines(source).filter { line in
                let value = line.key
                return [
                    "[ ]", "todo", "to do", "next step", "will ", "must ", "should ", "need to ", "please ",
                    "action:", "follow up", "assigned to", "deadline", "due ",
                ].contains { value.contains($0) }
            }
            if found.isEmpty { return "No explicit action items found in this text." }
            return "Possible tasks\n"
                + found.prefix(16).map { "• " + String($0.prefix(500)) }.joined(separator: "\n")
        default: return Self.guide
        }
    }

    private static func lines(_ text: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for line in text.split(whereSeparator: \.isNewline) {
            let content = String(line)
            content.enumerateSubstrings(in: content.startIndex..<content.endIndex, options: .bySentences) {
                part, _, _, stop in
                if let value = part?.trimmed, !value.isEmpty, seen.insert(value).inserted {
                    result.append(value)
                }
                if result.count >= 500 { stop = true }
            }
            if result.count >= 500 { break }
        }
        return result.isEmpty ? [String(text.prefix(500))] : result
    }
}
