import Foundation
import Testing

@testable import OpenBotCore

@Test func websiteDraftUsesOnlyThePurposeAndOwnersInputOnTheChosenLocalModel() throws {
    for purpose in WebsiteDraft.Purpose.allCases {
        let item = try WebsiteDraft(purpose: purpose, limit: 90, multiline: false)
        let request = try item.request("Ask about parking", model: .qwen)
        #expect(request.localModel == .qwen)
        #expect(request.messages.count == 1)
        #expect(request.messages.first?.role == .user)
        #expect(request.messages.first?.text == "Ask about parking")
        #expect(request.instructions.contains(purpose.rawValue))
        #expect(!request.instructions.contains("http"))
        #expect(request.photos.isEmpty)
        #expect(throws: BotError.self) { try item.request("", model: .automatic) }
        #expect(throws: BotError.self) { try item.request(String(repeating: "z", count: 1201), model: .qwen) }
    }
}

@Test func websiteDraftRespectsTheExactUTF16LimitOfAnHTMLField() throws {
    let short = try WebsiteDraft(purpose: .subject, limit: 2, multiline: false)
    #expect(try short.check("  OK  ") == "OK")
    #expect(try short.check("🌲") == "🌲")
    #expect(throws: BotError.self) { try short.check("🌲x") }
    #expect(throws: BotError.self) { try WebsiteDraft(purpose: .title, limit: 241, multiline: false) }
    #expect(throws: BotError.self) { try WebsiteDraft(purpose: .comment, limit: -1, multiline: true) }
    #expect(throws: BotError.self) { try WebsiteDraft(purpose: .comment, limit: 2001, multiline: true) }
    let title = try WebsiteDraft(purpose: .subject, limit: 100, multiline: false)
    for bad in ["", "    ", "Hello\nworld", "B\u{202e}idi", "nul\u{0}l"] {
        #expect(throws: BotError.self) { try title.check(bad) }
    }
    let comment = try WebsiteDraft(purpose: .comment, limit: 80, multiline: true)
    #expect(try comment.check("A\nB") == "A\nB")
}
