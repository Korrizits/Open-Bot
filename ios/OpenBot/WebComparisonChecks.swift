#if DEBUG && targetEnvironment(simulator)
    import UIKit
    import WebKit

    @MainActor enum WebComparisonChecks {
        private static func chart(_ first: Bool) -> String {
            // A deterministic synthetic elevation chart rendered by the
            // fixture page. The test doesn't fetch any external images.
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 270), format: format)
            let image = renderer.image { draw in
                let color = first ? UIColor.systemTeal : UIColor.systemOrange
                UIColor.white.setFill()
                draw.fill(CGRect(x: 0, y: 0, width: 480, height: 270))
                color.withAlphaComponent(0.1).setFill()
                draw.fill(CGRect(x: 0, y: 0, width: 480, height: 270))
                let points =
                    first
                    ? [222, 202, 135, 100, 112, 80, 110, 184, 218] : [221, 192, 107, 120, 48, 85, 32, 70, 103]
                let shape = UIBezierPath()
                shape.move(to: .init(x: 0, y: 270))
                for (i, height) in points.enumerated() {
                    shape.addLine(to: CGPoint(x: i * 60, y: height))
                }
                shape.addLine(to: .init(x: 480, y: 270))
                shape.close()
                color.withAlphaComponent(0.45).setFill()
                shape.fill()
                color.setStroke()
                shape.lineWidth = 5
                shape.stroke()
            }
            return image.pngData()!.base64EncodedString()
        }

        static func seed(_ app: Workshop) async throws {
            guard CommandLine.arguments.contains("--ui-test"), app.disk.directory.path.contains("/ui-"),
                let id = app.state.primaryID
            else { throw BotError("Use a disposable chat.") }
            var tested: ResearchBrowser?
            var trail = BrowserTrail(question: "Which trail is easier?", limit: 2)
            var artwork: [UUID: Data] = [:]
            for first in [true, false] {
                let browser = ResearchBrowser()
                tested = browser
                browser.page.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                browser.setControl(true)
                let title = first ? "Birch Loop" : "Ridge Trail"
                let info =
                    first
                    ? "3 miles · Gentle slopes and a stop by the lake."
                    : "7 miles · A steep climb to the lookout."
                let url = URL(
                    string: first ? "https://example.org/birch-loop" : "https://example.com/ridge-trail")!
                let markup = """
                    <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
                    <title>\(title)</title><main>
                    <img width="320" height="180" alt="Elevation chart" src="data:image/png;base64,\(chart(first))">
                    <p>\(info)</p></main>
                    """
                browser.page.loadHTMLString(markup, baseURL: url)
                try await browser.waitUntilReadable()
                _ = try await browser.page.callAsyncJavaScript(
                    "await document.images[0].decode(); return true;", arguments: [:], in: nil,
                    contentWorld: .defaultClient)
                let page = try await browser.capture(forTask: true, includeImage: true)
                guard let pixels = page.preview else {
                    throw BotError("The public chart was missing from the citation.")
                }
                let reading = try trail.add(page: page.url, title: page.title, text: page.content, anchors: [])
                artwork[reading.source.id] = pixels
                let manual = try await browser.capture()
                guard manual.preview == nil else { throw BotError("A manual capture included an image.") }
            }
            guard let browser = tested else { throw BotError("Missing sample page.") }
            let page = browser.page
            for style in ["display:none", "filter:blur(2px)", "opacity:0.2", "transform:translateX(-260px)"] {
                _ = try await page.callAsyncJavaScript(
                    "document.images[0].style.cssText = css; return true;",
                    arguments: ["css": style], in: nil, contentWorld: .defaultClient)
                let privatePart = try await browser.capture(forTask: true, includeImage: true)
                guard privatePart.preview == nil else { throw BotError("An obscured image was captured.") }
            }
            _ = try await page.callAsyncJavaScript(
                "document.images[0].style.cssText = ''; return true;",
                arguments: [:], in: nil, contentWorld: .defaultClient)
            let other = ResearchBrowser(sharingSessionWith: browser)
            other.manualInteraction = true
            let resumed = try await browser.capture(forTask: true, includeImage: true)
            guard resumed.preview == nil else {
                throw BotError("The other tab’s takeover did not disable image capture.")
            }
            let question = Post(role: .user, text: trail.question, webSources: trail.sources)
            let reply = Post(
                role: .bot,
                text:
                    "Birch Loop is shorter and has a gentler climb. Pick Ridge Trail for a longer hike with a view.",
                author: id, authorName: "Scout", sourceQuestion: question.id)
            try app.change { $0.edit(id) { $0.posts = [question, reply] } }
            app.thumbnails.save(artwork, in: app.state)
            let opened = try Workshop(disk: app.disk)
            guard artwork.count == 2, artwork.allSatisfy({ opened.thumbnails.image(for: $0.key) == $0.value })
            else { throw BotError("The local charts didn’t survive a reopen.") }
        }
    }
#endif
