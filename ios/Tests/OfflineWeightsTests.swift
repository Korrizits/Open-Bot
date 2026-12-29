import CryptoKit
import Foundation
import Testing

@testable import OpenBotCore

@Test func cancelledModelRequestNeverOpensANetworkTask() async throws {
    let fixture = try WeightTest()
    defer { fixture.clean() }
    let target = fixture.weights
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await target.download(cellular: false) { _ in Issue.record("Unexpected transfer") }
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(!target.installed)
}

private struct WeightTest {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manifest: WeightManifest
    let weights: OfflineWeights
    let sample = Data("local model".utf8)

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        manifest = WeightManifest(
            source: WeightManifest.qwen15.source, bytes: Int64(sample.count),
            digest: SHA256.hash(data: sample).map { String(format: "%02x", $0) }.joined())
        weights = OfflineWeights(directory: directory.appending(path: "Models"), manifest: manifest)
    }

    func temp(_ data: Data) throws -> URL {
        let url = directory.appending(path: UUID().uuidString)
        try data.write(to: url)
        return url
    }

    func clean() { try? FileManager.default.removeItem(at: directory) }
}

@Test func optionalModelInstallsOnlyExactWeightsAndNeverReplacesGoodDataOnFailure() async throws {
    let f = try WeightTest()
    defer { f.clean() }
    #expect(!f.weights.installed)
    await #expect(throws: BotError.self) { try await f.weights.verifiedURL() }
    try await f.weights.install(f.temp(f.sample))
    #expect(f.weights.installed)
    let url = try await f.weights.verifiedURL()
    #expect(try Data(contentsOf: url) == f.sample)
    for bad in [Data(), Data(repeating: 1, count: f.sample.count), f.sample + f.sample] {
        let file = try f.temp(bad)
        await #expect(throws: BotError.self) { try await f.weights.install(file) }
        #expect(try Data(contentsOf: url) == f.sample)
    }
    try await f.weights.remove()
    #expect(!f.weights.installed)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    await #expect(throws: BotError.self) { try await f.weights.verifiedURL() }
}

@Test func optionalModelRejectsLinksAndRechecksSameSizeChangesOnNextLaunch() async throws {
    let f = try WeightTest()
    defer { f.clean() }
    let file = try f.temp(f.sample)
    let link = f.directory.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    await #expect(throws: BotError.self) { try await f.weights.install(link) }
    #expect(!f.weights.installed)
    try await f.weights.install(file)
    let saved = try await f.weights.verifiedURL()
    try Data(repeating: 42, count: f.sample.count).write(to: saved)
    let reopened = OfflineWeights(directory: saved.deletingLastPathComponent(), manifest: f.manifest)
    await #expect(throws: BotError.self) { try await reopened.verifiedURL() }
    try await reopened.install(f.temp(f.sample))
    #expect(try await reopened.verifiedURL() == saved)
}

@Test func optionalModelCanOnlyFollowEncryptedHuggingFaceDownloads() {
    #expect(WeightManifest.allows(WeightManifest.qwen15.source))
    #expect(WeightManifest.allows(URL(string: "https://us.aws.cdn.hf.co/file")))
    for address in [
        "https://huggingface.co.example.org/file", "https://nothf.co/file", "https://127.0.0.1/file",
        "http://huggingface.co/file", "https://cdn.hf.co:1234/file", "file:///private/model.gguf",
    ] {
        #expect(!WeightManifest.allows(URL(string: address)))
    }
    #expect(!WeightManifest.allows(nil))
}

@Test func optionalModelSelectionNeverAddsAnEndpointOrTriggersADownload() throws {
    var room = Room(name: "Writer", modelID: UUID())
    room.selection = .local(.qwen15)
    #expect(room.modelID == nil)
    let stored = try JSONEncoder().encode(room)
    let restored = try JSONDecoder().decode(Room.self, from: stored)
    #expect(restored.selection == .local(.qwen15))
    let task = try Turn(restored, in: Workspace(), draft: Draft(text: "Hello"))
    #expect(task.remote.isEmpty)
    #expect(task.speakers.first?.localModel == .qwen15)
}
