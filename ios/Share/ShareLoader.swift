import Foundation
import ImageIO
import UniformTypeIdentifiers

// Only consume representations supplied by the host app. This extension
// never opens a URL, resolves links, calls a model or looks up a credential.
enum ShareLoader {
    @MainActor static func load(_ inputs: [Any]) async throws -> SharePackage {
        let items = inputs.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        guard items.count == 1, let source = items.first else {
            throw ShareFailure("Share one photo, PDF, text file, link or selection at a time.")
        }
        let offered = source.registeredTypeIdentifiers.compactMap { UTType($0) }
        if let type = offered.first(where: { $0.conforms(to: .image) }) {
            return try await file(source, type: type, kind: .image)
        }
        if offered.contains(where: { $0.conforms(to: .pdf) }) {
            return try await file(source, type: .pdf, kind: .pdf)
        }
        if !offered.contains(where: { $0.conforms(to: .fileURL) }),
            source.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        {
            let address = try await textRepresentation(source, as: .url)
            guard let value = URL(string: address, encodingInvalidCharacters: false) else {
                throw ShareFailure("Couldn’t read this link.")
            }
            return try SharePackage(
                kind: .link, name: value.host ?? "Link", bytes: Data(value.absoluteString.utf8)
            )
            .checked()
        }
        if let type = offered.first(where: {
            $0.conforms(to: .json) || $0.conforms(to: .commaSeparatedText)
                || $0.conforms(to: .plainText)
        }),
            offered.contains(where: { $0.conforms(to: .fileURL) }) || !type.conforms(to: .plainText)
        {
            return try await file(source, type: type, kind: .file)
        }
        guard let type = offered.first(where: { $0.conforms(to: .plainText) }) else {
            throw ShareFailure("Choose a photo, PDF, text file, HTTPS link or text.")
        }
        let text = try await textRepresentation(source, as: type)
        return try SharePackage(kind: .text, name: "Shared text.txt", bytes: Data(text.utf8)).checked()
    }

    // UIKit share hosts can vend plain text under public.plain-text,
    // public.utf8-plain-text or a more specific subtype. Request what the host
    // advertises. Requiring NSString object conformance alone rejects some of them.
    @MainActor private static func textRepresentation(_ source: NSItemProvider, as type: UTType) async throws
        -> String
    {
        let value: String? = await withCheckedContinuation { continuation in
            source.loadItem(forTypeIdentifier: type.identifier, options: nil) { @Sendable item, _ in
                if type == .url, let url = item as? URL, !url.isFileURL {
                    continuation.resume(returning: url.absoluteString)
                } else if let value = item as? String {
                    continuation.resume(returning: value)
                } else if let text = item as? NSAttributedString {
                    continuation.resume(returning: text.string)
                } else if let data = item as? Data, data.count <= SharePackage.limit {
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        if let value {
            guard value.utf8.count <= SharePackage.limit else {
                throw ShareFailure("Choose up to 12 MB of text.")
            }
            return value
        }
        let data: Data? = await withCheckedContinuation { continuation in
            source.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data else {
            throw ShareFailure("Couldn’t read this selection. Try sharing it as plain text.")
        }
        guard data.count <= SharePackage.limit else { throw ShareFailure("Choose up to 12 MB of text.") }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ShareFailure("This selection isn’t UTF-8 text.")
        }
        return text
    }

    @MainActor private static func file(
        _ source: NSItemProvider, type: UTType, kind: SharePackage.Kind
    ) async throws -> SharePackage {
        let name = source.suggestedName
        return try await withCheckedThrowingContinuation {
            (completion: CheckedContinuation<SharePackage, Error>) in
            // The provider may remove its temporary file when the callback
            // returns. Finish the bounded read inside that callback.
            source.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                do {
                    guard let url, url.isFileURL else { throw ShareFailure("Couldn’t load this file.") }
                    let values = try url.resourceValues(forKeys: [
                        .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
                    ])
                    guard values.isRegularFile == true, values.isSymbolicLink != true,
                        (values.fileSize ?? Int.max) <= SharePackage.limit
                    else {
                        throw ShareFailure("Choose a file up to 12 MB.")
                    }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    guard var bytes = try handle.read(upToCount: SharePackage.limit + 1), !bytes.isEmpty,
                        bytes.count <= SharePackage.limit
                    else { throw ShareFailure("Choose a nonempty file up to 12 MB.") }
                    var label = name ?? url.lastPathComponent
                    if kind == .image {
                        bytes = try jpeg(bytes)
                        label = "Shared photo.jpg"
                    } else if !label.contains("."), let suffix = type.preferredFilenameExtension {
                        label += "." + suffix
                    }
                    let item = try SharePackage(kind: kind, name: label, bytes: bytes).checked()
                    completion.resume(returning: item)
                } catch { completion.resume(throwing: error) }
            }
        }
    }

    // Bake orientation into resized pixels without carrying GPS, EXIF,
    // comments or the original photo name into the shared container.
    static func jpeg(_ data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ShareFailure("Choose a different photo.") }
        CGImageDestinationAddImage(
            writer, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw ShareFailure("Couldn’t prepare this photo.") }
        return output as Data
    }
}
