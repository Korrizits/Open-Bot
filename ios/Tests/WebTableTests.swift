import Foundation
import Testing

@testable import OpenBotCore

@Test func webTableKeepsHeadersWithSelectedRowsAndCitation() throws {
    let prices = try #require(
        WebTable(
            title: "Cafe menus", columns: ["Drink", "Price", "Size"],
            rows: [["Tea", "$5", "Large"], ["Café latte", "$4", "Small"], ["Coffee", "$3", "Large"]]))
    #expect(prices.matching("latte SMALL") == [1])
    #expect(prices.matching("tea latte") == [])
    #expect(prices.matching("  ") == [0, 1, 2])
    #expect(
        prices.text(for: [2, 0, 500])
            == "Cafe menus\nDrink = Tea · Price = $5 · Size = Large\nDrink = Coffee · Price = $3 · Size = Large"
    )
    #expect(prices.text(for: [-1]) == "")
    #expect(prices.text(limit: 0) == "")
    #expect(prices.text(limit: 17) == String(prices.text().prefix(17)))
    #expect(!prices.shortened)
    let extract = WebSource.excerpt(from: prices.text(), question: "latte", limit: 48)
    #expect(extract.contains("Drink = Café latte · Price = $4 · Size = Small"))
    let source = try WebSource(
        title: prices.title, url: #require(URL(string: "https://example.org/cafe?ref=123")),
        excerpt: prices.text(for: [1]))
    #expect(source.url.query == nil)
    #expect(source.prompt(index: 1).contains("> Drink = Café latte · Price = $4"))
    #expect(!source.excerpt.contains("Coffee"))
}

@Test func webTableBoundsRaggedCellsAndLabelsAndDropsBlankRows() throws {
    #expect(WebTable(title: "", columns: [], rows: [["plain"]]) == nil)
    #expect(WebTable(title: "", columns: ["a", "b"], rows: [[" \n", ""]]) == nil)
    let ragged = try #require(
        WebTable(
            title: "\u{202E}Run\t\nA", columns: ["", "Cost", "cost"],
            rows: [
                ["first"], ["\t  ", " ", ""], ["last", "", " 5 \n EUR ", "!"],
            ]))
    #expect(ragged.title == "Run A")
    #expect(ragged.rows == [["first", "", "", ""], ["last", "", "5 EUR", "!"]])
    #expect(ragged.columns == ["Column 1", "Cost", "cost (2)", "Column 4"])
    #expect(!ragged.shortened)
    let huge = try #require(
        WebTable(
            title: "", columns: [],
            rows:
                Array(repeating: Array(repeating: String(repeating: "x", count: 600), count: 15), count: 180)))
    #expect(huge.shortened && huge.rows.count == 120 && huge.columns.count == 12)
    #expect(huge.rows[0][0].count == 240)
    #expect(huge.text(limit: .max).count == 120_000)
}

@Test func webTableEscapesCSVHeadersValuesAndPotentialFormulas() throws {
    let table = try #require(
        WebTable(
            title: "", columns: ["=hidden", "Value", "City, State"],
            rows: [
                ["\t=1+1", "-0.5", "A \"house\""], ["\u{200B}+SUM(1)", "＠command", "-cmd"], ["Skip", "2", "3"],
            ]))
    let csv = table.csv(for: [0, 1, 999])
    #expect(
        csv
            == "\"'=hidden\",\"Value\",\"City, State\"\r\n\"'=1+1\",\"-0.5\",\"A \"\"house\"\"\"\r\n\"'\u{200B}+SUM(1)\",\"'＠command\",\"'-cmd\"\r\n"
    )
    #expect(table.csv(for: []).isEmpty)
    #expect(table.line(0).contains("=1+1"))
    #expect(!csv.contains("Skip"))
}
