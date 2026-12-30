import Foundation

/// Automatic calculations require a column explicitly named by the person
/// asking, exactly one matching header and unambiguous numeric formatting.
struct WebTableQuestion: Sendable, Equatable {
    enum Operation: String, Sendable { case total, average, highest, lowest }
    let operation: Operation
    let column: String

    static func parse(_ raw: String) -> Self? {
        guard raw.utf8.count <= 1_024, !raw.contains(where: \.isNewline) else { return nil }
        var text = WebPhrasing.request(raw)
            .trimmingCharacters(in: CharacterSet(charactersIn: "!?. "))
        let lower = text.replacingOccurrences(of: "’", with: "'").lowercased()
        for lead in ["what is ", "what's ", "calculate ", "compute ", "show me ", "give me ", "find "]
        where lower.hasPrefix(lead) {
            text = String(text.dropFirst(lead.count)).trimmed
            break
        }
        if text.key.hasPrefix("the ") { text = String(text.dropFirst(4)).trimmed }
        let endings = [
            " on the attached page", " from the attached page", " in the attached page",
            " for the attached page",
            " on this page", " from this page", " in this table", " on the page",
        ]
        if let suffix = endings.first(where: text.key.hasSuffix) {
            text = String(text.dropLast(suffix.count)).trimmed
        }
        let prefixes: [(String, Operation)] = [
            ("total ", .total), ("sum ", .total), ("average ", .average), ("mean ", .average),
            ("max ", .highest), ("maximum ", .highest), ("highest ", .highest),
            ("min ", .lowest), ("minimum ", .lowest), ("lowest ", .lowest),
        ]
        for (prefix, operation) in prefixes where text.key.hasPrefix(prefix) {
            var label = String(text.dropFirst(prefix.count)).trimmed
            for lead in ["of ", "the ", "column "] where label.key.hasPrefix(lead) {
                label = String(label.dropFirst(lead.count)).trimmed
            }
            if label.key.hasSuffix(" column") { label = String(label.dropLast(7)).trimmed }
            if let start = label.first, "\"“‘'".contains(start) {
                let end: Character = start == "“" ? "”" : start == "‘" ? "’" : start
                guard label.count >= 3, label.last == end else { return nil }
                label = String(label.dropFirst().dropLast()).trimmed
            }
            let forbidden = Set([
                "if", "except", "with", "without", "over", "under", "above", "below", "where", "by",
                "excluding", "only", "before", "after", "and", "or", "plus", "minus", "from", "do", "not",
            ])
            guard let value = PageInstruction.visibleLabel(label), value.count <= 72, !value.contains("://"),
                value.contains(where: \.isLetter),
                value.key.split(whereSeparator: { !$0.isLetter }).allSatisfy({ !forbidden.contains(String($0)) }
                )
            else { return nil }
            return Self(operation: operation, column: value)
        }
        return nil
    }

    func calculate(_ tables: [WebTable]) throws -> WebCalculation {
        var matched = [(WebTable, Int)]()
        for table in tables {
            for (i, name) in table.columns.enumerated() where name.key == column.key {
                // WebTable can disambiguate duplicate column names with a
                // suffix. Require a manual choice in that case.
                guard !table.columns.contains(where: { $0.key == name.key + " (2)" }) else {
                    throw Self.ambiguous
                }
                matched.append((table, i))
            }
        }
        guard let (table, index) = matched.first, matched.count == 1 else { throw Self.ambiguous }
        guard !table.shortened else {
            throw BotError(
                "The browser captured only part of this table. Use page and choose the rows to analyze.")
        }
        let totals = [
            "total", "subtotal", "sub-total", "sub total", "grand total", "totals", "overall", "average",
            "mean",
        ]
        guard
            table.rows.allSatisfy({ row in
                !row.enumerated().contains { i, cell in
                    guard i != index else { return false }
                    let label = cell.key.trimmingCharacters(in: .punctuationCharacters)
                    return totals.contains(label) || label.hasPrefix("total ") || label.hasSuffix(" total")
                }
            })
        else { throw BotError("This table includes summary rows. Select just the rows you want to analyze.") }
        let choices = WebNumberStyle.allCases.compactMap {
            WebTableAnalysis(table: table, column: index, rows: Set(table.rows.indices), style: $0)
        }
        guard let first = choices.first, choices.allSatisfy({ $0.entries == first.entries }) else {
            throw BotError("Check this column’s numbers and decimal format in Use page before calculating.")
        }
        let answer: String
        switch operation {
        case .total:
            guard let total = first.sum else {
                throw BotError("Use an average or a range for percentages and temperatures.")
            }
            answer = "Total \(first.title): \(first.format(total))"
        case .average:
            answer = "Average \(first.title): \(first.rounded ? "≈ " : "")\(first.format(first.mean))"
        case .highest, .lowest:
            let row = operation == .highest ? first.maximum : first.minimum
            let name = operation == .highest ? "Highest" : "Lowest"
            let ties = first.entries.filter({ $0.amount == row.amount })
            let names = ties.prefix(3).map(\.label).joined(separator: ", ")
            answer =
                "\(name) \(first.title): \(first.format(row.amount)) · \(names)"
                + (ties.count > 3 ? " and \(ties.count-3) more" : "")
        }
        let detail =
            first.omitted == 0
            ? "All \(first.entries.count) rows included."
            : "\(first.entries.count) numeric values. Left out \(first.omitted) blank or unavailable values."
        return WebCalculation(request: self, answer: answer + " [1]\n\n" + detail, summary: first.report)
    }

    private static var ambiguous: BotError {
        BotError("Couldn’t identify one matching table column. Open Use page to select the table and column.")
    }
}

struct WebCalculation: Equatable, Sendable {
    let request: WebTableQuestion
    let answer: String
    let summary: String
}

extension Workshop {
    /// A direct arithmetic answer bypasses generative inference. A delegated
    /// request still goes through the addressed bot with the computed evidence.
    func finishCalculation(_ result: WebCalculation, original: Draft, turn: Turn) throws {
        let id = turn.roomID
        let thread = turn.threadID
        guard !running(id), let room = state.room(id), !room.isGroup, room.modelID == nil,
            room[draftFor: thread] == original, let request = WebIntent.suggest(original),
            request.calculation == result.request, request.question == turn.draft.text,
            let sources = turn.draft.webSources, sources.count == 1, sources.first?.excerpt == result.summary,
            turn.draft.attachments.isEmpty, turn.draft.quote == nil, turn.draft.phoneData == nil,
            turn.interactive, turn.remote.isEmpty, turn.team?.opening == nil,
            turn.speakers.map(\.id) == [id],
            try Turn(room, in: state, draft: turn.draft, interactive: true, thread: thread) == turn
        else { throw BotError("The question, table or conversation changed. Try the request again.") }
        let question = Post(
            role: .user, text: original.text.trimmed, privateCommand: true, webSources: sources,
            threadID: thread)
        let answer = Post(
            role: .bot, text: result.answer, author: id, authorName: room.name,
            privateCommand: true, sourceQuestion: question.id, threadID: thread)
        try change { workspace in
            workspace.edit(id) { room in
                room.posts.append(contentsOf: [question, answer])
                room[draftFor: thread] = Draft()
                room.updated = answer.date
            }
        }
    }
}
