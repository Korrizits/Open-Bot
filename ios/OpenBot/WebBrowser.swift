import SwiftUI
import WebKit

struct CapturedPage: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let content: String
    var date = Date()
    var links: [PageAnchor] = []
}

// Private by default. If the owner opts in, WebKit keeps website data in a
// store dedicated to this bot, separate from Safari and all provider sessions.
@MainActor @Observable final class ResearchBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    let tabID = UUID()
    @ObservationIgnored let page: WKWebView
    let profile: UUID?
    private(set) var controlled = false
    var manualInteraction = false
    private(set) var address: URL?
    private(set) var loading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var readable = false
    private(set) var pdf: WebPDF?
    var currentURL: URL? { pdf?.url ?? page.url }
    @ObservationIgnored private var requestedDocument: URL?
    @ObservationIgnored private var pdfTransfer: WebPDFTransfer?
    var failure: String?
    @ObservationIgnored private var epoch = 0

    init(profile: UUID? = nil, sharingSessionWith tab: ResearchBrowser? = nil) {
        self.profile = profile
        let configuration = WKWebViewConfiguration()
        if let tab, tab.profile == profile {
            configuration.websiteDataStore = tab.page.configuration.websiteDataStore
        } else if let profile {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: profile)
        } else {
            configuration.websiteDataStore = .nonPersistent()
        }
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
        page.isFindInteractionEnabled = true
        page.accessibilityIdentifier = "web.browser"
    }

    func setControl(_ active: Bool) {
        controlled = active
        if active { manualInteraction = false }
        page.isUserInteractionEnabled = !active
        page.allowsBackForwardNavigationGestures = !active
    }

    func waitUntilReadable() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(35))
        while loading || !readable {
            try Task.checkCancellation()
            if let failure { throw BotError(failure) }
            guard ContinuousClock.now < deadline else {
                throw BotError("The page is taking too long. Try reloading.")
            }
            try await Task.sleep(for: .milliseconds(130))
        }
        try await Task.sleep(for: .milliseconds(440))
        try Task.checkCancellation()
    }

    func visit(_ url: URL, userDestination: Bool = true) {
        guard WebDestination.allows(url) else {
            failure = WebDestination.invalid.message
            return
        }
        pdfTransfer?.cancel()
        pdfTransfer = nil
        pdf = nil
        requestedDocument = userDestination ? url : nil
        failure = nil
        address = url
        readable = false
        loading = true
        epoch += 1
        page.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func stop() {
        pdfTransfer?.cancel()
        pdfTransfer = nil
        requestedDocument = nil
        epoch += 1
        page.stopLoading()
        loading = false
        canGoBack = page.canGoBack
        canGoForward = page.canGoForward
    }

    func goBack() {
        if pdf != nil, let previous = page.url {
            pdf = nil
            address = previous
            canGoBack = page.canGoBack
            canGoForward = page.canGoForward
            readable = true
        } else {
            page.goBack()
        }
    }

    // Read structure only from an isolated content world. Neither hidden
    // fields nor existing form values enter the search or the bot's prompt.
    func findSearch(_ search: WebsiteSearch) async throws -> URL {
        let stamp = epoch
        guard controlled, readable, !loading, let url = page.url, WebDestination.allows(url) else {
            throw BotError("Wait for the website to finish loading.")
        }
        let script = #"""
            const visible = element => {
                const rect = element.getBoundingClientRect();
                return rect.width > 0 && rect.height > 0 && getComputedStyle(element).visibility === "visible";
            };
            const protectedFields = 'input[type=password],input[autocomplete=one-time-code],input[autocomplete=cc-number],iframe[src*="captcha"]';
            if (Array.from(document.querySelectorAll(protectedFields)).some(visible)) return [];
            const candidates = [];
            for (const field of document.querySelectorAll('input[type=search],form[role=search] input[type=text],form.search input[name=q]')) {
                const form = field.form;
                if (!form || !visible(field) || field.disabled || field.readOnly) continue;
                if (form.querySelector('textarea, input[type=password], input[type=file], input[type=email], input[type=submit][formaction]')) continue;
                if (form.action.length > 2048 || field.name.length > 32) continue;
                candidates.push({action: form.action, method: form.method, field: field.name});
                if (candidates.length >= 8) break;
            }
            return candidates;
            """#
        let output = try await page.callAsyncJavaScript(
            script, arguments: [:], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard controlled, stamp == epoch, page.url == url, readable, !loading else {
            throw BotError("The page changed. Check the website before searching.")
        }
        for row in output as? [[String: String]] ?? [] {
            guard let target = row["action"], let action = URL(string: target),
                let field = row["field"], let method = row["method"]
            else { continue }
            let form = SearchForm(action: action, method: method, field: field)
            if let result = try? search.resultURL(page: url, form: form) { return result }
        }
        throw BotError("No supported search box here. Take over to search this site, then tap Resume.")
    }

    func capture(forTask: Bool = false) async throws -> CapturedPage {
        if let pdf, !loading, readable {
            return CapturedPage(url: pdf.url, title: pdf.title, content: pdf.text)
        }
        let stamp = epoch
        guard readable, !loading, let url = page.url, WebDestination.allows(url) else {
            throw BotError("Finish loading a web page before capturing it.")
        }
        // Text only, in WebKit's isolated world. Never interpolate input,
        // credentials, a user's question or another page's contents here.
        let script = #"""
            const articles = document.querySelectorAll("article");
            const container = document.querySelector('main, [role="main"]')
                || (articles.length === 1 ? articles[0] : document.body);
            if (!container) return null;
            const shown = el => {
                const rect = el.getBoundingClientRect();
                return rect.width > 0 && rect.height > 0 && getComputedStyle(el).visibility === "visible";
            };
            const protectedPage = Array.from(document.querySelectorAll(
                'input[type=password],input[autocomplete=one-time-code],input[autocomplete=cc-number],iframe[src*="captcha"]'
            )).some(shown);
            if (protectedPage) return { protected: true, url: document.location.href };
            // A search results list can be nested inside the GET form
            // that contains its query. Read published result rows only.
            // Never copy values, labels, editable text or arbitrary forms.
            const omitted = 'noscript,script,style,template,input,label,button,select,textarea,output,legend,' +
                '[contenteditable],[role=textbox],[role=combobox],[aria-hidden=true],[hidden]';
            const searchForms = new Set();
            for (const form of document.forms) {
                if (form.method !== "get" || form.querySelector('textarea,select,[contenteditable]')) continue;
                let destination;
                try { destination = new URL(form.action); } catch { continue; }
                if (destination.origin !== location.origin) continue;
                const controls = Array.from(form.querySelectorAll('input'));
                const fields = controls.filter(field => !['submit','hidden','button','reset','image'].includes(field.type));
                if (fields.length === 1 && ['text','search'].includes(fields[0].type) && shown(fields[0]) &&
                    /^(q|query|s|search|search_query|term|keyword|keywords)$/.test(fields[0].name)) {
                    searchForms.add(form);
                }
            }
            const readable = el => {
                if (!el || el.closest(omitted) || !shown(el)) return false;
                const form = el.closest('form');
                if (!form) return true;
                if (!searchForms.has(form)) return false;
                const item = el.closest('li,article,dt,dd,h1,h2,h3,[role=listitem],.result,.search-result');
                return !!item && form.contains(item);
            };
            const links = [];
            if (collectLinks) {
                for (const anchor of container.querySelectorAll('a[href]')) {
                    if (links.length >= 100) break;
                    if (anchor.hasAttribute('download') || !readable(anchor) || anchor.querySelector(omitted)) continue;
                    const name = (anchor.innerText || anchor.getAttribute('aria-label') || "").trim();
                    if (name && anchor.href.length <= 2048) links.push({title: name.slice(0,130), href: anchor.href});
                }
            }
            const selected = collectLinks ? "" : String(window.getSelection() || "").trim();
            // Avoid labels, placeholders and entered form data in the model's document.
            const segments = [];
            if (!selected) {
                let chars = 0;
                const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT);
                while (walker.nextNode() && chars < 120000) {
                    const node = walker.currentNode, parent = node.parentElement;
                    const text = node.nodeValue.trim();
                    if (text && readable(parent)) { segments.push(text); chars += text.length; }
                }
            }
            const visible = selected || segments.join("\n");
            return { text: visible.substring(0, 120000), title: document.title.substring(0, 500),
                     links, url: document.location.href };
            """#
        let output = try await page.callAsyncJavaScript(
            script, arguments: ["collectLinks": forTask], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard epoch == stamp, !loading, url == page.url, let contents = output as? [String: Any],
            (contents["url"] as? String).flatMap(URL.init(string:)) == url
        else { throw BotError("The page changed. Review it again before capturing.") }
        guard contents["protected"] as? Bool != true else {
            throw BotError(
                "This page needs your attention. Take over, then open the content you want the bot to read.")
        }
        guard let body = (contents["text"] as? String)?.trimmed, !body.isEmpty else {
            throw BotError("No readable text was found. Select some page text or try a different source.")
        }
        let links = (contents["links"] as? [[String: String]] ?? []).compactMap { item -> PageAnchor? in
            guard let href = item["href"], let url = URL(string: href), let name = item["title"] else {
                return nil
            }
            return PageAnchor(url: url, name: name)
        }
        return CapturedPage(url: url, title: contents["title"] as? String ?? "", content: body, links: links)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        let human = !controlled && manualInteraction
        guard let url = action.request.url, WebDestination.allows(url),
            action.request.httpMethod == "GET" || (human && action.request.httpMethod == "POST"),
            !action.shouldPerformDownload,
            !controlled || action.targetFrame?.isMainFrame != true
                || PageAnchor.safeLink(url, allowPDF: url == requestedDocument)
        else {
            if action.targetFrame?.isMainFrame == true {
                failure =
                    "The browser stopped at a restricted page. Take over to continue on a public HTTPS site."
                loading = false
            }
            return .cancel
        }
        if action.targetFrame == nil {
            if !controlled, action.navigationType == .linkActivated { visit(url) }
            return .cancel
        }
        if !controlled, action.targetFrame?.isMainFrame == true,
            action.navigationType == .linkActivated, action.request.httpMethod == "GET"
        {
            requestedDocument = url
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        if response.isForMainFrame, response.response.mimeType == "application/pdf" {
            guard let url = response.response.url,
                WebPDF.accepts(response.response, requested: requestedDocument)
            else {
                failure = "Open a direct PDF link with a known size of up to 12 MB."
                loading = false
                readable = false
                return .cancel
            }
            let stamp = epoch
            pdfTransfer?.cancel()
            pdfTransfer = WebPDFTransfer(url: url, bytes: response.response.expectedContentLength) {
                [weak self] result in
                guard let self, self.epoch == stamp else { return }
                self.pdfTransfer = nil
                self.requestedDocument = nil
                self.loading = false
                switch result {
                case .success(let document):
                    self.pdf = document
                    self.address = document.url
                    self.readable = true
                    self.failure = nil
                    self.canGoBack = self.page.url != nil && self.page.url != document.url
                    self.canGoForward = false
                case .failure(let error):
                    self.failure = (error as? BotError)?.message ?? "Couldn’t display the document."
                    self.readable = false
                }
            }
            return .download
        }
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

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload)
    {
        guard let pdfTransfer, WebPDF.accepts(navigationResponse.response, requested: requestedDocument) else {
            download.cancel(nil)
            return
        }
        pdfTransfer.receive(download)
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
        func webView(
            _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
            initiatedBy frame: WKFrameInfo
        ) async -> WKPermissionDecision {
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
        guard pdfTransfer == nil, pdf == nil else { return }
        requestedDocument = nil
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
        if pdfTransfer != nil || pdf != nil { return }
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
