import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo is created only for the current, explicitly approved request.
/// The stored JPEG is decoded and re-encoded without source metadata. No
/// file URL, original name, EXIF dictionary or GPS data enters the image part.
struct MessagePhoto: Equatable, Sendable {
    let jpeg: Data
    static let maximum = 4
    private static let invalid = BotError("Couldn’t prepare a photo. Remove it or send just the text.")
    private static let limit = 12 * 1024 * 1024

    @concurrent static func load(_ files: [Document], from disk: WorkspaceDisk) async throws -> [Self] {
        guard (1...maximum).contains(files.count), Set(files.map(\.id)).count == files.count else {
            throw invalid
        }
        return try files.map { file in
            try Task.checkCancellation()
            return try autoreleasepool {
                let url = disk.url(for: file)
                guard file.kind == .image, (1...limit).contains(file.byteCount),
                    let info = try? url.resourceValues(forKeys: [
                        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                    ]),
                    info.isRegularFile == true, info.isSymbolicLink == false, info.fileSize == file.byteCount,
                    let content = try? Data(contentsOf: url), content.count == file.byteCount
                else { throw invalid }
                return try MessagePhoto(content)
            }
        }
    }

    init(_ data: Data) throws {
        guard (1...Self.limit).contains(data.count),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...4096).contains(width), (1...4096).contains(height)
        else { throw Self.invalid }
        for size in [1280, 896] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            let bytes = NSMutableData()
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Self.invalid }
            let encoding: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: size == 1280 ? 0.82 : 0.74
            ]
            CGImageDestinationAddImage(output, image, encoding as CFDictionary)
            if CGImageDestinationFinalize(output), (1...1_048_576).contains(bytes.length) {
                jpeg = bytes as Data
                return
            }
        }
        throw Self.invalid
    }
}

enum PhotoPayload {
    private static let unavailable = BotError(
        "The model couldn’t accept photos in this format. Try sending text only.")

    /// The proxy translates the normal text envelope first. Attach image
    /// parts in Swift so binary data never enters the native login helper
    /// or its JSON bridge. Require the final message to be the current user.
    static func adding(_ photos: [MessagePhoto], to body: Data?, format: WireFormat) throws -> Data {
        guard let body, (1...MessagePhoto.maximum).contains(photos.count),
            var payload = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { throw unavailable }
        let list: String =
            switch format {
            case .responses: "input"
            case .gemini: "contents"
            default: "messages"
            }
        guard var messages = payload[list] as? [[String: Any]], var last = messages.popLast(),
            last["role"] as? String == "user"
        else { throw unavailable }
        let encoded = photos.map { $0.jpeg.base64EncodedString() }
        if format == .ollama {
            guard last["content"] is String, last["images"] == nil else { throw unavailable }
            last["images"] = encoded
        } else {
            let name = format == .gemini ? "parts" : "content"
            let textType = format == .responses ? "input_text" : "text"
            let original: [[String: Any]]
            if let text = last[name] as? String, format != .gemini {
                original = [["type": textType, "text": text]]
            } else if let parts = last[name] as? [[String: Any]], !parts.isEmpty,
                parts.allSatisfy({ part in
                    part["text"] is String && (format == .gemini || part["type"] as? String == textType)
                })
            {
                original = parts
            } else {
                throw unavailable
            }
            let images = try encoded.map { base64 -> [String: Any] in
                switch format {
                case .chat:
                    return ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + base64]]
                case .responses:
                    return ["type": "input_image", "image_url": "data:image/jpeg;base64," + base64]
                case .messages:
                    return [
                        "type": "image",
                        "source": ["type": "base64", "media_type": "image/jpeg", "data": base64],
                    ]
                case .gemini:
                    return ["inlineData": ["mimeType": "image/jpeg", "data": base64]]
                case .ollama:
                    throw unavailable
                }
            }
            last[name] = images + original
        }
        messages.append(last)
        payload[list] = messages
        return try JSONSerialization.data(withJSONObject: payload)
    }
}
