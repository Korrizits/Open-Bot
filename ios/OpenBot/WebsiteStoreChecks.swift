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
                <form><input name="q"><input type="email"><h2>Omit contact</h2></form>
                <p>Before table</p>
                <table>
                  <caption>Trip times</caption>
                  <thead>
                    <tr><th rowspan="2">City</th><th colspan="2">Time</th></tr>
                    <tr><th>Start</th><th>End</th></tr>
                  </thead>
                  <tbody>
                    <tr><td rowspan="2">Paris</td><td>2<span hidden>Omit old</span> pm</td>
                    <td>4 pm<input value="Omit account"></td></tr>
                    <tr><td><span aria-hidden="true">Omit price</span>5 pm</td>
                    <td>7 pm<span style="opacity:0">Omit private</span></td></tr>
                    <tr hidden><td>Omit city</td><td>Omit time</td><td>Omit address</td></tr>
                    <tr><td>Osaka</td><td contenteditable>Omit note</td><td>9 pm</td></tr>
                  </tbody>
                </table>
                <p>After table</p>
                <form method="post"><table><tr><th>Omit</th><th>Omit</th></tr>
                  <tr><td>Omit</td><td>Omit</td></tr></table></form>
                <div inert>Omit stale state</div></main>
                """
            let page = URL(string: "https://example.org/search/")!
            browser.page.loadHTMLString(sample, baseURL: page)
            try await browser.waitUntilReadable()
            let captured = try await browser.capture(forTask: true)
            guard captured.content.contains("First paper"), captured.content.contains("Second paper"),
                captured.content.contains("another shell"), !captured.content.contains("Omit"),
                captured.links.map(\.url.path) == ["/first", "/second"]
            else { throw BotError("The browser did not separate search results from form controls.") }
            guard captured.tables.count == 1, let table = captured.tables.first,
                table.title == "Trip times", table.columns == ["City", "Time / Start", "Time / End"],
                table.rows == [["Paris", "2 pm", "4 pm"], ["Paris", "5 pm", "7 pm"], ["Osaka", "", "9 pm"]],
                captured.content.contains("Before table\nTrip times\nCity = Paris · Time / Start = 2 pm"),
                captured.content.contains("City = Osaka · Time / End = 9 pm\nAfter table")
            else { throw BotError("Visible data did not stay with its table headings.") }
            _ = try await browser.page.callAsyncJavaScript(
                "const r = document.createRange(); r.selectNodeContents(document.querySelector('main')); const s = window.getSelection(); s.removeAllRanges(); s.addRange(r); return true;",
                arguments: [:], in: nil, contentWorld: .defaultClient)
            let selected = try await browser.capture()
            guard selected.tables.isEmpty, selected.content.contains("After table"),
                !selected.content.contains("Omit")
            else { throw BotError("Selected text must exclude hidden and editable content.") }
        }

        static func seedShared(_ app: Workshop) async throws {
            guard CommandLine.arguments.contains("--ui-test"), let id = app.state.primaryID,
                app.disk.directory.path.contains("/ui-")
            else { throw BotError("Use a disposable chat.") }
            let reader = Room(name: "Robin")
            try app.change { state in
                state.rooms.append(reader)
                try state.setSharedBrowserAccess(true, for: id)
                try state.setSharedBrowserAccess(true, for: reader.id)
                state.edit(id) { $0.saveWebsiteData = true }
            }
            guard let profile = app.state.sharedWebsiteProfile(for: id, researcher: reader.id),
                let other = app.state.sharedWebsiteProfile(for: reader.id, researcher: nil),
                profile == other
            else { throw BotError("The two test bots didn’t get the same browser.") }
            // Keep the website stores alive across the asynchronous cookie
            // writes. Retaining only the cookie store loses both fixtures.
            let personalStore = WKWebsiteDataStore(forIdentifier: id)
            let sharedStore = WKWebsiteDataStore(forIdentifier: profile)
            for (store, host) in [(personalStore, "example.net"), (sharedStore, "example.org")] {
                guard
                    let cookie = HTTPCookie(properties: [
                        .domain: host, .path: "/", .name: "openbot-ui-check", .value: "disposable",
                        .secure: "TRUE", .expires: Date().addingTimeInterval(1800),
                    ])
                else { throw BotError("Missing test cookie.") }
                await store.httpCookieStore.setCookie(cookie)
            }
            let shared = await StoredWebsite.list(in: WKWebsiteDataStore(forIdentifier: other))
            let separate = await StoredWebsite.list(in: WKWebsiteDataStore(forIdentifier: reader.id))
            let personal = await StoredWebsite.list(in: WKWebsiteDataStore(forIdentifier: id))
            withExtendedLifetime((personalStore, sharedStore)) {}
            guard !shared.isEmpty && !personal.isEmpty else { throw BotError("A test cookie was missing.") }
            guard shared.map(\.id) == ["example.org"], separate.isEmpty, personal.map(\.id) == ["example.net"]
            else { throw BotError("A website appeared in the wrong browser profile.") }
            app.editDraft(id) { $0.text = "/web" }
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
