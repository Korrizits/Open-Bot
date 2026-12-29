import Foundation

/// A bounded snapshot of visible cells. The browser supplies plain text,
/// never DOM objects, form state, executable code or website storage.
struct WebTable: Sendable, Equatable {
    static let tableLimit = 6
    static let columnLimit = 12
    static let rowLimit = 120
    static let cellLimit = 240

    let title: String
    let columns: [String]
    let rows: [[String]]
    let shortened: Bool

    init?(title: String, columns: [String], rows: [[String]], shortened: Bool = false) {
        let candidates = rows.prefix(Self.rowLimit)
        let count = max(columns.count, candidates.lazy.map(\.count).max() ?? 0)
        guard count >= 2 else { return nil }
        let width = min(count, Self.columnLimit)
        var clipped = shortened || rows.count > Self.rowLimit || count > width
        // Keep a hard byte bound, too. A single grapheme can contain many
        // scalars, including invisible directional controls and line breaks.
        func clean(_ value: String, cap: Int) -> String {
            let prefix = value.utf8.prefix(cap * 4)
            let raw = String(decoding: prefix, as: UTF8.self)
            if prefix.count < value.utf8.count || raw.count > cap { clipped = true }
            let visible = raw.unicodeScalars.filter {
                !$0.properties.isBidiControl
                    && ($0.properties.generalCategory != .control || $0.properties.isWhitespace)
            }
            return String(visible).prefix(cap).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        var labels = [String]()
        var names = Set<String>()
        for i in 0..<width {
            let raw = columns.indices.contains(i) ? clean(columns[i], cap: 72) : ""
            let base = raw.isEmpty ? "Column \(i + 1)" : raw
            var name = base
            var suffix = 2
            while !names.insert(name.key).inserted {
                name = "\(base) (\(suffix))"
                suffix += 1
            }
            labels.append(name)
        }
        var snapshot = [[String]]()
        for row in candidates {
            var cells = row.prefix(width).map { clean($0, cap: Self.cellLimit) }
            guard cells.contains(where: { !$0.isEmpty }) else { continue }
            cells.append(contentsOf: repeatElement("", count: width - cells.count))
            snapshot.append(cells)
        }
        guard !snapshot.isEmpty else { return nil }
        self.title = clean(title, cap: 120)
        self.columns = labels
        self.rows = snapshot
        self.shortened = clipped
    }

    /// Each row carries its own column names. An excerpt can therefore
    /// retain one matching row even if it omits the original header.
    func line(_ index: Int) -> String {
        guard rows.indices.contains(index) else { return "" }
        return zip(columns, rows[index]).compactMap { label, value in
            value.isEmpty ? nil : "\(label) = \(value)"
        }.joined(separator: " · ")
    }

    func matching(_ search: String) -> [Int] {
        let terms = search.key.split(whereSeparator: \.isWhitespace).prefix(12)
        guard !terms.isEmpty else { return Array(rows.indices) }
        return rows.indices.filter { index in
            let words = rows[index].joined(separator: " ").key
            return terms.allSatisfy { words.contains($0) }
        }
    }

    func text(for selection: Set<Int>? = nil, limit: Int = 120_000) -> String {
        var lines = [String]()
        var remaining = min(120_000, max(0, limit))
        for i in rows.indices where selection?.contains(i) != false {
            if remaining == 0 { break }
            if lines.isEmpty && !title.isEmpty {
                lines.append(String(title.prefix(remaining)))
                remaining -= lines[0].count
            }
            if !lines.isEmpty { remaining -= 1 }
            guard remaining > 0 else { break }
            let row = String(line(i).prefix(remaining))
            lines.append(row)
            remaining -= row.count
        }
        return lines.joined(separator: "\n")
    }

    /// Quote every CSV field and neutralize spreadsheet expressions, even
    /// after whitespace, invisible marks or Unicode width normalization.
    func csv(for selection: Set<Int>) -> String {
        func field(_ value: String) -> String {
            let probe = value.precomposedStringWithCompatibilityMapping.unicodeScalars.drop(while: {
                $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint
                    || $0.properties.generalCategory == .control
            })
            let risky = probe.first.map { "=+-@".unicodeScalars.contains($0) } ?? false
            let number = value.range(of: #"^[+-]?[0-9]+([.][0-9]+)?$"#, options: .regularExpression) != nil
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"" + (risky && !number ? "'" : "") + escaped + "\""
        }
        let records = rows.indices.filter(selection.contains).map { rows[$0] }
        guard !records.isEmpty else { return "" }
        return ([columns] + records).map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }
}
