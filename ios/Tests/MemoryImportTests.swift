import Foundation
import Testing

@testable import OpenBotCore

@Test func memoryPreviewDeduplicatesOnlyRecognizedNotes() throws {
    let bot = Room(name: "Sky", memories: ["Use metric"])
    let list = try MemoryImport(text: "- Use metric\n• Hiking\n* hiking\nWalk to work", destination: bot)
    #expect(list.choices == ["Hiking", "Walk to work"])
    #expect(list.duplicates == 2)
    #expect(list.remaining == 39)
    #expect(try MemoryImport(text: #"{"memories":["One","Two"]}"#, destination: bot).choices == ["One", "Two"])
    #expect(try MemoryImport(text: #"["One","Two"]"#, destination: bot).choices == ["One", "Two"])
    for input in [
        "", " \n", #"{"messages":["Not a preference"]}"#, #"{"memories":["One"],"settings":["x"]}"#,
        #"["text",false]"#, String(repeating: "x", count: 601), "- Use metric",
    ] {
        #expect(throws: BotError.self) { try MemoryImport(text: input, destination: bot) }
    }
    #expect(throws: BotError.self) {
        try MemoryImport(text: "One", destination: Room(name: "G", isGroup: true))
    }
}

@MainActor @Test func selectingNotesIsAtomicAndCannotTriggerCommandsOrOverwriteChanges() throws {
    let disk = WorkspaceDisk(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: disk.directory) }
    let app = try Workshop(disk: disk)
    let id = try #require(app.state.primaryID)
    try app.change { state in
        state.edit(id) {
            $0.memories = (0..<38).map { "Item \($0)" }
            $0.draft = Draft(text: "Unsent")
        }
    }
    let bot = try #require(app.room(id))
    let list = try MemoryImport(text: "One\nForget 1\n/private\nStop", destination: bot)
    #expect(throws: BotError.self) { try app.importMemory(list, selecting: [0, 1, 3]) }
    #expect(throws: BotError.self) { try app.importMemory(list, selecting: [4]) }
    #expect(throws: BotError.self) { try app.importMemory(list, selecting: []) }
    #expect(app.room(id) == bot)
    try app.importMemory(list, selecting: [3, 1])
    let saved = try #require(try disk.load().room(id))
    #expect(saved.memories == bot.memories + ["Forget 1", "Stop"])
    #expect(saved.posts.isEmpty && saved.draft == bot.draft)
    #expect(throws: BotError.self) { try app.importMemory(list, selecting: [0]) }
    #expect(app.room(id) == saved)
}
