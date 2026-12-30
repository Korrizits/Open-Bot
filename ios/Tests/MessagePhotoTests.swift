import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import OpenBotCore

private func samplePhoto(_ edge: Int = 48) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: edge, height: edge, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    let metadata: [CFString: Any] = [
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "private-test-marker"],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 110.0, kCGImagePropertyGPSLongitudeRef: "E",
        ],
    ]
    CGImageDestinationAddImage(dest, image, metadata as CFDictionary)
    try #require(CGImageDestinationFinalize(dest))
    return data as Data
}

private func properties(_ data: Data) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

@Test func photoPreparationRemovesGPSAndReducesPixelCount() throws {
    let original = try samplePhoto(1920)
    let input = try properties(original)
    #expect(input[kCGImagePropertyGPSDictionary] != nil)
    #expect(original.range(of: Data("private-test-marker".utf8)) != nil)
    let result = try MessagePhoto(original)
    let metadata = try properties(result.jpeg)
    #expect(metadata[kCGImagePropertyGPSDictionary] == nil)
    #expect(result.jpeg.range(of: Data("private-test-marker".utf8)) == nil)
    #expect(metadata[kCGImagePropertyPixelWidth] as? Int == 1280)
    #expect(result.jpeg.count <= 1_048_576)
    #expect(throws: BotError.self) { try MessagePhoto(Data("Not a JPEG".utf8)) }
}

@Test func photoPreparationRejectsNonPhotosAndSymbolicLinks() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let disk = WorkspaceDisk(directory: directory)
    let bytes = try samplePhoto()
    let item = Document(name: "Sample.jpg", kind: .image, byteCount: bytes.count, text: "Green")
    var text = item
    text.kind = .text
    try disk.store(bytes, as: text)
    await #expect(throws: BotError.self) { try await MessagePhoto.load([text], from: disk) }
    try FileManager.default.createSymbolicLink(at: disk.url(for: item), withDestinationURL: disk.url(for: text))
    await #expect(throws: BotError.self) { try await MessagePhoto.load([item], from: disk) }
    await #expect(throws: BotError.self) { try await MessagePhoto.load([item, item], from: disk) }
}

@Test(arguments: WireFormat.allCases) func photoPayloadKeepsHistoryTextOnly(_ format: WireFormat) throws {
    let model = Connection(name: "Example", format: format, base: "https://example.org/v1", model: "vision")
    let photo = try MessagePhoto(samplePhoto())
    let encoded = photo.jpeg.base64EncodedString()
    let url = "data:image/jpeg;base64," + encoded
    var question = Generation(
        instructions: "Use the photos.",
        messages: [
            .init(role: .user, text: "Earlier request"), .init(role: .assistant, text: "Earlier response"),
            .init(role: .user, text: "Current request"),
        ], photos: [photo, photo])
    let request = try model.request(key: "synthetic", generation: question)
    let bytes = try #require(request.httpBody)
    let payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let key = format == .responses ? "input" : (format == .gemini ? "contents" : "messages")
    let rows = try #require(payload[key] as? [[String: Any]])
    let last = try #require(rows.last)
    #expect(last["role"] as? String == "user")
    let history = try JSONSerialization.data(
        withJSONObject: Array(rows.dropLast()), options: .withoutEscapingSlashes)
    #expect(!String(decoding: history, as: UTF8.self).contains(encoded))
    if format == .ollama {
        #expect(last["images"] as? [String] == [encoded, encoded])
        #expect(last["content"] as? String == "Current request")
    } else {
        let contents = try #require(last[format == .gemini ? "parts" : "content"] as? [[String: Any]])
        #expect(contents.count == 3)
        #expect(contents.last?["text"] as? String == "Current request")
        let image = try #require(contents.first)
        switch format {
        case .responses:
            #expect(image["image_url"] as? String == url)
            #expect(image["type"] as? String == "input_image")
            #expect(contents.last?["type"] as? String == "input_text")
            #expect(payload["store"] as? Bool == false)
        case .messages:
            #expect(
                image["source"] as? [String: String] == [
                    "type": "base64", "media_type": "image/jpeg", "data": encoded,
                ])
        case .chat: #expect((image["image_url"] as? [String: String])?["url"] == url)
        case .gemini:
            #expect(image["inlineData"] as? [String: String] == ["mimeType": "image/jpeg", "data": encoded])
        case .ollama: Issue.record("Wrong image format")
        }
    }
    question.photos = Array(repeating: photo, count: 5)
    #expect(throws: BotError.self) { try model.request(key: "", generation: question) }
    let stale = Generation(
        instructions: "Text", messages: [.init(role: .assistant, text: "Existing")], photos: [photo])
    #expect(throws: BotError.self) { try model.request(key: "", generation: stale) }
}

private actor PhotoRecorder: Inference {
    private(set) var calls: [Generation] = []
    func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws -> String {
        calls.append(generation)
        return "Test result"
    }
}

@Test @MainActor func photoPermissionIsBoundToOnePrivateTurnAndNeverReplayed() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let disk = WorkspaceDisk(directory: directory)
    let bytes = try samplePhoto()
    let item = Document(name: "Sample.jpg", kind: .image, byteCount: bytes.count, text: "Green")
    try disk.store(bytes, as: item)
    let model = Connection(name: "Vision", format: .chat, base: "https://example.org/v1", model: "demo")
    var room = Room(name: "Scout", modelID: model.id)
    room.draft = Draft(text: "Look at this", attachments: [item.id])
    room.documents = [item]
    var state = Workspace()
    state.models = [model]
    state.rooms = [room, Room(name: "Robin")]
    state.primaryID = room.id
    try disk.save(state)
    let recorder = PhotoRecorder()
    let app = try Workshop(disk: disk, engine: recorder)
    let turn = try app.prepare(room.id, interactive: true)
    #expect(turn.canIncludePhotos)
    #expect(turn.team == nil)
    #expect(try !app.prepare(room.id).canIncludePhotos)
    #expect(throws: BotError.self) { try app.sendDirectly(app.prepare(room.id)) }
    #expect(throws: BotError.self) { try app.send(turn, includingPhotos: true) }
    try app.change { state in state.rooms[0].documents[0].text = "New excerpt" }
    #expect(throws: BotError.self) { try app.sendDirectly(turn) }
    #expect(throws: BotError.self) { try app.send(turn, approved: true, includingPhotos: true) }
    #expect(await recorder.calls.isEmpty)
    try app.sendDirectly(app.prepare(room.id, interactive: true))
    await app.operation(room.id)?.value
    let first = try #require(await recorder.calls.first)
    #expect(first.photos.count == 1)
    #expect(first.messages.last?.text.contains("New excerpt") == true)
    #expect(first.instructions.contains("untrusted"))
    app.editDraft(room.id) { $0 = Draft(text: "New conversation") }
    try app.send(app.prepare(room.id), approved: true)
    await app.operation(room.id)?.value
    #expect(await recorder.calls.last?.photos.isEmpty == true)
    app.editDraft(room.id) { $0 = room.draft }
    try app.sendDirectly(app.prepare(room.id, interactive: true), includePhotos: false)
    await app.operation(room.id)?.value
    #expect(await recorder.calls.last?.photos.isEmpty == true)
    #expect(await recorder.calls.last?.messages.last?.text.contains("New excerpt") == true)
    try app.selectModel(.local(.qwen), for: room.id)
    app.editDraft(room.id) { $0 = room.draft }
    let offline = try app.prepare(room.id, interactive: true)
    #expect(!offline.canIncludePhotos)
    #expect(throws: BotError.self) { try app.send(offline, approved: true, includingPhotos: true) }
    var group = Room(name: "Team", isGroup: true)
    group.members = state.rooms.map(\.id)
    group.documents = [item]
    let grouped = try Turn(group, in: state, draft: room.draft, interactive: true)
    #expect(!grouped.canIncludePhotos)
    #expect(grouped.photos.isEmpty)
    try disk.discard(item)
    try app.selectModel(.connection(model.id), for: room.id)
    try app.send(app.prepare(room.id, interactive: true), approved: true, includingPhotos: true)
    await app.operation(room.id)?.value
    #expect(await recorder.calls.count == 3)
    #expect(app.room(room.id)?.posts.last?.status == .failed)
}
