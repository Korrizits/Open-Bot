#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import WebKit

    @MainActor enum WebsiteStoreChecks {
        static func checkResults() async throws {
            let browser = ResearchBrowser()
            browser.page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            let sample = """
                <!doctype html><title>Search</title><main>
                <form method="get" action="/search/">
                  <label>Omit label<input name="q" type="text" value="Omit text"></label>
                  <input type="hidden" value="Omit hidden">
                  <button>Omit button</button>
                  <h2>Results</h2>
                  <article><a href="/first">First paper</a> found a blue shell.</article>
                  <article><a href="/second">Second paper</a> found another shell.
                    <span hidden>Omit invisible</span></article>
                </form>
                <p contenteditable="true">Omit editable</p>
                <form method="get"><input name="q"><h2>Omit editor form</h2>
                  <p contenteditable="true">Omit editor</p></form>
                <form method="post"><article><a href="/post">Omit post</a></article></form>
                <form method="get" action="https://example.net/">
                  <input name="q"><article><a href="/offsite">Omit offsite</a></article>
                </form>
                <form><input name="q"><input type="email"><h2>Omit contact</h2></form></main>
                """
            let page = URL(string: "https://example.org/search/")!
            browser.page.loadHTMLString(sample, baseURL: page)
            try await browser.waitUntilReadable()
            let captured = try await browser.capture(forTask: true)
            guard captured.content.contains("First paper"), captured.content.contains("Second paper"),
                captured.content.contains("another shell"), !captured.content.contains("Omit"),
                captured.links.map(\.url.path) == ["/first", "/second"]
            else { throw BotError("The browser did not separate search results from form controls.") }
        }

        static func seed(_ app: Workshop) async throws {
            guard CommandLine.arguments.contains("--ui-test"), let id = app.state.primaryID,
                app.disk.directory.path.contains("/ui-")
            else { throw BotError("Use a disposable chat.") }
            let store = WKWebsiteDataStore(forIdentifier: id)
            for host in ["example.org", "example.net"] {
                guard
                    let cookie = HTTPCookie(properties: [
                        .domain: host, .path: "/", .name: "openbot-ui-check", .value: "disposable",
                        .secure: "TRUE", .expires: Date().addingTimeInterval(1800),
                    ])
                else { throw BotError("Cannot create an isolated test record.") }
                await store.httpCookieStore.setCookie(cookie)
            }
            let duplicate = WKWebsiteDataStore(forIdentifier: id)
            let saved = await StoredWebsite.list(in: duplicate)
            let secondID = UUID()
            let second = await StoredWebsite.list(in: WKWebsiteDataStore(forIdentifier: secondID))
            let ephemeral = await StoredWebsite.list(in: WKWebsiteDataStore.nonPersistent())
            try? await WKWebsiteDataStore.remove(forIdentifier: secondID)
            guard Set(saved.map(\.id)) == Set(["example.org", "example.net"]), second.isEmpty, ephemeral.isEmpty
            else { throw BotError("The test browser stores did not stay separate.") }
            try app.change { state in
                state.edit(id) {
                    $0.saveWebsiteData = true
                    $0.draft = Draft(text: "/web")
                }
            }
        }
    }
#endif
