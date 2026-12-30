import Foundation

/// Keeps the saved answer intact. Unclosed fences, long messages, and unusual
/// lists fall back to the original text. This layout never feeds chat history.
struct ReplyLayout: Sendable, Equatable {
    enum Block: Sendable, Equatable {
        case paragraph(String)
        case heading(String)
        case item(String, String)
        case code(String, String)
    }

    let blocks: [Block]

    init?(_ source: String) {
        guard source.utf8.count <= 48_000,
            source.contains(where: \.isNewline)
        else { return nil }
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= 256 else { return nil }
        var result = [Block]()
        var buffer = [String]()
        var language: String?
        var styled = false

        func flush() {
            if !buffer.isEmpty {
                result.append(.paragraph(buffer.joined(separator: "\n")))
                buffer.removeAll(keepingCapacity: true)
            }
        }

        for raw in lines {
            let line = String(raw)
            if let tag = language {
                if line == "```" {
                    guard !buffer.isEmpty else { return nil }
                    result.append(.code(tag, buffer.joined(separator: "\n")))
                    buffer.removeAll(keepingCapacity: true)
                    language = nil
                } else {
                    buffer.append(line)
                }
            } else if line.hasPrefix("```") {
                let tag = String(line.dropFirst(3)).trimmed
                guard tag.count <= 24,
                    tag.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+#._-".contains($0)) })
                else { return nil }
                flush()
                language = tag
                styled = true
            } else if line.trimmed.isEmpty {
                flush()
            } else if let lead = ["### ", "## ", "# "].first(where: line.hasPrefix), line.count > lead.count {
                flush()
                styled = true
                result.append(.heading(String(line.dropFirst(lead.count))))
            } else if let item = Self.entry(line) {
                flush()
                styled = true
                result.append(item)
            } else {
                buffer.append(line)
            }
        }
        flush()
        guard language == nil, styled, (1...64).contains(result.count) else { return nil }
        blocks = result
    }

    private static func entry(_ line: String) -> Block? {
        let tag: String
        let length: Int
        if ["- ", "* ", "• "].contains(where: line.hasPrefix) {
            tag = "•"
            length = 2
        } else {
            let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
            guard (1...3).contains(digits.count) else { return nil }
            let rest = line.dropFirst(digits.count)
            guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
            tag = String(line.prefix(digits.count + 1))
            length = digits.count + 2
        }
        let body = String(line.dropFirst(length)).trimmed
        guard !body.isEmpty else { return nil }
        return .item(tag, body)
    }
}
