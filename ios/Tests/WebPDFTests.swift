import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import OpenBotCore

private func testPDF(_ pages: [String]) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 350, height: 500)
    let destination = try #require(CGDataConsumer(data: data))
    let context = try #require(CGContext(consumer: destination, mediaBox: &box, nil))
    for page in pages {
        context.beginPDFPage(nil)
        if !page.isEmpty {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: page))
            context.textPosition = CGPoint(x: 20, y: 420)
            CTLineDraw(line, context)
        }
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

@Test func browserPDFRequiresTheExpectedTypeSizeAndExactRequestedAddress() throws {
    let page = try #require(URL(string: "https://example.org/article.pdf"))
    func allowed(_ type: String, _ length: Int64?, code: Int = 200, requested: URL? = nil) throws -> Bool {
        var headers = ["Content-Type": type]
        if let length { headers["Content-Length"] = String(length) }
        let response = try #require(
            HTTPURLResponse(url: page, statusCode: code, httpVersion: nil, headerFields: headers))
        return WebPDF.accepts(response, requested: requested ?? page)
    }
    #expect(try allowed("application/pdf", 1234))
    #expect(try !allowed("application/pdf", 0))
    #expect(try !allowed("application/pdf", nil))
    #expect(try !allowed("application/pdf", WebPDF.maximumBytes + 1))
    #expect(try !allowed("application/pdf", 24, code: 401))
    #expect(try !allowed("text/html", 1234))
    #expect(try !allowed("application/pdf", 24, requested: URL(string: "https://example.org/other.pdf")))
    #expect(!PageAnchor.safeLink(page))
    #expect(PageAnchor.safeLink(page, allowPDF: true))
    let logout = try #require(URL(string: "https://example.org/logout/export.pdf"))
    #expect(!PageAnchor.safeLink(logout, allowPDF: true))
}

@Test func browserPDFReadsSelectableTextAndRejectsEmptyOrTruncatedFiles() throws {
    let page = try #require(URL(string: "https://example.org/notes.pdf"))
    let location = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: location) }
    let data = try testPDF(["Field notes", "Walk east"])
    try data.write(to: location)
    let read = try WebPDF(file: location, url: page, expected: Int64(data.count))
    #expect(read.title == "notes.pdf")
    #expect(read.pages.count == 2)
    #expect(read.text.contains("Field notes") && read.text.contains("Walk east"))
    #expect(!read.clipped)
    #expect(throws: BotError.self) { try WebPDF(file: location, url: page, expected: Int64(data.count - 2)) }
    let blank = try testPDF([""])
    try blank.write(to: location)
    #expect(throws: BotError.self) { try WebPDF(file: location, url: page, expected: Int64(blank.count)) }
}
