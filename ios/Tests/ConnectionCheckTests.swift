import Foundation
import Testing

@testable import OpenBotCore

private actor DiagnosticService: Inference {
    private(set) var requests: [Generation] = []
    private(set) var models: [Connection?] = []
    let answer: String
    init(_ answer: String = "OK") { self.answer = answer }

    func complete(_ request: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        requests.append(request)
        models.append(model)
        if answer == "wait" {
            try await Task.sleep(for: .seconds(20))
        }
        return answer
    }
}

@Test @MainActor func savedConnectionChecksAreIsolatedAndRequireAnUnchangedApprovedRoute() async throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let service = DiagnosticService()
    let app = try Workshop(disk: disk, engine: service)
    let item = Connection(name: "Demo", format: .chat, base: "https://example.org/v1", model: "checking")
    try app.change {
        $0.rooms[0].name = "Private name"
        $0.rooms[0].draft.text = "Do not send this"
        $0.rooms[0].posts = [Post(role: .user, text: "Previous note")]
        $0.rooms[0].memories = ["Personal detail"]
        $0.models = [item]
    }
    let start = app.state
    await #expect(throws: BotError.self) { try await app.checkConnection(item, approved: false) }
    var stale = item
    stale.base = "https://example.net/v1"
    await #expect(throws: BotError.self) { try await app.checkConnection(stale, approved: true) }
    await #expect(throws: BotError.self) { try await app.catalog(for: stale) }
    #expect(await service.requests.isEmpty)
    let result = try await app.checkConnection(item, approved: true)
    #expect(result.responseLength == 2)
    #expect(app.state == start && app.active.isEmpty)
    #expect(await service.models == [item])
    #expect(
        await service.requests == [
            Generation(
                instructions: "This is a connection test.",
                messages: [.init(role: .user, text: "Reply with OK.")])
        ])
    #expect(try disk.load() == start)
}

@Test @MainActor func connectionChecksCanStopAndEmptyAnswersDoNotPass() async throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let service = DiagnosticService("wait")
    let app = try Workshop(disk: disk, engine: service)
    let item = Connection(name: "Waiting", format: .chat, base: "https://example.org/v1", model: "test")
    try app.change { $0.models = [item] }
    let run = Task { try await app.checkConnection(item, approved: true) }
    for _ in 0..<100 {
        if await !service.requests.isEmpty { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    run.cancel()
    await #expect(throws: CancellationError.self) { try await run.value }
    #expect(await service.requests.count == 1)
    let empty = try Workshop(disk: disk, engine: DiagnosticService(" \n "))
    await #expect(throws: BotError.self) { try await empty.checkConnection(item, approved: true) }
}

@Test @MainActor func editingSavedProvidersKeepsCredentialsAndBotAssignmentsBoundToTheirOriginalRoute() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk, engine: DiagnosticService())
    for provider in PhoneProvider.allCases {
        var model = provider.connection(
            model: "original",
            location: provider == .azure
                ? "workspace" : provider == .cloudflare ? String(repeating: "a", count: 32) : nil)
        model.hasKey = true
        try app.change {
            $0.models = [model]
            $0.rooms[0].selection = .connection(model.id)
        }
        let changed = try app.configure(model, name: " New name ", model: "changed", streaming: false)
        #expect(changed.id == model.id && changed.base == model.base)
        #expect(changed.format == model.format && changed.hasKey && changed.provider == provider)
        #expect(changed.model == "changed" && changed.name == "New name" && !changed.streams)
        #expect(app.state.rooms[0].modelID == model.id)
        #expect(try disk.load().model(model.id) == changed)
        #expect(throws: BotError.self) {
            try app.configure(model, name: "Stale", model: "another", streaming: true)
        }
    }
    let plan = Connection.embedded(.chatGPT, model: "eligible", name: "GPT", account: UUID())
    let other = Connection(name: "Other", format: .chat, base: "https://example.org", model: "other")
    try app.change { $0.models = [plan, other] }
    #expect(throws: BotError.self) { try app.configure(plan, name: "GPT", model: "other", streaming: true) }
    #expect(throws: BotError.self) { try app.configure(plan, name: "GPT", model: "eligible", streaming: false) }
    #expect(throws: BotError.self) {
        try app.configure(plan, name: "other", model: "eligible", streaming: true)
    }
    #expect(
        try app.configure(plan, name: "Plan", model: "eligible", streaming: true).accountID == plan.accountID)
}
