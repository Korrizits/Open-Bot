import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import OpenBotCore

private func previewJPEG(width: Int = SourceThumbnail.width, height: Int = SourceThumbnail.height) throws
    -> Data
{
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.3, green: 0.5, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
        CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return output as Data
}

private func article(_ number: Int) throws -> WebSource {
    try WebSource(
        title: "Field guide", url: URL(string: "https://example.org/trail/\(number)")!, excerpt: "Stone steps.")
}

@Test func sourcePreviewRejectsMalformedOrOversizedImagesAndDataURLs() throws {
    let jpeg = try previewJPEG()
    #expect(SourceThumbnail.valid(jpeg))
    #expect(!SourceThumbnail.valid(Data(jpeg.dropLast())))
    #expect(!SourceThumbnail.valid(Data(repeating: 1, count: 1_000_000)))
    let small = try previewJPEG(width: 16, height: 10)
    #expect(!SourceThumbnail.valid(small))
    #expect(SourceThumbnail.fromCanvas("data:image/jpeg;base64," + jpeg.base64EncodedString()) == jpeg)
    #expect(SourceThumbnail.fromCanvas("data:image/png;base64," + jpeg.base64EncodedString()) == nil)
    #expect(SourceThumbnail.fromCanvas("https://example.org/photo.jpg") == nil)
    #expect(SourceThumbnail.fromCanvas("data:image/jpeg;base64," + String(repeating: "A", count: 50000)) == nil)
}

@MainActor @Test func sourcePreviewSurvivesReopenFollowsReferencesAndStaysOutOfTheWorkspace() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = WorkspaceDisk(directory: root)
    let app = try Workshop(disk: disk)
    let jpeg = try previewJPEG()
    let source = try article(1)
    let user = Post(role: .user, text: "Summarize", webSources: [source])
    let first = try #require(app.state.primaryID)
    var other = Room(name: "Sample")
    other.posts = [user]
    try app.change { workspace in
        workspace.edit(first) { $0.draft.webSources = [source] }
        workspace.rooms.append(other)
    }
    app.thumbnails.save([source.id: jpeg, UUID(): jpeg], in: app.state)
    #expect(app.thumbnails.available == [source.id])
    #expect(app.thumbnails.image(for: source.id) == jpeg)
    let bytes = try Data(contentsOf: root.appendingPathComponent("workspace.json"))
    #expect(!String(decoding: bytes, as: UTF8.self).contains(String(jpeg.base64EncodedString().prefix(64))))
    let fresh = try Workshop(disk: disk)
    #expect(fresh.thumbnails.image(for: source.id) == jpeg)
    try fresh.change { $0.edit(first) { $0.draft = Draft() } }
    #expect(fresh.thumbnails.image(for: source.id) == jpeg)
    try fresh.change { workspace in
        workspace.edit(other.id) {
            $0.posts[0].webSources = nil
            $0[draftFor: user.id] = Draft(text: "New question", webSources: [source])
        }
    }
    #expect(fresh.thumbnails.image(for: source.id) == jpeg)
    try fresh.change { $0.edit(other.id) { $0[draftFor: user.id] = Draft() } }
    #expect(fresh.thumbnails.available.isEmpty)
    #expect(
        try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("SourceImages").path)
            .isEmpty)
}

@MainActor @Test func sourceImageCacheIsBoundedAndClearedByOptOut() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = try Workshop(disk: WorkspaceDisk(directory: root))
    let jpeg = try previewJPEG()
    let sources = try (0...SourceThumbnails.maximum).map(article)
    try app.change { workspace in
        workspace.rooms[0].posts = sources.map { Post(role: .user, text: "Read", webSources: [$0]) }
    }
    app.thumbnails.save([sources[0].id: jpeg], in: app.state)
    app.thumbnails.save(
        Dictionary(uniqueKeysWithValues: sources.dropFirst().map { ($0.id, jpeg) }), in: app.state)
    #expect(app.thumbnails.available.count == SourceThumbnails.maximum)
    #expect(app.thumbnails.image(for: sources[0].id) == nil)
    try app.change { $0.saveSourceThumbnails = false }
    app.thumbnails.save([sources[0].id: jpeg], in: app.state)
    #expect(app.thumbnails.available.isEmpty)
    #expect(app.state.rooms[0].posts.first?.webSources == [sources[0]])
    #expect(
        try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("SourceImages").path)
            .isEmpty)
}

@Test func sourceCardsFollowOnlyTheCompletedReplyInTheSameThread() throws {
    let source = try article(2)
    let question = Post(role: .user, text: "Read", webSources: [source])
    var reply = Post(role: .bot, text: "Some text", status: .streaming, sourceQuestion: question.id)
    let first = TranscriptSources([question, reply])
    #expect(first[question.id] == [source])
    #expect(first[reply.id].isEmpty)
    reply.status = .done
    let complete = TranscriptSources([question, reply])
    #expect(complete[reply.id] == [source])
    #expect(complete[question.id].isEmpty)
    reply.threadID = question.id
    #expect(TranscriptSources([question, reply])[reply.id].isEmpty)
    reply.threadID = nil
    reply.status = .failed
    #expect(TranscriptSources([question, reply])[question.id] == [source])
}
