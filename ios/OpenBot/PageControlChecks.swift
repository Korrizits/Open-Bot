#if DEBUG && targetEnvironment(simulator)
    import WebKit

    @MainActor enum PageControlChecks {
        static let address = "https://example.org/cedar-trail"
        static let second = "https://example.net/birch-hill"
        static let otherHTML = """
            <!DOCTYPE html>
            <html><head><title>Birch Hill nature walk</title></head>
            <body><main><h1>Birch Hill</h1><p>This easy loop takes one hour.</p>
            <form><input value="exclude private input"></form>
            <p>The old gate closes at sunset. Dogs are allowed on a leash.</p></main></body></html>
            """
        static let html = """
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <title>Cedar trail guide</title>
            <style>
              body{font:17px/1.45 -apple-system;margin:0 auto;max-width:520px;color:#193831}
              main{padding:22px}h1{font:32px Georgia}h2{font:26px Georgia}
              header{padding:14px 22px;background:#1d514b;color:white;font-weight:600}
              summary{font-weight:600}details{padding:14px 15px;background:#e5f1ec;border-radius:12px}
              th,td{padding:5px 12px;text-align:left;border-bottom:1px solid #d5e2de}
              small{color:#417a6a}aside{height:730px}
            </style>
            <header>Park guide</header><main><small>WALKING ROUTES</small><h1>Cedar trail</h1>
            <p>The meadow loop winds through a shaded grove beside the lake.</p>
            <h2>Distances</h2>
            <table><caption>Lake routes</caption><tr><th>Route</th><th>Length</th><th>Fee</th></tr>
            <tr><td>Meadow</td><td>2.4 mi</td><td>$1.50</td></tr>
            <tr><td>Ridge</td><td>5.2 mi</td><td>$2.30</td></tr>
            <tr><td>Creek</td><td>3.8 mi</td><td>$2.20</td></tr>
            <tr><td>Lookout</td><td>4.2 mi</td><td>$4.00</td></tr></table>
            <h2 hidden>Private trail</h2><form><h2>Account code</h2><input value="Private form field"></form>
            <aside></aside>
            <h2>Plan your visit</h2>
            <details><summary>Visitor hours</summary><p>The visitor center opens at 7:30 am on Saturdays.</p></details>
            <details><summary>Trail closures</summary><p>Only the southern steps are closed.</p></details>
            <p>Water is available at the east gate.</p>
            <details hidden><summary>Private area</summary>Omit</details>
            <h3>Notes</h3><h3>Notes</h3>
            </main>
            """

        static func verify() async throws {
            guard let url = URL(string: address) else { throw BotError("Missing sample URL.") }
            let browser = ResearchBrowser()
            browser.page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            browser.page.loadHTMLString(html, baseURL: url)
            try await browser.waitUntilReadable()
            guard let document = browser.currentDocument else { throw BotError("No test page.") }
            let list = try await browser.outline(for: document)
            guard list.sections == ["Visitor hours", "Trail closures"],
                list.headings == ["Cedar trail", "Distances", "Plan your visit"]
            else { throw BotError("Unexpected controls in the outline.") }
            let before = try await browser.capture()
            guard !before.content.contains("7:30 am"), !before.content.contains("Account code") else {
                throw BotError("Unopened text or form input escaped the page.")
            }
            browser.setControl(true)
            for step in [
                PageInstruction.top, .section("Plan your visit"), .expand("Visitor hours"),
                .expand("Visitor hours"), .find("7:30 am"), .bottom, .up, .down,
            ] {
                _ = try await browser.perform(step, in: document)
            }
            let after = try await browser.capture(forTask: true)
            guard after.content.contains("7:30 am"), !after.content.contains("southern steps") else {
                throw BotError("Expanded the wrong group of details.")
            }
            for forbidden in [PageInstruction.section("Notes"), .find("Account code"), .expand("Private area")]
            {
                do { _ = try await browser.perform(forbidden, in: document) } catch is BotError { continue }
                throw BotError("Unexpected action in a restricted area.")
            }
            browser.setControl(false)
            do {
                _ = try await browser.perform(.bottom, in: document)
                throw CancellationError()
            } catch is BotError {}
            browser.setControl(true)
            _ = try await browser.page.evaluateJavaScript("document.querySelector('input').type='password';")
            do {
                _ = try await browser.perform(.top, in: document)
                throw CancellationError()
            } catch is BotError {}
            browser.page.loadHTMLString(html, baseURL: url)
            for _ in 0..<100 {
                if browser.epoch != document.revision { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try await browser.waitUntilReadable()
            guard browser.currentDocument != nil, browser.currentDocument != document else {
                throw BotError("The browser did not identify a same-address reload.")
            }
            do {
                _ = try await browser.perform(.expand("Visitor hours"), in: document)
                throw CancellationError()
            } catch is BotError {}
        }
    }
#endif
