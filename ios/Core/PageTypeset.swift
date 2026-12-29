import Foundation

// Treat documents as text, including HTML. Code fences stay literal and the
// reader never fetches images, scripts or link previews.
enum PageTypeset {
    enum Style: Equatable { case title, heading, body, code }
    struct Block: Identifiable {
        let id: Int
        let style: Style
        let text: String

        var attributed: AttributedString {
            guard style != .code,
                let rendered = try? AttributedString(
                    markdown: text,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)),
                !rendered.characters.isEmpty
            else { return AttributedString(text) }
            var result = rendered
            for run in rendered.runs {
                if let url = run.link, SiteReference(url) == nil { result[run.range].link = nil }
            }
            return result
        }
    }

    static func layout(_ text: String) -> [Block] {
        var result: [Block] = []
        var lines: [String] = []
        var code = false
        func append(_ style: Style, _ value: String) {
            guard !value.isEmpty else { return }
            result.append(Block(id: result.count, style: style, text: value))
        }
        func flush() {
            if !code {
                while lines.last == "" { lines.removeLast() }
            }
            append(code ? .code : .body, lines.joined(separator: "\n"))
            lines.removeAll(keepingCapacity: true)
        }
        for part in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(part)
            if result.count > 256 { return [Block(id: 0, style: .body, text: text)] }
            if line.hasPrefix("```") {
                flush()
                code.toggle()
            } else if code {
                lines.append(line)
            } else if line.hasPrefix("# ") || line.hasPrefix("## ") || line.hasPrefix("### ") {
                flush()
                append(
                    line.hasPrefix("# ") ? .title : .heading, String(line.drop(while: { $0 == "#" })).trimmed)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                lines.append("• " + line.dropFirst(2))
            } else if !lines.isEmpty || !line.isEmpty {
                lines.append(line)
            }
        }
        flush()
        return result.isEmpty ? [Block(id: 0, style: .body, text: text)] : result
    }

    static func printText(_ text: String) -> String {
        layout(text).map { section in
            let attributed = section.attributed
            var output = String(attributed.characters)
            var seen = Set<URL>()
            for run in attributed.runs {
                if let url = run.link, seen.insert(url).inserted, !output.contains(url.absoluteString) {
                    output += "\n" + url.absoluteString
                }
            }
            return output
        }.joined(separator: "\n\n")
    }
}
