import Foundation
import Testing

@testable import OpenBotCore

// Scripts/test-proxy.cjs supplies an ephemeral loopback fixture. Never run an
// integration test against a configured connection or a real provider key.
@Test(
    .enabled(if: ProcessInfo.processInfo.environment["OPENBOT_IOS_LOOPBACK"] != nil),
    arguments: WireFormat.allCases)
func directLoopback(_ format: WireFormat) async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["OPENBOT_IOS_LOOPBACK"] ?? ""))
    let model = Connection(
        name: "Fixture", format: format, base: "http://127.0.0.1:\(port)/v1", model: "fixture")
    let input = Generation(instructions: "Synthetic prompt", messages: [.init(role: .user, text: "Hello!")])
    let names = try await DirectSession().models(model, key: "fixture-only")
    #expect(names == ["fixture", "test"])
    let text = try await DirectSession().complete(model, key: "fixture-only", generation: input) { _ in }
    #expect(text == "Local 🌅")
    var redirect = model
    redirect.base = "http://127.0.0.1:\(port)/redirect"
    await #expect(throws: BotError.self) {
        try await DirectSession().models(redirect, key: "fixture-only")
    }
    await #expect(throws: BotError.self) {
        try await DirectSession().complete(redirect, key: "fixture-only", generation: input) { _ in }
    }
}

@Test(
    .enabled(if: ProcessInfo.processInfo.environment["OPENBOT_IOS_LOOPBACK"] != nil),
    arguments: WireFormat.allCases)
@MainActor func directLoopbackConnectionCheck(_ format: WireFormat) async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["OPENBOT_IOS_LOOPBACK"] ?? ""))
    let model = Connection(
        name: "Fixture", format: format, base: "http://127.0.0.1:\(port)/check/v1", model: "fixture")
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    try app.change { workspace in
        workspace.models = [model]
        workspace.rooms[0].draft.text = "private marker"
        workspace.rooms[0].memories = ["private marker"]
        workspace.rooms[0].instructions = "private marker"
    }
    let before = app.state
    let result = try await app.checkConnection(model, approved: true)
    #expect(result.responseLength == "Local 🌅".count)
    #expect(app.state == before)
    #expect(try disk.load() == before)
}
