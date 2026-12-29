import CryptoKit
import Foundation

/// Only reviewed weights compatible with the app's ChatML template can
/// reach the native runtime. File imports and model responses cannot pick a URL.
struct WeightManifest: Sendable {
    let source: URL
    let bytes: Int64
    let digest: String

    static let qwen15 = Self(
        source: URL(
            string:
                "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf?download=true"
        )!,
        bytes: 1_117_320_736,
        digest: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e")

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
            url.port == nil || url.port == 443, url.fragment == nil,
            let host = url.host?.lowercased()
        else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }

    func hasExpectedSize(_ file: URL) -> Bool {
        guard file.isFileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
            attrs[.type] as? FileAttributeType == .typeRegular, let size = attrs[.size] as? NSNumber
        else { return false }
        return size.int64Value == bytes
    }

    func verify(_ file: URL) throws {
        let error = BotError(
            "The model file is incomplete or doesn’t match the expected version. Try downloading it again.")
        guard hasExpectedSize(file) else { throw error }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hasher = SHA256()
        var count: Int64 = 0
        while let data = try autoreleasepool(invoking: { try input.read(upToCount: 1024 * 1024) }),
            !data.isEmpty
        {
            try Task.checkCancellation()
            count += Int64(data.count)
            guard count <= bytes else { throw error }
            hasher.update(data: data)
        }
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard count == bytes, actual == digest else { throw error }
    }
}

enum WeightProgress: Sendable, Equatable {
    case receiving(Int64)
    case verifying
}

private final class WeightTransfer: NSObject, URLSessionDownloadDelegate {
    let maximum: Int64
    let onProgress: @Sendable (WeightProgress) -> Void

    init(size: Int64, onProgress: @escaping @Sendable (WeightProgress) -> Void) {
        maximum = size
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard request.httpMethod == "GET", WeightManifest.allows(request.url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= maximum, totalBytesExpectedToWrite <= maximum else {
            downloadTask.cancel()
            return
        }
        // Report by megabyte instead of scheduling a UI update for every packet.
        if (totalBytesWritten - bytesWritten) / 1_000_000 != totalBytesWritten / 1_000_000 {
            onProgress(.receiving(totalBytesWritten))
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        // URLSession.download(for:delegate:) returns the file to the caller.
    }
}

actor OfflineWeights {
    static let shared = OfflineWeights(directory: WorkspaceDisk.local.directory.appending(path: "Models"))
    private let directory: URL
    private let manifest: WeightManifest
    private var verified = false
    private var transferring = false
    nonisolated let file: URL

    init(directory: URL, manifest: WeightManifest = .qwen15) {
        self.directory = directory
        self.manifest = manifest
        file = directory.appending(path: manifest.digest + ".gguf")
    }

    nonisolated var installed: Bool { manifest.hasExpectedSize(file) }

    // Recheck the hash before first use in a new process. The private
    // directory has one writer. Neither a chat nor a file picker writes here.
    func verifiedURL() throws -> URL {
        guard installed else {
            verified = false
            throw BotError("Download Qwen 2.5 1.5B in Settings → Models or select the included Qwen model.")
        }
        if !verified {
            try manifest.verify(file)
            verified = true
        }
        return file
    }

    func download(cellular: Bool, progress: @escaping @Sendable (WeightProgress) -> Void) async throws {
        guard !transferring else { throw BotError("A model is already downloading.") }
        guard WeightManifest.allows(manifest.source) else { throw BotError("Invalid model source.") }
        transferring = true
        defer { transferring = false }
        let delegate = WeightTransfer(size: manifest.bytes, onProgress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.allowsCellularAccess = cellular
        configuration.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: manifest.source, timeoutInterval: 90)
        request.allowsCellularAccess = cellular
        try Task.checkCancellation()
        let (temporary, response) = try await session.download(for: request, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            WeightManifest.allows(http.url)
        else {
            throw BotError("The model download didn’t finish. Reconnect and try again.")
        }
        progress(.verifying)
        try install(temporary)
    }

    func install(_ temporary: URL) throws {
        guard file != temporary else { throw BotError("Choose the downloaded file.") }
        try manifest.verify(temporary)
        try Task.checkCancellation()
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
            var folder = directory
            var settings = URLResourceValues()
            settings.isExcludedFromBackup = true
            try folder.setResourceValues(settings)
            try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
        #endif
        if files.fileExists(atPath: file.path) {
            _ = try files.replaceItemAt(file, withItemAt: temporary)
        } else {
            try files.moveItem(at: temporary, to: file)
        }
        verified = true
    }

    func remove() throws {
        guard !transferring else { throw BotError("Cancel the current download first.") }
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        verified = false
    }
}
