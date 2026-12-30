import Testing

@testable import OpenBotCore

@Test func handbackKeepsOnlyUnsentMovesAndTheLastFocus() {
    var progress = PageMoveProgress([.expand("Hours"), .down, .find("Sunday")], document: 7)
    #expect(progress.next() == .expand("Hours"))
    progress.finish(focus: "Hours")
    #expect(progress.next() == .down)
    // WebKit may have already scrolled when takeover cancelled the callback.
    #expect(progress.canResume(on: 7))
    #expect(progress.next() == .find("Sunday"))
    #expect(progress.focus == "Hours")
    progress.finish(focus: "Sunday")
    #expect(progress.focus == "Sunday")
    #expect(progress.next() == nil)
    #expect(!progress.canResume(on: 8))
}

@Test func pageMovesNeverRebindAfterNavigationOrBeforeTheFirstLoad() {
    var progress = PageMoveProgress<Int>([.top], document: nil)
    #expect(!progress.canResume(on: nil))
    #expect(!progress.canResume(on: 1))
    #expect(progress.next() == nil)
    let first = progress.bind(1)
    #expect(first)
    #expect(progress.canResume(on: 1))
    let changed = progress.bind(2)
    #expect(!changed)
    #expect(!progress.canResume(on: 2))
    #expect(!progress.canResume(on: nil))
}

@Test func rejectedPageMoveCanRetryOnTheSameDocument() {
    var progress = PageMoveProgress([.find("Hours"), .bottom], document: 1)
    #expect(progress.next() == .find("Hours"))
    progress.retry(.find("Hours"))
    #expect(progress.next() == .find("Hours"))
    progress.finish(focus: "Hours")
    #expect(progress.next() == .bottom)
    progress.finish(focus: nil)
    #expect(progress.focus == "Hours")
    #expect(progress.next() == nil)
}
