import Foundation

/// Only the owner's request can create one of these instructions. Each command
/// has a fixed implementation in WebKit's isolated content world. Neither a
/// page nor a model can supply code, a selector, a URL or a form value.
enum PageInstruction: Equatable, Sendable {
    case top, bottom, up, down
    case find(String)
    case section(String)
    case expand(String)

    var title: String {
        switch self {
        case .top: "Scroll to the top"
        case .bottom: "Scroll to the bottom"
        case .up: "Scroll up"
        case .down: "Scroll down"
        case .find(let text): "Find “\(text)”"
        case .section(let text): "Go to “\(text)”"
        case .expand(let text): "Expand “\(text)”"
        }
    }

    var action: String {
        switch self {
        case .top: "top"
        case .bottom: "bottom"
        case .up: "up"
        case .down: "down"
        case .find: "find"
        case .section: "section"
        case .expand: "expand"
        }
    }

    var phrase: String? {
        switch self {
        case .find(let value), .section(let value), .expand(let value): value
        default: nil
        }
    }

    static func visibleLabel(_ input: String) -> String? {
        let name = input.trimmed
        guard (1...120).contains(name.count), name.utf8.count <= 480,
            !name.contains(where: \.isNewline),
            name.unicodeScalars.allSatisfy({
                !$0.properties.isBidiControl && $0.properties.generalCategory != .control
            })
        else { return nil }
        return name
    }

    /// Explicit on-page work only. Never interpret page text embedded in a
    /// search query, quotation, multi-line paste, negation or conditional.
    static func clauses(in question: String) -> [String] {
        guard question.utf8.count <= 4_096, !question.contains(where: \.isNewline) else { return [] }
        let input = WebPhrasing.request(question).replacingOccurrences(of: "’", with: "'")
        guard !input.isEmpty, !input.lowercased().hasPrefix("search "),
            !input.unicodeScalars.contains(where: { $0.properties.isBidiControl })
        else { return [] }
        var clauses = [String]()
        var value = ""
        var quote: Character?
        for char in input {
            if let ending = quote {
                value.append(char)
                if char == ending { quote = nil }
            } else if char == "“" || char == "\"" || char == "‘"
                || (char == "'" && (value.isEmpty || value.last?.isWhitespace == true))
            {
                quote = char == "“" ? "”" : char == "‘" ? "'" : char
                value.append(char)
            } else if char == "," || char == ";" {
                clauses.append(value.trimmed)
                value = ""
            } else if char.isWhitespace {
                let word = value.suffix(5).lowercased()
                if word.hasSuffix(" and") || word == " then" {
                    clauses.append(String(value.dropLast(word == " then" ? 5 : 4)).trimmed)
                    value = ""
                } else if !value.isEmpty {
                    value.append(" ")
                }
            } else {
                value.append(char)
            }
        }
        guard quote == nil else { return [] }
        clauses.append(value.trimmed)
        var result = [String]()
        for clause in clauses where !clause.isEmpty {
            var instruction = clause
            for lead in ["and ", "then ", "please "] where instruction.key.hasPrefix(lead) {
                instruction = String(instruction.dropFirst(lead.count)).trimmed
            }
            let tokens = instruction.key.split(whereSeparator: { !$0.isLetter })
            if tokens.contains(where: {
                ["dont", "don", "not", "never", "avoid", "without", "unless", "if", "instead", "except"]
                    .contains($0)
            }) {
                return []
            }
            result.append(instruction)
        }
        return result
    }

    static func plan(_ question: String) -> [Self] {
        let moves = clauses(in: question).compactMap(parse)
        return moves.count <= 3 ? moves : []
    }

    /// Bind each move to the number of explicit links already traversed.
    /// Never run the remaining moves on an earlier page if parsing disagrees.
    static func stages(in question: String, route: [String]) -> [[Self]]? {
        guard !route.isEmpty, route.count < WebSource.maximum else { return nil }
        var pages = [[Self]](repeating: [], count: route.count + 1)
        var position = 0
        for clause in clauses(in: question) {
            let links = BrowserObservation.namedLinks(in: clause)
            if let move = parse(clause) {
                guard links.isEmpty else { return nil }
                pages[position].append(move)
            }
            for link in links {
                guard route.indices.contains(position), route[position] == link else { return nil }
                position += 1
            }
        }
        guard position == route.count, pages.flatMap({ $0 }).count <= 3 else { return nil }
        return pages
    }

    static func parse(_ clause: String) -> Self? {
        var text = clause.trimmingCharacters(in: CharacterSet(charactersIn: ".!? "))
        for tail in [" on the attached page", " on this page", " in the attached page", " on the page"] {
            if text.key.hasSuffix(tail) { text = String(text.dropLast(tail.count)).trimmed }
        }
        switch text.key {
        case "scroll up", "page up": return .up
        case "scroll down", "page down": return .down
        case "scroll to the top", "scroll to top", "go to the top", "scroll back to the top": return .top
        case "scroll to the bottom", "go to the bottom", "scroll to bottom", "scroll to the end": return .bottom
        default: break
        }
        if text.key.hasSuffix(" button"),
            let verb = ["tap ", "click "].first(where: text.key.hasPrefix)
        {
            var label = String(text.dropFirst(verb.count).dropLast(" button".count)).trimmed
            for prefix in ["on ", "the "] where label.key.hasPrefix(prefix) {
                label = String(label.dropFirst(prefix.count)).trimmed
            }
            guard !label.isEmpty else { return nil }
            text = "expand " + label
        }
        let rules: [(String, (String) -> Self)] = [
            ("expand the section ", Self.expand), ("expand ", Self.expand),
            ("jump to the section ", Self.section), ("jump to ", Self.section),
            ("go to the section ", Self.section), ("scroll to ", Self.section),
            ("find on page ", Self.find), ("find ", Self.find),
        ]
        for (lead, make) in rules where text.key.hasPrefix(lead) {
            var name = String(text.dropFirst(lead.count)).trimmed
            if let first = name.first, "\"“‘'".contains(first) {
                let end: Character = first == "“" ? "”" : first == "‘" ? "'" : first
                guard name.count >= 3, name.last == end else { return nil }
                name = String(name.dropFirst().dropLast())
            } else if lead == "find " || name.key.hasPrefix("the attached page") {
                return nil
            }
            guard let label = visibleLabel(name), !label.contains("://"),
                !label.contains(where: { "\"“”".contains($0) })
            else { return nil }
            return make(label)
        }
        return nil
    }
}

extension WebSource {
    /// Center a short source excerpt on the actual matched part of the
    /// already-filtered document, even when it occurs far below the fold.
    static func focusedExcerpt(_ text: String, focus: String?, question: String, limit: Int) -> String {
        guard let focus, !focus.trimmed.isEmpty, limit > 0,
            let range = text.range(
                of: focus, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
        else { return excerpt(from: text, question: question, limit: limit) }
        let cap = min(limit, excerptLimit)
        let before = text[..<range.lowerBound].suffix(min(80, cap / 6))
        let start = before.lastIndex(of: "\n").map { text.index(after: $0) } ?? before.startIndex
        return String(text[start...].prefix(cap)).trimmed
    }
}
