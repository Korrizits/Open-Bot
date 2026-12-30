import Foundation

/// Explicit decimal conventions avoid guessing what "1,200" means. Unrecognized
/// units, dates and text invalidate a metric rather than being silently skipped.
enum WebNumberStyle: String, CaseIterable, Sendable {
    case dot = "1,234.56"
    case comma = "1.234,56"

    var separator: Character { self == .dot ? "." : "," }
    var group: Character { self == .dot ? "," : "." }

    func parse(_ cell: String) -> TableValue? {
        var token = cell.trimmed.replacingOccurrences(of: "−", with: "-")
        guard !token.isEmpty, token.utf8.count <= 96 else { return nil }
        let parentheses = token.hasPrefix("(") && token.hasSuffix(")")
        if parentheses { token = String(token.dropFirst().dropLast()).trimmed }
        var sign: Character?
        if let first = token.first, "+-".contains(first) {
            sign = first
            token = String(token.dropFirst()).trimmed
        }
        var unit = ""
        if let currency = token.first, "$£¥€₹₩₽".contains(currency) {
            unit = String(currency)
            token = String(token.dropFirst()).trimmed
            if sign == nil, let first = token.first, "+-".contains(first) {
                sign = first
                token = String(token.dropFirst()).trimmed
            }
        } else if token.last == "%" {
            unit = "%"
            token = String(token.dropLast()).trimmed
        } else if let split = token.lastIndex(of: " ") {
            let label = String(token[token.index(after: split)...])
            guard TableValue.suffixes.contains(label) else { return nil }
            unit = label
            token = String(token[..<split]).trimmed
        }
        guard !(parentheses && sign != nil) else { return nil }
        let parts = token.split(separator: separator, omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        let groups = parts[0].split(separator: group, omittingEmptySubsequences: false)
        guard let first = groups.first, !first.isEmpty,
            groups.count == 1 || (first.count <= 3 && groups.dropFirst().allSatisfy({ $0.count == 3 }))
        else { return nil }
        let whole = groups.joined()
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        let digits = whole + fraction
        guard whole.count <= 18, fraction.count <= 10, parts.count == 1 || !fraction.isEmpty,
            digits.utf8.allSatisfy({ (48...57).contains($0) }),
            let amount = Decimal(
                string: whole + (fraction.isEmpty ? "" : "." + fraction),
                locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return TableValue(number: (parentheses || sign == "-") ? -amount : amount, unit: unit)
    }
}

struct TableValue: Sendable, Equatable {
    static let suffixes: Set<String> = [
        "USD", "EUR", "GBP", "CAD", "AUD", "INR", "JPY", "CHF", "CNY", "SEK", "KRW", "BRL",
        "s", "min", "h", "ms", "g", "kg", "mg", "lb", "oz", "m", "km", "mi", "ft", "cm", "mm", "mi²", "m²",
        "km²",
        "L", "mL", "km/h", "mph", "°C", "°F", "kWh", "Wh", "kW", "W", "GB", "MB", "TB", "GiB", "MiB",
    ]
    let number: Decimal
    let unit: String

    func text(style: WebNumberStyle) -> String {
        let sign = number < 0 ? "−" : ""
        let magnitude = number < 0 ? -number : number
        let literal = NSDecimalNumber(decimal: magnitude).stringValue
            .replacingOccurrences(of: ".", with: String(style.separator))
        if unit == "%" { return sign + literal + "%" }
        if Self.suffixes.contains(unit) { return sign + literal + " " + unit }
        return sign + unit + literal
    }
}

struct WebTableAnalysis: Equatable, Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        let id: Int
        let amount: Decimal
        let label: String
        let cell: String
    }

    let column: Int
    let title: String
    let unit: String
    let entries: [Entry]
    let omitted: Int
    let selectionCount: Int
    let originalCount: Int
    let shortened: Bool
    let style: WebNumberStyle
    let minimum: Entry
    let maximum: Entry

    init?(table: WebTable, column: Int, rows: Set<Int>, style: WebNumberStyle) {
        guard table.columns.indices.contains(column), !rows.isEmpty,
            rows.isSubset(of: Set(table.rows.indices))
        else { return nil }
        let labelColumn = column == 0 ? 1 : 0
        var values = [Entry]()
        var common: String?
        for index in table.rows.indices where rows.contains(index) {
            let row = table.rows[index]
            let raw = row[column]
            if ["", "—", "–", "-", "n/a", "na"].contains(raw.key) { continue }
            guard let value = style.parse(raw), common == nil || common == value.unit else { return nil }
            common = value.unit
            let name = row[labelColumn]
            values.append(
                Entry(
                    id: index, amount: value.number,
                    label: name.isEmpty ? "Row \(index+1)" : String(name.prefix(72)), cell: raw))
        }
        guard let common, let lowest = values.min(by: { $0.amount < $1.amount }),
            let highest = values.max(by: { $0.amount < $1.amount })
        else { return nil }
        minimum = lowest
        maximum = highest
        self.column = column
        title = table.columns[column]
        unit = common
        entries = values
        omitted = rows.count - values.count
        selectionCount = rows.count
        originalCount = table.rows.count
        shortened = table.shortened
        self.style = style
    }

    var descending: [Entry] {
        entries.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount }
    }
    private var total: Decimal { entries.reduce(Decimal(0)) { $0 + $1.amount } }
    var sum: Decimal? { unit == "%" || unit == "°F" || unit == "°C" ? nil : total }
    var mean: Decimal {
        var result = Decimal()
        var exact = total / Decimal(entries.count)
        NSDecimalRound(&result, &exact, 6, .bankers)
        return result
    }
    var rounded: Bool { mean * Decimal(entries.count) != total }
    func format(_ value: Decimal) -> String { TableValue(number: value, unit: unit).text(style: style) }

    var report: String {
        var lines = [
            "On-device calculation · \(title)",
            "\(entries.count) numeric values from \(selectionCount) of \(originalCount) captured rows.",
        ]
        if shortened { lines.append("The original table was shortened.") }
        if omitted > 0 { lines.append("Excluded \(omitted) blank or unavailable values.") }
        if let sum { lines.append("Total = \(format(sum))") }
        lines.append("Average \(rounded ? "≈" : "=") \(format(mean))")
        lines.append("Lowest = \(format(minimum.amount)) · \(minimum.label) (row \(minimum.id+1))")
        lines.append("Highest = \(format(maximum.amount)) · \(maximum.label) (row \(maximum.id+1))")
        return lines.joined(separator: "\n")
    }
}
