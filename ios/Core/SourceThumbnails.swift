import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Only accepts the small JPEG produced by a canvas in our isolated WebKit
/// world. The image is stored separately from the source, chat and prompt.
enum SourceThumbnail {
    static let byteLimit = 32 * 1024
    static let width = 416
    static let height = 234

    static func valid(_ data: Data) -> Bool {
        guard data.count <= byteLimit, data.starts(with: [0xff, 0xd8, 0xff]),
            data.suffix(2).elementsEqual([0xff, 0xd9]),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
            CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            info[kCGImagePropertyPixelWidth as String] as? Int == width,
            info[kCGImagePropertyPixelHeight as String] as? Int == height,
            info[kCGImagePropertyGPSDictionary as String] == nil,
            info[kCGImagePropertyIPTCDictionary as String] == nil
        else { return false }
        return true
    }

    static func fromCanvas(_ string: String?) -> Data? {
        let prefix = "data:image/jpeg;base64,"
        guard let string, string.utf8.count <= byteLimit * 4 / 3 + 40,
            string.hasPrefix(prefix), let value = Data(base64Encoded: String(string.dropFirst(prefix.count))),
            valid(value)
        else { return nil }
        return value
    }
}

/// A successful reply owns its source cards visually. A failed or stopped
/// answer leaves the citations with the question so they can still be opened.
struct TranscriptSources {
    private var groups: [UUID: [WebSource]] = [:]
    init(_ posts: [Post]) {
        var questions: [UUID: Post] = [:]
        for post in posts {
            if let sources = post.webSources, !sources.isEmpty {
                groups[post.id] = sources
                if post.role == .user { questions[post.id] = post }
            }
            if post.role == .bot, post.status == .done, !post.text.isEmpty,
                let question = post.sourceQuestion, let original = questions[question],
                post.threadID == original.threadID, groups[post.id] == nil,
                let sources = groups.removeValue(forKey: original.id)
            {
                groups[post.id] = sources
            }
        }
    }

    subscript(id: UUID) -> [WebSource] { groups[id] ?? [] }
}

extension Workspace {
    var allowsSourceThumbnails: Bool { saveSourceThumbnails != false }

    fileprivate var usedSourceIDs: Set<UUID> {
        guard allowsSourceThumbnails else { return [] }
        var keep = Set<UUID>()
        func remember(_ sources: [WebSource]?) {
            if let sources { for source in sources { keep.insert(source.id) } }
        }
        for room in rooms {
            remember(room.draft.webSources)
            if let drafts = room.threadDrafts { for draft in drafts.values { remember(draft.webSources) } }
            for post in room.posts { remember(post.webSources) }
        }
        return keep
    }
}

/// Bounded, best-effort cache. If an image is missing the citation still
/// opens. A source shared by two participants survives either chat's reset.
@MainActor @Observable final class SourceThumbnails {
    static let maximum = 128
    private let folder: URL
    private(set) var available = Set<UUID>()
    @ObservationIgnored private var oldestFirst: [UUID] = []

    init(disk: WorkspaceDisk, state: Workspace) {
        folder = disk.directory.appendingPathComponent("SourceImages", isDirectory: true)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard
            let saved = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys))
        else { return }
        var dates: [UUID: Date] = [:]
        for file in saved {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                file.lastPathComponent == fileName(id),
                let info = try? file.resourceValues(forKeys: keys),
                info.isRegularFile == true, info.isSymbolicLink != true
            else { continue }
            dates[id] = info.contentModificationDate ?? .distantPast
        }
        oldestFirst = dates.sorted { $0.value < $1.value }.map(\.key)
        available = Set(oldestFirst)
        trim(to: state)
    }

    private func fileName(_ id: UUID) -> String { id.uuidString + ".jpg" }
    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(fileName(id)) }

    func image(for id: UUID) -> Data? {
        guard available.contains(id) else { return nil }
        let url = file(id)
        guard
            let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
            info.isRegularFile == true, info.isSymbolicLink != true,
            (info.fileSize ?? Int.max) <= SourceThumbnail.byteLimit, let data = try? Data(contentsOf: url),
            SourceThumbnail.valid(data)
        else { return nil }
        return data
    }

    func save(_ images: [UUID: Data], in state: Workspace) {
        guard !images.isEmpty, state.allowsSourceThumbnails else { return }
        let keep = state.usedSourceIDs
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (id, data) in images where keep.contains(id) && !available.contains(id) {
                guard SourceThumbnail.valid(data) else { continue }
                #if os(iOS)
                    try data.write(to: file(id), options: [.atomic, .completeFileProtection])
                #else
                    try data.write(to: file(id), options: [.atomic])
                #endif
                available.insert(id)
                oldestFirst.append(id)
            }
        } catch {
            // A cache write must never turn a saved source into a failed send.
        }
        trim(to: state)
    }

    func trim(to state: Workspace) {
        guard !available.isEmpty else { return }
        let used = state.usedSourceIDs
        let retained = oldestFirst.filter(used.contains).suffix(Self.maximum)
        let next = Set(retained)
        guard next != available else { return }
        for id in available.subtracting(next) { try? FileManager.default.removeItem(at: file(id)) }
        oldestFirst = Array(retained)
        available = next
    }
}
