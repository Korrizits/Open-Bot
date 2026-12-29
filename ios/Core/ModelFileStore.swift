import CryptoKit
import Foundation

/// The picker grants access for a single read. Keep private, read-only copies
/// named by the app. Chat inputs never choose a file or a path for the runtime.
actor ModelFileStore {
    static let shared = ModelFileStore(disk: .local)
    enum Progress: Sendable, Equatable {
        case copying(Int64, total: Int64)
        case checking
    }

    private let folder: URL
    init(disk: WorkspaceDisk) {
        folder = disk.directory.appending(path: "Models/Imported", directoryHint: .isDirectory)
    }

    private func address(_ id: UUID) -> URL {
        folder.appending(path: id.uuidString + ".gguf")
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = folder
            try url.setResourceValues(values)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        #endif
    }

    private func size(_ url: URL) throws -> Int64 {
        guard url.isFileURL, url.pathExtension.lowercased() == "gguf",
            let info = try? FileManager.default.attributesOfItem(atPath: url.path),
            info[.type] as? FileAttributeType == .typeRegular,
            let length = (info[.size] as? NSNumber)?.int64Value, length > 0,
            length <= LocalModelInspection.byteLimit
        else { throw BotError("Choose a single .gguf file up to 1.7 GB, available in Files.") }
        return length
    }

    private func stream(
        _ file: URL, size: Int64, into destination: FileHandle? = nil,
        progress: @Sendable (Progress) -> Void = { _ in }
    ) throws -> String {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let mismatch = BotError("The size of the model changed. Import a complete file.")
        var hash = SHA256()
        var bytes: Int64 = 0
        let chunk = 1_048_576
        var next: Int64 = 0
        while let data = try autoreleasepool(invoking: { try input.read(upToCount: chunk) }), !data.isEmpty {
            try Task.checkCancellation()
            bytes += Int64(data.count)
            guard bytes <= size else { throw mismatch }
            hash.update(data: data)
            try destination?.write(contentsOf: data)
            if bytes >= next || bytes == size {
                next = bytes + 8 * Int64(chunk)
                progress(.copying(bytes, total: size))
            }
        }
        try Task.checkCancellation()
        guard bytes == size else { throw mismatch }
        try destination?.synchronize()
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func copy(
        from source: URL, name: String, expectedChecksum: String = "",
        progress: @Sendable (Progress) -> Void = { _ in }
    ) throws -> ImportedModel {
        let label = try ImportedModel.checkedName(name)
        let expected = try ImportedModel.checksum(expectedChecksum)
        try Task.checkCancellation()
        guard source.isFileURL else { throw BotError("Choose a model in Files.") }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let length = try size(source)
        try prepare()
        let files = FileManager.default
        let id = UUID()
        let temporary = folder.appending(path: id.uuidString + ".part")
        try Data().write(to: temporary, options: [.withoutOverwriting])
        defer { try? files.removeItem(at: temporary) }
        #if os(iOS)
            try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
        #endif
        let output = try FileHandle(forWritingTo: temporary)
        let digest: String
        do {
            digest = try stream(source, size: length, into: output, progress: progress)
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        guard expected == nil || expected == digest else {
            throw BotError("The file doesn’t match the SHA-256 checksum. Check the file and its source.")
        }
        progress(.checking)
        let info = try LocalModelInspection.inspect(temporary, size: length)
        try Task.checkCancellation()
        let file = ImportedModel(
            id: id, name: label, bytes: length, digest: digest,
            architecture: info.architecture, parameters: info.parameters, context: info.context)
        try file.validate()
        try files.moveItem(at: temporary, to: address(id))
        return file
    }

    func verifiedURL(for file: ImportedModel) throws -> URL {
        try file.validate()
        try Task.checkCancellation()
        let url = address(file.id)
        guard (try? size(url)) == file.bytes else {
            throw BotError(
                "This local model is missing or unavailable. Unlock the phone or reimport it in Models.")
        }
        let digest = try stream(url, size: file.bytes)
        guard digest == file.digest else {
            throw BotError(
                "This copy no longer matches your import. Remove it and import a trusted file again.")
        }
        let info = try LocalModelInspection.inspect(url, size: file.bytes)
        guard info.parameters == file.parameters, info.architecture == file.architecture,
            info.context == file.context
        else { throw LocalModelInspection.invalid }
        try Task.checkCancellation()
        return url
    }

    /// Called only once after a successful workspace load, before presenting
    /// the UI. Reclaim a copy left by a force-quit between move and save.
    nonisolated func recover(keeping files: [ImportedModel]) {
        let manager = FileManager.default
        let live = Set(files.map { $0.id.uuidString + ".gguf" })
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where !live.contains(name) {
            let ext = String(name.suffix(5))
            guard ext == ".part" || ext == ".gguf", let id = UUID(uuidString: String(name.dropLast(5))),
                name == id.uuidString + ext
            else { continue }
            let file = folder.appending(path: name)
            guard let attributes = try? manager.attributesOfItem(atPath: file.path),
                attributes[.type] as? FileAttributeType == .typeRegular
            else { continue }
            try? manager.removeItem(at: file)
        }
    }

    func discard(_ file: ImportedModel) throws {
        do { try FileManager.default.removeItem(at: address(file.id)) } catch CocoaError.fileNoSuchFile {}
    }
}
