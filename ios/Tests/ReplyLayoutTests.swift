import Testing

@testable import OpenBotCore

@Test func replyLayoutRetainsLabelsAndInlineMarkdownWithoutRenumbering() throws {
    let source = """
        ## Your morning

        Here’s what to do now.
        2. **Reply** to Pat.
        4) Call the vet.
        - Get groceries.
        • [Notes](https://example.org)

        See you later.
        """
    let style = try #require(ReplyLayout(source))
    #expect(
        style.blocks == [
            .heading("Your morning"), .paragraph("Here’s what to do now."), .item("2.", "**Reply** to Pat."),
            .item("4)", "Call the vet."), .item("•", "Get groceries."),
            .item("•", "[Notes](https://example.org)"),
            .paragraph("See you later."),
        ])
    #expect(ReplyLayout("A sentence with 3.14.\n2020. This is a year.") == nil)
    #expect(ReplyLayout("A\n12:00 noon\n10.6 miles") == nil)
    #expect(ReplyLayout("2026. Notes\n    - unstructured") == nil)
}

@Test func replyCodePreservesWhitespaceAndIgnoresListsInsideTheFence() throws {
    let code = "Title\n```swift\n   let value = 1\n\n1. Text\n## code\n```"
    #expect(
        ReplyLayout(code)?.blocks == [
            .paragraph("Title"), .code("swift", "   let value = 1\n\n1. Text\n## code"),
        ])
    #expect(ReplyLayout("```\n# Title\n") == nil)
    #expect(ReplyLayout("```abc !\ntest\n```") == nil)
    #expect(ReplyLayout(String(repeating: "- a\n", count: 65)) == nil)
    #expect(ReplyLayout("- a\n" + String(repeating: "🌦", count: 12_000)) == nil)
}
