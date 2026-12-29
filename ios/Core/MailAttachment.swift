import CryptoKit
import Foundation

/// A draft references an exact file or page in its own chat. No attachment
/// bytes enter the chat index, outgoing model requests or the text share sheet.
struct MailAttachment: Codable, Equatable, Identifiable, Sendable {
    enum Source: Codable, Hashable, Sendable {
        case document(UUID)
        case page(UUID, revision: UUID)

        var id: UUID {
            switch self {
            case .page(let id, _), .document(let id): id
            }
        }
    }

    let source: Source
    let name: String
    let mediaType: String
    let size: Int
    let digest: String
    var id: UUID { source.id }
    static let maximum = 12 * 1024 * 1024
    static let changed = BotError(
        "An attachment changed or was removed. Edit the draft and select the file again.")

    static func validate(_ files: [Self]) throws {
        guard files.count <= 4, Set(files.map(\.id)).count == files.count,
            Set(files.map { $0.name.key }).count == files.count
        else { throw BotError("Select up to four attachments with different names.") }
        guard files.allSatisfy({ (1...maximum).contains($0.size) }),
            files.reduce(0, { $0 + $1.size }) <= maximum
        else { throw BotError("Choose attachments up to 12 MB in total.") }
    }

    fileprivate static func filename(_ title: String, ext: String) -> String {
        let plain = BotFileExcerpt.displayName(title)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let label =
            plain.isEmpty ? "Attachment" : String(String.UnicodeScalarView(plain.unicodeScalars.prefix(55)))
        return label + "." + ext
    }

    func matches(_ room: Room) -> Bool {
        switch source {
        case .document(let id):
            guard let file = room.document(id) else { return false }
            let type = Self.details(file)
            return file.byteCount == size && type.name == name && type.mediaType == mediaType
        case .page(let id, let revision):
            return room.savedPages.contains { $0.id == id && $0.current.id == revision }
        }
    }

    fileprivate static func details(_ file: Document) -> (name: String, mediaType: String) {
        let label = file.name as NSString
        let ext: String
        let type: String
        switch file.kind {
        case .image: (ext, type) = ("jpg", "image/jpeg")
        case .pdf: (ext, type) = ("pdf", "application/pdf")
        case .text:
            switch label.pathExtension.lowercased() {
            case "csv": (ext, type) = ("csv", "text/csv")
            case "json": (ext, type) = ("json", "application/json")
            case "md": (ext, type) = ("md", "text/markdown")
            default: (ext, type) = ("txt", "text/plain")
            }
        }
        return (filename((label.lastPathComponent as NSString).deletingPathExtension, ext: ext), type)
    }
}

/// Transient, bounded copies prepared only on the owner's request. The Mail
/// composer receives the exact bytes that passed the final digest comparison.
struct MailFile: Equatable, Sendable {
    let reference: MailAttachment
    let data: Data

    @concurrent static func open(_ source: MailAttachment.Source, in room: Room, disk: WorkspaceDisk)
        async throws -> Self
    {
        try Task.checkCancellation()
        let name: String
        let type: String
        let data: Data
        switch source {
        case .document(let id):
            guard let file = room.document(id), (1...MailAttachment.maximum).contains(file.byteCount) else {
                throw MailAttachment.changed
            }
            (name, type) = MailAttachment.details(file)
            let url = disk.url(for: file)
            guard
                let info = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                ]),
                info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == file.byteCount,
                let handle = try? FileHandle(forReadingFrom: url)
            else { throw MailAttachment.changed }
            defer { try? handle.close() }
            guard let content = try? handle.read(upToCount: file.byteCount + 1),
                content.count == file.byteCount
            else { throw MailAttachment.changed }
            data = content
        case .page(let id, let revision):
            guard let page = room.savedPages.first(where: { $0.id == id }), page.current.id == revision else {
                throw MailAttachment.changed
            }
            let markdown = page.current.markdown
            guard markdown.utf8.count <= MailAttachment.maximum else { throw MailAttachment.changed }
            name = MailAttachment.filename(page.current.fileName, ext: "md")
            type = "text/markdown"
            data = Data(markdown.utf8)
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try Task.checkCancellation()
        let reference = MailAttachment(
            source: source, name: name, mediaType: type, size: data.count, digest: digest)
        return MailFile(reference: reference, data: data)
    }
}

extension Workshop {
    func chooseMailFile(_ source: MailAttachment.Source, in id: UUID) async throws -> MailAttachment {
        guard let snapshot = room(id), !snapshot.isGroup else { throw MailAttachment.changed }
        let file = try await MailFile.open(source, in: snapshot, disk: disk).reference
        guard let current = room(id), file.matches(current) else { throw MailAttachment.changed }
        return file
    }

    func prepareMail(_ draft: MailDraft, for post: UUID, in id: UUID) async throws -> [MailFile] {
        let checked = try draft.checked()
        guard checked.handoff == nil, let snapshot = room(id), !snapshot.isGroup,
            let message = snapshot.post(post), message.role == .bot, message.status == .done,
            message.mail == draft
        else { throw BotError("Reopen this draft before using Mail.") }
        var files: [MailFile] = []
        for item in checked.files ?? [] {
            let attachment = try await MailFile.open(item.source, in: snapshot, disk: disk)
            guard attachment.reference == item else { throw MailAttachment.changed }
            files.append(attachment)
        }
        try Task.checkCancellation()
        guard let current = room(id), current.post(post)?.mail == draft,
            files.allSatisfy({ $0.reference.matches(current) })
        else { throw MailAttachment.changed }
        return files
    }
}
