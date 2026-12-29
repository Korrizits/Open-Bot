import ImageIO
import PDFKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct LocalFile: Sendable {
    let document: Document
    let bytes: Data
    static let limit = 12 * 1024 * 1024
    static let textLimit = 4_000
    static let types: [UTType] = [.plainText, .pdf, .image, .json, .commaSeparatedText, .sourceCode]

    @concurrent static func read(_ url: URL, handoff: Bool = false) async throws -> LocalFile {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if handoff && !access {
            // A provider must give us scoped access. iOS can alternatively
            // deliver a local copy in Documents/Inbox, which has no scope.
            let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
            guard
                url.resolvingSymlinksInPath().deletingLastPathComponent().path
                    == inbox.resolvingSymlinksInPath().path
            else { throw BotError("File access expired. Use the + button in a chat to choose it again.") }
        }
        let values = try url.resourceValues(forKeys: [
            .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey,
        ])
        guard values.isSymbolicLink != true else { throw BotError("Choose the original file.") }
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= limit else {
            throw BotError("Choose a file up to 12 MB.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: limit + 1), !bytes.isEmpty, bytes.count <= limit else {
            throw BotError("Choose a nonempty file up to 12 MB.")
        }
        let name = String(url.lastPathComponent.prefix(180))
        if values.contentType?.conforms(to: .image) == true {
            return try await photo(bytes, named: name)
        }
        return try decode(bytes, named: name, pdf: values.contentType?.conforms(to: .pdf) == true)
    }

    @concurrent static func read(_ share: SharePackage) async throws -> LocalFile {
        let item = try share.checked()
        var result: LocalFile
        switch item.kind {
        case .link:
            throw BotError("Open this website in a chat.")
        case .image:
            result = try await photo(item.bytes, named: item.name)
        case .pdf, .text, .file:
            result = try decode(item.bytes, named: item.name, pdf: item.kind == .pdf)
        }
        var document = result.document
        document.shareID = item.id
        return LocalFile(document: document, bytes: result.bytes)
    }

    private static func decode(_ bytes: Data, named name: String, pdf: Bool) throws -> LocalFile {
        if pdf {
            guard let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.pageCount > 0 else {
                throw BotError("Choose a readable PDF without a password.")
            }
            var text = ""
            for index in 0..<min(pdf.pageCount, 60) where text.count < textLimit {
                try Task.checkCancellation()
                if let value = pdf.page(at: index)?.string?.trimmed, !value.isEmpty {
                    text += value.prefix(textLimit) + "\n"
                }
            }
            let file = Document(
                name: name, kind: .pdf, byteCount: bytes.count, text: String(text.prefix(textLimit)).trimmed)
            return LocalFile(document: file, bytes: bytes)
        }
        guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0") else {
            throw BotError("Choose a UTF-8 text file, photo, or PDF.")
        }
        let file = Document(
            name: name, kind: .text, byteCount: bytes.count, text: String(text.prefix(textLimit)))
        return LocalFile(document: file, bytes: bytes)
    }

    @concurrent static func photo(_ bytes: Data, named name: String = "Photo.jpg") async throws -> LocalFile {
        guard bytes.count <= limit,
            let source = CGImageSourceCreateWithData(bytes as CFData, nil)
        else {
            throw BotError("Choose a readable photo up to 12 MB.")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw BotError("Can’t open this photo. Try a different image.")
        }
        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            throw BotError("Couldn’t prepare this photo.")
        }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw BotError("Couldn’t prepare this photo.") }
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.automaticallyDetectsLanguage = true
        let classify = VNClassifyImageRequest()
        try Task.checkCancellation()
        // Recognition stays local. A connected model can receive a smaller
        // JPEG only when the user separately chooses it for one message.
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([textRequest, classify])
        var text = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
            separator: "\n")
        let tags = (classify.results ?? []).filter { $0.confidence > 0.45 }.prefix(6).map(\.identifier)
        if !tags.isEmpty { text = "Possible image labels: " + tags.joined(separator: ", ") + "\n" + text }
        let file = Document(
            name: name, kind: .image, byteCount: output.length, text: String(text.prefix(textLimit)).trimmed)
        return LocalFile(document: file, bytes: output as Data)
    }
}

struct AttachmentChip: View {
    let file: Document
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: file.kind == .image ? "photo" : "doc.text")
                .font(.title3)
                .frame(width: 35, height: 35).background(.secondary.opacity(0.12), in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }
}

struct FileList: View {
    let id: UUID
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @State private var selected: Document?
    @State private var deleting: Document?
    @State private var problem: String?
    var body: some View {
        List {
            ForEach(app.room(id)?.documents.reversed() ?? []) { file in
                Button {
                    selected = file
                } label: {
                    AttachmentChip(file: file)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", role: .destructive) { deleting = file }
                }
            }
        }
        .overlay {
            if app.room(id)?.documents.isEmpty == true {
                ContentUnavailableView(
                    "No files yet", systemImage: "folder",
                    description: Text("Use + in chat to add a file or photo."))
            }
        }
        .navigationTitle("Files")
        .sheet(item: $selected) { file in FilePreview(room: id, file: file, thread: thread) }
        .confirmationDialog(
            "Remove \(deleting?.name ?? "file") from this chat?", isPresented: .hasValue($deleting),
            titleVisibility: .visible, presenting: deleting
        ) { file in
            Button("Delete file", role: .destructive) {
                do { try app.delete(file, in: id) } catch { problem = error.localizedDescription }
            }
        } message: { _ in
            Text(
                "This removes the local copy and stops a reply in progress. Existing messages may still mention the file."
            )
        }
        .problem($problem)
    }
}

struct FilePreview: View {
    let room: UUID
    let file: Document
    var thread: UUID?
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        url = app.disk.url(for: file)
                    } label: {
                        HStack {
                            AttachmentChip(file: file)
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    Text(
                        file.text.isEmpty
                            ? "No readable text. Describe this attachment in your message." : file.text
                    )
                    .textSelection(.enabled)
                } header: {
                    Text("Included in the prompt")
                } footer: {
                    Text(
                        file.kind == .image
                            ? "Recognition runs on this iPhone and may be inaccurate. Connected models receive text unless you choose to include a resized photo when sending."
                            : "Only this excerpt of up to 4,000 characters is shared with the model."
                    )
                }
            }
            .navigationTitle("Attachment").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } }
                if app.conversation(room, at: thread)?.draft.attachments.contains(file.id) == false {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Attach") {
                            guard (app.conversation(room, at: thread)?.draft.attachments.count ?? 0) < 4 else {
                                problem = "Choose up to four files per message."
                                return
                            }
                            app.editDraft(room, thread: thread) { $0.attachments.append(file.id) }
                            dismiss()
                        }
                    }
                }
            }
            .quickLookPreview($url)
            .problem($problem)
        }
    }
}

struct Camera: UIViewControllerRepresentable {
    let completed: (Data?) -> Void
    func makeCoordinator() -> Delegate { Delegate(completed) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Delegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completed: (Data?) -> Void
        init(_ completed: @escaping (Data?) -> Void) { self.completed = completed }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completed(nil) }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            completed((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.85))
        }
    }
}
