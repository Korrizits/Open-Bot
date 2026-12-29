import SwiftUI
import WebKit

struct CapturedPage: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let content: String
    let date = Date()
}

// Every research sheet owns one short-lived browsing context. There is no
// JavaScript message handler, custom URL scheme, account cookie or file access.
@MainActor @Observable final class ResearchBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    @ObservationIgnored let page: WKWebView
    private(set) var address: URL?
    private(set) var loading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var readable = false
    var failure: String?
    @ObservationIgnored private var epoch = 0

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.suppressesIncrementalRendering = false
        page = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        page.navigationDelegate = self
        page.uiDelegate = self
        page.allowsBackForwardNavigationGestures = true
        page.allowsLinkPreview = false
        page.accessibilityIdentifier = "web.browser"
    }

    func visit(_ url: URL) {
        guard WebDestination.allows(url) else {
            failure = WebDestination.invalid.message
            return
        }
        failure = nil
        address = url
        readable = false
        loading = true
        epoch += 1
        page.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func stop() {
        epoch += 1
        page.stopLoading()
        loading = false
        canGoBack = page.canGoBack
        canGoForward = page.canGoForward
    }

    func capture() async throws -> CapturedPage {
        let stamp = epoch
        guard readable, !loading, let url = page.url, WebDestination.allows(url) else {
            throw BotError("Finish loading a web page before capturing it.")
        }
        // Text only, in WebKit's isolated world. Never interpolate input,
        // credentials, a user's question or another page's contents here.
        let script = """
            const container = document.querySelector("article") || document.querySelector("main")
                || document.querySelector('[role="main"]') || document.body;
            if (!container) return null;
            const selected = String(window.getSelection() || "").trim();
            const visible = selected || container.innerText || "";
            return { text: visible.substring(0, 120000), title: document.title.substring(0, 500),
                     url: document.location.href };
            """
        let output = try await page.callAsyncJavaScript(
            script, arguments: [:], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard epoch == stamp, !loading, url == page.url, let contents = output as? [String: String],
            contents["url"].flatMap(URL.init(string:)) == url
        else { throw BotError("The page changed. Review it again before capturing.") }
        guard let body = contents["text"]?.trimmed, !body.isEmpty else {
            throw BotError("No readable text was found. Select some page text or try a different source.")
        }
        return CapturedPage(url: url, title: contents["title"] ?? "", content: body)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        guard let url = action.request.url, WebDestination.allows(url),
            action.request.httpMethod == "GET", !action.shouldPerformDownload
        else {
            if action.targetFrame?.isMainFrame == true {
                failure = "This viewer opens public HTTPS pages. Forms, app links and downloads are blocked."
                loading = false
            }
            return .cancel
        }
        if action.targetFrame == nil {
            if action.navigationType == .linkActivated { visit(url) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        guard let url = response.response.url, WebDestination.allows(url), response.canShowMIMEType,
            ["text/html", "text/plain", "application/xhtml+xml"].contains(response.response.mimeType ?? "")
        else {
            if response.isForMainFrame {
                loading = false
                failure = "Choose a text or HTML page. You can import saved files through the attachment menu."
            }
            return .cancel
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    func webView(
        _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo
    ) async -> WKPermissionDecision {
        .deny
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? { nil }

    #if compiler(>=6.4)
        @available(iOS 27, *)
        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                     initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
            .deny
        }
    #endif

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        epoch += 1
        loading = true
        readable = false
        failure = nil
        if let url = webView.url, WebDestination.allows(url) { address = url }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url, WebDestination.allows(url) {
            address = url
            readable = true
        }
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    private func failed(_ error: Error) {
        let issue = error as NSError
        if issue.domain == NSURLErrorDomain && issue.code == NSURLErrorCancelled { return }
        loading = false
        readable = false
        if failure == nil { failure = "Couldn’t load this page. Check your connection or try another source." }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        stop()
        readable = false
        failure = "The page closed. Reload it to continue."
    }
}

struct ResearchPage: UIViewRepresentable {
    let browser: ResearchBrowser
    func makeUIView(context: Context) -> WKWebView { browser.page }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: ()) { view.stopLoading() }
}
