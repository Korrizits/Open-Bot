import Charts
import SwiftUI

/// This sheet has a table snapshot and a row set. It has no credentials,
/// networking, access to the WebKit session or reference to the model.
struct WebTableInspector: View {
    let table: WebTable
    let rows: Set<Int>
    let use: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var style = WebNumberStyle.dot
    @State private var column: Int?
    @State private var order = Ordering.page
    private enum Ordering: String, CaseIterable {
        case page = "Page order"
        case high = "Highest first"
        case low = "Lowest first"
    }

    var body: some View {
        let metrics = table.columns.indices.compactMap {
            WebTableAnalysis(table: table, column: $0, rows: rows, style: style)
        }
        let current = metrics.first(where: { $0.column == column }) ?? metrics.first
        NavigationStack {
            List {
                Section {
                    if let current {
                        Picker(
                            "Column",
                            selection: Binding(
                                get: { current.column }, set: { column = $0 }
                            )
                        ) {
                            ForEach(metrics, id: \.column) { value in
                                Text(verbatim: value.title).tag(value.column)
                            }
                        }.accessibilityIdentifier("web.metric.column")
                    }
                    Picker("Number format", selection: $style) {
                        ForEach(WebNumberStyle.allCases, id: \.self) { option in
                            Text(verbatim: option.rawValue).tag(option)
                        }
                    }.accessibilityIdentifier("web.metric.format")
                } footer: {
                    if let current {
                        Text(
                            "\(current.entries.count) numeric values from \(rows.count) of \(table.rows.count) captured rows."
                        )
                        if current.omitted > 0 {
                            Text("\(current.omitted) blank or unavailable values left out.")
                        }
                        if current.shortened {
                            Text("The site’s table was shortened. Results cover the captured rows only.")
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text(
                            "Choose a format that matches the page. Each column must contain numbers of the same kind. Filter out footers or select fewer rows to try again."
                        )
                    }
                }
                if let current {
                    summary(current)
                    plot(current)
                } else {
                    ContentUnavailableView(
                        "No matching columns", systemImage: "chart.bar",
                        description: Text("Text, mixed units and dates are excluded."))
                }
            }
            .navigationTitle("Analyze table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("web.metric.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use summary") {
                        guard let current else { return }
                        use(current.report)
                        dismiss()
                    }.disabled(current == nil).accessibilityIdentifier("web.metric.use")
                }
            }
        }
    }

    private func summary(_ analysis: WebTableAnalysis) -> some View {
        Section {
            if let sum = analysis.sum {
                LabeledContent("Total") {
                    Text(verbatim: analysis.format(sum)).bold().monospacedDigit()
                }.accessibilityIdentifier("web.metric.total")
            }
            LabeledContent("Average") {
                Text(verbatim: (analysis.rounded ? "≈ " : "") + analysis.format(analysis.mean))
                    .monospacedDigit()
            }.accessibilityIdentifier("web.metric.mean")
            value("Lowest", entry: analysis.minimum, metric: analysis)
            value("Highest", entry: analysis.maximum, metric: analysis)
        } header: {
            Text(verbatim: analysis.title)
        } footer: {
            Text(
                "Calculated on this iPhone. Use summary replaces the excerpt. Check it before adding it to your message."
            )
        }
    }

    private func value(_ title: String, entry: WebTableAnalysis.Entry, metric: WebTableAnalysis) -> some View {
        LabeledContent {
            Text(verbatim: metric.format(entry.amount)).monospacedDigit()
        } label: {
            Text(title)
            Text(verbatim: entry.label)
        }
    }

    @ViewBuilder
    private func plot(_ analysis: WebTableAnalysis) -> some View {
        let ordered = ordered(analysis)
        let subset = Array(ordered.prefix(10))
        Section {
            Picker("Order", selection: $order) {
                ForEach(Ordering.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.accessibilityIdentifier("web.metric.order")

            Chart {
                RuleMark(x: .value("Zero", 0)).foregroundStyle(Color.secondary.opacity(0.35))
                ForEach(subset) { entry in
                    BarMark(
                        x: .value("Amount", NSDecimalNumber(decimal: entry.amount).doubleValue),
                        y: .value("Row", String(entry.id + 1))
                    )
                    .foregroundStyle(entry.amount < 0 ? Color.orange : Color.accentColor)
                    .cornerRadius(4)
                    .accessibilityLabel(entry.label)
                    .accessibilityValue(analysis.format(entry.amount))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: subset.map { String($0.id + 1) }) { mark in
                    AxisValueLabel {
                        if let key = mark.as(String.self), let number = Int(key),
                            let row = subset.first(where: { $0.id + 1 == number })
                        {
                            Text(verbatim: row.label).font(.caption).lineLimit(1).frame(
                                maxWidth: 92, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(height: CGFloat(36 * subset.count + 42))
            .padding(.vertical, 4)
            .accessibilityIdentifier("web.metric.chart")
        } header: {
            Text("Compare rows")
        } footer: {
            if ordered.count > subset.count { Text("The chart shows the first 10 rows in this order.") }
            if !analysis.unit.isEmpty { Text(verbatim: "Values in " + analysis.unit) }
        }

        Section("Values") {
            ForEach(ordered) { entry in
                LabeledContent {
                    Text(verbatim: entry.cell).monospacedDigit()
                } label: {
                    Text(verbatim: entry.label)
                    Text("Row \(entry.id+1)")
                }
            }
        }
    }

    private func ordered(_ analysis: WebTableAnalysis) -> [WebTableAnalysis.Entry] {
        switch order {
        case .page: analysis.entries
        case .high: analysis.descending
        case .low: analysis.entries.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount < $1.amount }
        }
    }
}
