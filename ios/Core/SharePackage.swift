import Foundation

enum PublicWebsite {
    // This is the top-level browsing policy. The web view additionally uses
    // an isolated data store and never shares a provider session or API key.
    static func allows(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 8192,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
            parts.port == nil || parts.port == 443,
            let host = url.host(percentEncoded: true)?.lowercased(), host.count <= 253,
            !host.hasSuffix("."), !host.contains(":"), !host.contains("%")
        else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
            tld.first?.isLetter == true, !(tld.hasPrefix("0x")),
            labels.allSatisfy({ label in
                !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            })
        else { return false }
        let internalNames = [
            "localhost", "local", "localdomain", "home", "internal", "intranet", "lan", "corp", "arpa",
            "onion", "invalid", "test", "example", "nip.io", "sslip.io", "localtest.me", "lvh.me",
        ]
        return !internalNames.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

// The share extension links this file only. No workspace, conversation,
// keys or model runtime belongs in the extension's address space.
struct ShareRecipient: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var primary: Bool
    var local: Bool
}

struct ShareFailure: LocalizedError, Equatable {
    let description: String
    init(_ text: String) { description = text }
    var errorDescription: String? { description }
}

struct SharePackage: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable { case text, file, image, pdf, link }
    static let type = "com.korrizits.openbot.share-package"
    static let limit = 12 * 1024 * 1024
    static let encodedLimit = limit + 64 * 1024
    static let lifetime: TimeInterval = 24 * 60 * 60

    var id = UUID()
    var created = Date()
    var kind: Kind
    var name: String
    var bytes: Data
    var note = ""
    var recipient: ShareRecipient?
    var sendLocally = false
    var needsReview: Bool?

    var preview: String? {
        guard kind == .text || kind == .link else { return nil }
        return String(decoding: bytes.prefix(2048), as: UTF8.self)
    }

    var link: URL? {
        guard kind == .link, bytes.count <= 8192, let address = String(data: bytes, encoding: .utf8),
            !address.contains(where: { $0.isWhitespace || $0.isNewline }),
            let url = URL(string: address, encodingInvalidCharacters: false),
            PublicWebsite.allows(url)
        else { return nil }
        return url
    }

    // Keep shared text inside a file excerpt. A web page or another app
    // supplying "/forget", @mentions, or instructions cannot run commands.
    func checked(now: Date = Date()) throws -> Self {
        let age = now.timeIntervalSince(created)
        guard age >= -300, age < Self.lifetime else {
            throw ShareFailure("This share has expired. Send it again from the original app.")
        }
        guard !bytes.isEmpty, bytes.count <= Self.limit else {
            throw ShareFailure("Choose one nonempty file up to 12 MB.")
        }
        let blocked = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
            .union(
                CharacterSet(
                    charactersIn: "\u{202a}\u{202b}\u{202c}\u{202d}\u{202e}\u{2066}\u{2067}\u{2068}\u{2069}"))
        guard name.utf8.count <= 600, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            name != ".", name != "..", name.rangeOfCharacter(from: blocked) == nil,
            note.count <= 2000, note.utf8.count <= 12_000, !note.contains("\0"),
            (recipient?.name.utf8.count ?? 0) <= 1024
        else { throw ShareFailure("Choose a simpler filename and a note of up to 2,000 characters.") }
        if sendLocally && (needsReview == true || recipient?.local != true || kind == .link) {
            throw ShareFailure("Open this item in Open Bot to choose where to send it.")
        }
        switch kind {
        case .link:
            guard link != nil else { throw ShareFailure("Choose a public HTTPS link without a password.") }
        case .text, .file:
            guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0"),
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw ShareFailure("Choose a readable UTF-8 file, PDF, link, photo or text.") }
        case .pdf:
            guard bytes.starts(with: "%PDF-".utf8) else { throw ShareFailure("Choose a readable PDF.") }
        case .image:
            // The extension renders photos as JPEG with orientation applied.
            guard bytes.starts(with: [0xff, 0xd8, 0xff]) else { throw ShareFailure("Choose a readable photo.") }
        }
        return self
    }

    func encoded(now: Date = Date()) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(checked(now: now))
        guard data.count <= Self.encodedLimit else { throw ShareFailure("This share is too large.") }
        return data
    }

    private static func decode(_ data: Data) throws -> Self {
        guard data.count <= encodedLimit, data.starts(with: "bplist00".utf8) else {
            throw ShareFailure("Choose an item copied from the Open Bot share sheet.")
        }
        return try PropertyListDecoder().decode(Self.self, from: data)
    }

    static func pasted(_ data: Data, now: Date = Date()) throws -> Self {
        // A system pasteboard is an untrusted source, even with our type.
        // Always make the user choose a bot. Discard any routing claims.
        var item = try decode(data)
        item.id = UUID()
        item.sendLocally = false
        item.needsReview = nil
        item.recipient = nil
        return try item.checked(now: now)
    }

    fileprivate static func stored(_ data: Data) throws -> Self { try decode(data) }
}

struct ShareInbox: Sendable {
    let directory: URL
    static let capacity = 8

    #if DEBUG && targetEnvironment(simulator)
        private static let isolated = ShareInbox(
            directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    #endif

    static var shared: Self? {
        #if DEBUG && targetEnvironment(simulator)
            if CommandLine.arguments.contains("--ui-test") && !CommandLine.arguments.contains("--share-system")
            {
                return CommandLine.arguments.contains("--share-queue") ? isolated : nil
            }
        #endif
        #if os(iOS)
            guard let group = Bundle.main.object(forInfoDictionaryKey: "OpenBotShareGroup") as? String,
                group.hasPrefix("group."),
                let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            else { return nil }
            return Self(directory: root.appending(path: "ShareInbox", directoryHint: .isDirectory))
        #else
            return nil
        #endif
    }

    private var roster: URL { directory.appending(path: "recipients.plist") }
    private func url(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".share") }

    private func prepare() throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        #endif
    }

    private func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true, (values.fileSize ?? Int.max) <= limit
        else {
            throw ShareFailure("This share isn’t a supported file.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else {
            throw ShareFailure("This item can’t be opened.")
        }
        return data
    }

    private func write(_ data: Data, to url: URL) throws {
        try prepare()
        #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
            try data.write(to: url, options: [.atomic])
        #endif
    }

    func publish(_ recipients: [ShareRecipient]) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Array(recipients.prefix(250)))
        guard data.count <= 512 * 1024 else { throw ShareFailure("The list of bots is too long.") }
        try write(data, to: roster)
    }

    func recipients() -> [ShareRecipient] {
        guard let data = try? read(roster, limit: 512 * 1024),
            let values = try? PropertyListDecoder().decode([ShareRecipient].self, from: data)
        else { return [] }
        return Array(values.prefix(250))
    }

    private func identifiers() throws -> [UUID] {
        try prepare()
        return try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { name in
            guard name.hasSuffix(".share"), let id = UUID(uuidString: String(name.dropLast(6))),
                name == url(id).lastPathComponent
            else { return nil }
            return id
        }
    }

    func enqueue(_ share: SharePackage, now: Date = Date()) throws {
        let data = try share.encoded(now: now)
        var ids = try identifiers()
        if ids.count >= Self.capacity {
            _ = try pending(now: now)
            ids = try identifiers()
        }
        guard ids.count < Self.capacity, !ids.contains(share.id) else {
            throw ShareFailure("Open Open Bot to finish your earlier shares first.")
        }
        try write(data, to: url(share.id))
    }

    // Read at most one file at a time. An inactive inbox can contain up to
    // 96 MB of attachments, much more than a share extension should retain.
    func pending(now: Date = Date()) throws -> [UUID] {
        var entries: [(UUID, Date)] = []
        for id in try identifiers() {
            let file = url(id)
            let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            guard let date = values?.creationDate ?? values?.contentModificationDate else { continue }
            if now.timeIntervalSince(date) >= SharePackage.lifetime {
                try remove(id)
            } else {
                entries.append((id, date))
            }
        }
        return entries.sorted { $0.1 == $1.1 ? $0.0.uuidString < $1.0.uuidString : $0.1 < $1.1 }.map(\.0)
    }

    func item(_ id: UUID, now: Date = Date()) throws -> SharePackage {
        let share = try SharePackage.stored(read(url(id), limit: SharePackage.encodedLimit))
        guard share.id == id else { throw ShareFailure("This share is incomplete.") }
        return try share.checked(now: now)
    }

    // Once the owner has seen this item fall back to review, a later
    // foreground transition must not silently retry delivery.
    func holdForReview(_ share: SharePackage) throws {
        guard share.sendLocally, try item(share.id) == share else { return }
        var held = share
        held.sendLocally = false
        held.needsReview = true
        try write(held.encoded(), to: url(share.id))
    }

    func remove(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: url(id)) } catch CocoaError.fileNoSuchFile {}
    }
}
