// Read one user-selected document from stdin. Return only copyable text.
// No files, password prompts, embedded actions or network requests.
import Foundation
import PDFKit

@main
struct PDFText {
    static func emit(_ key: String, _ value: String) -> Never {
        guard let data = try? JSONEncoder().encode([key: value]) else { exit(EXIT_FAILURE) }
        FileHandle.standardOutput.write(data)
        exit(EXIT_SUCCESS)
    }

    static func main() {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard data.count <= 8 * 1024 * 1024, let pdf = PDFDocument(data: data) else {
            emit("problem", "This PDF could not be opened. Try another file.")
        }
        guard !pdf.isLocked, pdf.allowsCopying else {
            emit("problem", "Choose a PDF that permits copying text without a password.")
        }
        guard pdf.pageCount <= 150 else {
            emit("problem", "Choose a PDF with at most 150 pages.")
        }
        var result = ""
        for index in 0..<pdf.pageCount {
            let text = autoreleasepool {
                pdf.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let text, !text.isEmpty else { continue }
            if !result.isEmpty { result += "\n\n" }
            if pdf.pageCount > 1 { result += "[Page \(index + 1)]\n" }
            guard result.utf8.count + text.utf8.count <= 300_000 else {
                emit("problem", "This PDF has more than 300 KB of text. Attach a shorter excerpt.")
            }
            result += text
        }
        guard !result.isEmpty else {
            emit("problem", "This PDF has no selectable text. Use a searchable PDF or attach a page as an image.")
        }
        emit("text", result)
    }
}
