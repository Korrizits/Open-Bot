import Foundation
import PDFKit

/// WebKit may hand off only a bounded PDF that was explicitly chosen.
/// Ignore server-supplied filenames, links, scripts and embedded files.
struct WebPDF: Equatable, Sendable {
    static let maximumBytes: Int64 = 12 * 1024 * 1024
    static let maximumPages = 200
    let url: URL
    let pages: [String]
    let title: String
    let clipped: Bool
    var text: String { pages.joined(separator: "\n\n") }

    static func accepts(_ response: URLResponse, requested: URL?) -> Bool {
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
            let address = response.url, requested == address,
            PageAnchor.safeLink(address, allowPDF: true),
            response.mimeType?.lowercased() == "application/pdf",
            (1...maximumBytes).contains(response.expectedContentLength)
        else { return false }
        return true
    }

    init(file: URL, url: URL, expected: Int64) throws {
        guard file.isFileURL, PageAnchor.safeLink(url, allowPDF: true),
            (1...Self.maximumBytes).contains(expected),
            let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            info.isRegularFile == true, info.isSymbolicLink == false,
            let size = info.fileSize, size == expected,
            let pdf = PDFDocument(url: file), !pdf.isEncrypted, !pdf.isLocked,
            (1...Self.maximumPages).contains(pdf.pageCount)
        else {
            throw BotError("Choose a readable PDF of up to 12 MB and 200 pages without a password.")
        }
        var extracted: [String] = []
        var remaining = ReadingCopy.limit
        var truncated = false
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            if !extracted.isEmpty { remaining -= 2 }
            guard remaining > 0 else {
                truncated = true
                break
            }
            let text = autoreleasepool { pdf.page(at: index)?.string?.trimmed ?? "" }
            if text.count > remaining { truncated = true }
            let page = String(text.prefix(remaining))
            extracted.append(page)
            remaining -= page.count
        }
        guard extracted.contains(where: { !$0.isEmpty }) else {
            throw BotError("This PDF has no selectable text. Try importing an image of the page.")
        }
        self.url = url
        self.pages = extracted
        self.clipped = truncated
        title = url.lastPathComponent.isEmpty ? "PDF" : String(url.lastPathComponent.prefix(160))
    }
}
