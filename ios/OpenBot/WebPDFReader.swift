import SwiftUI
import WebKit

// One navigation response, one WebKit transfer. Never copy session cookies
// into a second network client, and never trust a filename from the server.
@MainActor final class WebPDFTransfer: NSObject, WKDownloadDelegate {
    private let address: URL
    private let bytes: Int64
    private let file = URL.temporaryDirectory.appending(path: "openbot-" + UUID().uuidString + ".pdf")
    private var transfer: WKDownload?
    private var parsing: Task<WebPDF, Error>?
    private var complete: ((Result<WebPDF, Error>) -> Void)?

    init(url: URL, bytes: Int64, complete: @escaping (Result<WebPDF, Error>) -> Void) {
        self.address = url
        self.bytes = bytes
        self.complete = complete
    }

    func receive(_ download: WKDownload) {
        transfer = download
        download.delegate = self
    }

    func cancel() {
        complete = nil
        parsing?.cancel()
        parsing = nil
        let destination = file
        if let transfer {
            transfer.cancel { _ in try? FileManager.default.removeItem(at: destination) }
        } else {
            try? FileManager.default.removeItem(at: destination)
        }
        transfer = nil
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        guard download === transfer, WebPDF.accepts(response, requested: address),
            response.expectedContentLength == bytes
        else {
            finish(.failure(BotError("The site changed the PDF. Open it again to continue.")))
            return nil
        }
        return file
    }

    func download(
        _ download: WKDownload, decidedPolicyForHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> WKDownload.RedirectPolicy {
        .cancel
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard transfer === download, complete != nil else { return }
        transfer = nil
        let job = Task.detached(priority: .userInitiated) { [file, address, bytes] in
            defer { try? FileManager.default.removeItem(at: file) }
            return try WebPDF(file: file, url: address, expected: bytes)
        }
        parsing = job
        Task { [weak self] in
            let answer = await job.result
            self?.finish(answer)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard download === transfer else { return }
        finish(.failure(BotError("Couldn’t fetch this PDF. Check the website and try again.")))
    }

    private func finish(_ result: Result<WebPDF, Error>) {
        let callback = complete
        complete = nil
        parsing = nil
        transfer = nil
        try? FileManager.default.removeItem(at: file)
        callback?(result)
    }
}

struct WebPDFReader: View {
    let document: WebPDF

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Label(document.title, systemImage: "doc.text").font(.headline)
                    .lineLimit(2).accessibilityIdentifier("web.pdf.title")
                if document.clipped {
                    Text("Showing the first 120,000 characters.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(document.pages.indices, id: \.self) { index in
                    HStack(spacing: 9) {
                        Text("Page \(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Rectangle().fill(.quaternary).frame(height: 1)
                    }
                    Text(
                        verbatim: document.pages[index].isEmpty
                            ? "No readable text on this page." : document.pages[index]
                    )
                    .font(.body).textSelection(.enabled).lineSpacing(3)
                    .accessibilityIdentifier("web.pdf.\(index)")
                }
            }.padding()
        }
    }
}
