import Foundation
import Testing

@testable import OpenBotCore

@Test func numericWebsiteCellsUseTheChosenDecimalConvention() throws {
    let us = WebNumberStyle.dot
    let european = WebNumberStyle.comma
    #expect(us.parse("$1,234.56") == TableValue(number: Decimal(123456) / 100, unit: "$"))
    #expect(european.parse("€1.234,56") == TableValue(number: Decimal(123456) / 100, unit: "€"))
    #expect(us.parse("−12.5%") == TableValue(number: -12.5, unit: "%"))
    #expect(us.parse("($5.25)") == TableValue(number: -5.25, unit: "$"))
    #expect(us.parse("13.24 mi") == TableValue(number: Decimal(1324) / 100, unit: "mi"))
    #expect(us.parse("1,200")?.number == 1200)
    #expect(european.parse("1,200")?.number == Decimal(12) / 10)
    #expect(us.parse("−5.75 °C")?.text(style: european) == "−5,75 °C")
    #expect(us.parse("$-10.25")?.text(style: us) == "−$10.25")
    for input in [
        "1.325,123", "1,20", "3,200.1,5", "1.4.24", "(-3.5)", "999999999999999999999999999",
        "8% discount", "7.", "5'8", "3:22", "1¹", "NaN", "inf", "2e3", "1+2", "=HYPERLINK()", "9//5", "£12%",
        "---",
        "1222,000", "1,234,56", "+12(-3)", "2 000.00", "1,000 USD × 5", "12/25/26", "", "2.00000100001",
    ] {
        #expect(us.parse(input) == nil, "\(input)")
    }
}

@Test func localColumnTotalsUseExactlyTheSelectedRows() throws {
    let table = try #require(
        WebTable(
            title: "Samples", columns: ["Name", "Fee"],
            rows: [
                ["South", "$0.10"], ["North", "$0.20"], ["East", "$1,234.00"], ["West", "n/a"], ["Other", "—"],
            ], shortened: true))
    let analysis = try #require(WebTableAnalysis(table: table, column: 1, rows: [0, 1, 3, 4], style: .dot))
    #expect(analysis.minimum.label == "South")
    #expect(analysis.maximum.id == 1)
    #expect(analysis.descending.map(\.id) == [1, 0])
    #expect(analysis.omitted == 2)
    #expect(analysis.sum == Decimal(string: "0.3"))
    #expect(analysis.mean == Decimal(string: "0.15"))
    #expect(analysis.report.contains("Total = $0.3"))
    #expect(analysis.report.contains("Average = $0.15"))
    #expect(analysis.report.contains("shortened"))
    #expect(analysis.report.contains("2 numeric values from 4 of 5 captured rows"))
    #expect(!analysis.report.contains("East"))
    #expect(WebTableAnalysis(table: table, column: 1, rows: [-1, 0], style: .dot) == nil)
    #expect(WebTableAnalysis(table: table, column: 1, rows: [0, 9], style: .dot) == nil)
    #expect(WebTableAnalysis(table: table, column: 2, rows: [0], style: .dot) == nil)
    #expect(WebTableAnalysis(table: table, column: 0, rows: [0], style: .dot) == nil)
    #expect(WebTableAnalysis(table: table, column: 1, rows: [3, 4], style: .dot) == nil)
}

@Test func reportsKeepUnitsSeparateAndShowRoundingAndTies() throws {
    let table = try #require(
        WebTable(
            title: "Values", columns: ["Test", "Rate", "Yield"],
            rows: [["A", "0%", "$100"], ["B", "0%", "$0"], ["C", "1%", "€50"]]))
    let analysis = try #require(WebTableAnalysis(table: table, column: 1, rows: [0, 1, 2], style: .dot))
    #expect(analysis.sum == nil)
    #expect(analysis.rounded)
    #expect(analysis.report.contains("Average ≈ 0.333333%"))
    #expect(!analysis.report.contains("Total"))
    #expect(analysis.descending.map(\.label) == ["C", "A", "B"])
    #expect(WebTableAnalysis(table: table, column: 2, rows: [0, 1, 2], style: .dot) == nil)
    #expect(WebTableAnalysis(table: table, column: 2, rows: [0, 1], style: .dot)?.sum == 100)
}
