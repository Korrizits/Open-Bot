import Foundation
import Testing

@testable import OpenBotCore

private func tripTable(_ values: [String], shortened: Bool = false) throws -> WebTable {
    try #require(
        WebTable(
            title: "Trips", columns: ["Route", "Fee"],
            rows: values.enumerated().map { ["Route \($0.offset+1)", $0.element] }, shortened: shortened))
}

@Test func aDirectTableCalculationBindsAnExactColumnAndOnePublicSite() throws {
    let samples: [(String, WebTableQuestion.Operation, String)] = [
        ("What is the average Fee on example.org?", .average, "$2"),
        ("Please calculate the sum of the Fee column from example.org.", .total, "$6"),
        ("What’s the highest “Fee” on www.example.org?", .highest, "Route 1, Route 3"),
        ("Give me the minimum of column Fee in example.org", .lowest, "$1"),
    ]
    let table = try tripTable(["$2.50", "$1", "$2.50", "—"])
    for (p, op, answer) in samples {
        let intent = try #require(WebIntent.suggest(Draft(text: p)))
        let metric = try #require(intent.calculation)
        #expect(intent.pageLimit == 1)
        #expect(metric.operation == op)
        #expect(metric.column == "Fee")
        let result = try metric.calculate([table])
        #expect(result.answer.contains(answer))
        #expect(result.answer.contains("[1]"))
        #expect(result.answer.contains("Left out 1"))
        #expect(result.summary.contains("3 numeric values"))
    }
    #expect(WebIntent.suggest(Draft(text: "What is the average Fee?")) == nil)
    #expect(WebTableQuestion.parse("average Fee where the location is Indy on this page") == nil)
    #expect(WebTableQuestion.parse("average of Fee and Minutes") == nil)
    #expect(WebTableQuestion.parse("never calculate the total Fee") == nil)
}

@Test func anAutomaticCalculationNeverGuessesWhichColumnOrWhichFormat() throws {
    let request = WebTableQuestion(operation: .total, column: "Fee")
    let good = try tripTable(["1.05", "1.5"])
    let repeated = try #require(
        WebTable(title: "Duplicate", columns: ["Trip", "Fee", "Fee"], rows: [["A", "4", "7"]]))
    let totals = try #require(
        WebTable(title: "Trips", columns: ["Route", "Fee"], rows: [["Park", "2"], ["Total", "2"]]))
    for tables in [
        [good, good], [repeated], [totals], [try tripTable(["1,010", "1,015"])],
        [try tripTable(["3", "4"], shortened: true)], [try tripTable(["n/a", "—"])],
        [try tripTable(["90%", "10%"])], [try tripTable(["18%", "$50"])], [],
    ] {
        #expect(throws: BotError.self) { try request.calculate(tables) }
    }
    let eu = try request.calculate([tripTable(["1,20", "2,4"])])
    #expect(eu.answer.contains("3,6"))
    #expect(throws: BotError.self) {
        try WebTableQuestion(operation: .total, column: "Cost").calculate([good])
    }
}

@Test @MainActor func directLocalTableAnswerSavesItsCitationAndDoesNotOverwriteANewDraft() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    let root = Post(role: .bot, text: "Route overview")
    let initial = Draft(text: "What is the total Fee on example.org?")
    try app.change { state in
        state.edit(id) {
            $0.posts.append(root)
            $0.draft = Draft(text: "Keep this draft")
            $0[draftFor: root.id] = initial
        }
    }
    let request = try #require(WebIntent.suggest(initial))
    let calculation = try #require(request.calculation).calculate([tripTable(["$0.10", "$0.20"])])
    var trail = BrowserTrail(question: request.question, limit: request.pageLimit)
    let site = try #require(URL(string: request.address))
    _ = try trail.add(page: site, title: "Test fees", text: "Ignored data", anchors: [], result: calculation)
    let draft = try trail.draft(updating: initial)
    let bot = try #require(app.conversation(id, at: root.id))
    let turn = try Turn(bot, in: app.state, draft: draft, interactive: true, thread: root.id)
    try app.change { $0.edit(id) { $0[draftFor: root.id].text = "Changed" } }
    #expect(throws: BotError.self) {
        try app.finishCalculation(calculation, original: initial, turn: turn)
    }
    #expect(app.conversation(id, at: root.id)?.draft.text == "Changed")
    try app.change { $0.edit(id) { $0[draftFor: root.id] = initial } }
    try app.finishCalculation(calculation, original: initial, turn: turn)
    #expect(!app.running(id))
    let saved = try #require(try disk.load().room(id))
    #expect(saved.draft.text == "Keep this draft")
    #expect(!saved[draftFor: root.id].ready)
    let answer = try #require(saved.posts.last)
    #expect(answer.role == .bot && answer.privateCommand)
    #expect(answer.threadID == root.id && answer.text.contains("$0.3"))
    #expect(TranscriptSources(saved.posts)[answer.id].first?.excerpt == calculation.summary)
    #expect(throws: BotError.self) {
        try app.finishCalculation(calculation, original: initial, turn: turn)
    }
}
