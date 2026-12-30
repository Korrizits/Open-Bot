import AppKit
import Foundation
import WebKit

// Runs the production scripts in WebKit's isolated world. Every page is a
// local string. The test never opens a website or submits a form.
@main @MainActor struct BrowserCheck {
    static func main() async {
        do {
            try await run()
        } catch {
            print("WebKit check failed", error.localizedDescription)
            exit(1)
        }
    }

    static func run() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 390, height: 844), configuration: config)
        let url = URL(string: "https://example.org/trail")!
        let page = #"""
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; form-action 'none'">
            <title>Trail info</title><body><main>
            <h1>Visitor information</h1>
            <h2 hidden>Private</h2>
            <form><h2>Secret name</h2><input value="should stay hidden"></form>
            <div style="height:1590px">Our paths</div>
            <h2>East path</h2><section>Check the trail guide</section>
            <p>Take <strong>route <em>7</em></strong> north to the foot<span>bridge</span>.</p>
            <p>South <button>ignored</button>gate</p>
            <p>North <span hidden>secret</span>station</p>
            <p>West </p><p>entrance</p>
            <details><summary>Hours and rates</summary><p>Open 7am until sunset</p></details>
            <details hidden><summary>Hidden</summary>Skip this</details>
            <button type="button" popovertarget="parking"><span>Parking</span> fees</button>
            <div popover id="parking">Day parking costs five dollars.</div>
            <button disabled popovertarget="parking">Disabled</button>
            <button hidden popovertarget="parking">Invisible</button>
            <button popovertarget="parking" popovertargetaction="hide">Close rates</button>
            <form><button popovertarget="parking">Form action</button></form>
            <button popovertarget="editor">Editor</button>
            <div popover id="editor"><textarea></textarea></div>
            <button>Private option</button>
            <h3>Help</h3><h3>Help</h3>
            <form id="park" action="/feedback">
              <label for="feedback">Feedback</label><textarea id="feedback" maxlength="150"></textarea>
              <label for="taken">Note</label><textarea id="taken">My private wording</textarea>
              <label for="inert">Comment</label><input type="text" id="inert" readonly>
              <label for="private-code">Message</label><input type="text" id="private-code">
              <label for="invisible">Subject</label><input type="text" id="invisible" hidden>
              <label for="duplicate-a">Title</label><input type="text" id="duplicate-a">
              <label for="duplicate-b">Title</label><input type="text" id="duplicate-b">
              <input type="submit" value="Submit">
            </form>
            <form action="https://example.net/elsewhere">
              <label for="foreign">Summary</label><textarea id="foreign"></textarea>
            </form>
            <div style="height:1800px">Passes</div>
            <p>Cabins for rent</p></main></body>
            """#
        web.loadHTMLString(page, baseURL: url)
        for _ in 0..<200 {
            if web.url == url && !web.isLoading { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func run(_ script: String, _ args: [String: Any]) async throws -> [String: Any] {
            guard
                let value = try await web.callAsyncJavaScript(
                    script, arguments: args, in: nil,
                    contentWorld: .defaultClient) as? [String: Any]
            else { throw BotError("Missing page response.") }
            return value
        }
        func move(_ action: String, _ phrase: String = "", _ expected: String? = nil) async throws -> [String:
            Any]
        {
            try await run(
                WebPageMoves.script,
                ["expected": expected ?? url.absoluteString, "action": action, "phrase": phrase])
        }
        func capture() async throws -> String {
            let raw = try await run(
                WebPageContents.script,
                [
                    "collectLinks": true, "collectImage": false, "imageWidth": 416, "imageHeight": 234,
                    "maxTables": 6, "maxRows": 120, "maxColumns": 12, "maxCell": 240,
                ])
            return WebPageContents(raw).text
        }
        let before = try await capture()
        guard !before.contains("Open 7am"), !before.contains("private wording"), !before.contains("Day parking") else {
            throw BotError("Hidden text in source.")
        }
        let outline = try await move("list")
        guard outline["headings"] as? [String] == ["Visitor information", "East path", "Help", "Help"],
            outline["sections"] as? [String] == ["Hours and rates", "Parking fees"]
        else { throw BotError("Unexpected outline.") }
        for (action, phrase, expected) in [
            ("find", "Secret name", "missing"), ("find", "Private option", "missing"),
            ("find", "South gate", "missing"), ("find", "West entrance", "missing"),
            ("find", "North station", "missing"), ("find", "ignored", "missing"),
            ("section", "private", "missing"), ("section", "Help", "ambiguous"),
            ("expand", "Hidden", "missing"), ("submit", "", "unsupported"),
            ("expand", "Form action", "missing"), ("expand", "Editor", "missing"),
            ("expand", "Disabled", "missing"), ("expand", "Close rates", "missing"),
            ("expand", "Invisible", "missing"),
        ] {
            guard try await move(action, phrase)["error"] as? String == expected else {
                throw BotError("Unexpected permission for \(action).")
            }
        }
        guard
            try await move("expand", "Hours and rates", "https://example.com/")["error"] as? String == "changed"
        else { throw BotError("Wrong page accepted.") }
        for (action, phrase) in [
            ("down", ""), ("section", "east path"), ("expand", "Hours and rates"),
            ("find", "take route 7 north"), ("find", "footbridge"), ("find", "7"),
            ("expand", "Hours and rates"), ("find", "until sunset"), ("bottom", ""), ("up", ""), ("top", ""),
        ] {
            guard try await move(action, phrase)["error"] == nil else { throw BotError("Failed to \(action).") }
        }
        try await modify("window.taps=0;document.addEventListener('click',()=>window.taps++)")
        for _ in 0..<2 {
            guard try await move("expand", "Parking fees")["focus"] as? String == "Day parking costs five dollars." else {
                throw BotError("Failed to open the parking disclosure.")
            }
        }
        let after = try await capture()
        guard after.contains("Open 7am"), after.contains("Day parking"), !after.contains("Secret name") else {
            throw BotError("Wrong disclosure text.")
        }
        try await modify("document.querySelector('main').append(document.querySelector('button[popovertarget]').cloneNode(true))")
        guard try await move("expand", "Parking fees")["error"] as? String == "ambiguous",
            try await web.evaluateJavaScript("window.taps") as? Int == 0
        else { throw BotError("Ambiguous disclosure accepted or button clicked.") }
        print("Verified movement, visibility, native disclosures, zero clicks and changed-page handling.")
        var nonce = UUID().uuidString
        func fields(_ opening: Bool = true, text: String = "") async throws -> [String: Any] {
            try await run(
                WebDraftScript.source,
                [
                    "expected": url.absoluteString, "nonce": nonce,
                    "key": opening ? "" : nonce + ".0", "text": text,
                ])
        }
        func inspect() async throws {
            nonce = UUID().uuidString
            guard let labels = try await fields()["fields"] as? [[String: Any]], labels.count == 1,
                labels.first?["label"] as? String == "Feedback", labels.first?["limit"] as? Int == 150,
                labels.first?["value"] == nil
            else { throw BotError("Incorrect field eligibility.") }
        }
        func modify(_ js: String) async throws {
            _ = try await web.evaluateJavaScript(
                "(()=>{const box=document.getElementById('feedback'); \(js);return true})()")
        }
        for (change, restore) in [
            ("box.value='Existing draft'", "box.value=''"),
            ("box.replaceWith(box.cloneNode(true))", ""),
            ("box.readOnly=true", "box.readOnly=false"),
            ("box.form.action='https://example.net/'", "box.form.action='/feedback'"),
            ("box.labels[0].textContent='Comment'", "box.labels[0].textContent='Feedback'"),
        ] {
            try await inspect()
            try await modify(change)
            guard try await fields(false, text: "Wrong field")["error"] != nil else {
                throw BotError("Used a changed field.")
            }
            try await modify(restore)
        }
        try await inspect()
        try await modify(
            "window.submits=0;window.edits=0;document.addEventListener('submit',e=>{e.preventDefault();window.submits++});box.addEventListener('input',()=>window.edits++)"
        )
        guard try await fields(false, text: "Are bikes allowed?")["filled"] as? Bool == true,
            try await fields(false, text: "Twice")["error"] != nil
        else { throw BotError("Wrong number of writes.") }
        let receipt =
            "window.edits===1 && window.submits===0 && document.getElementById('feedback').value==='Are bikes allowed?' && document.getElementById('taken').value==='My private wording'"
        guard try await web.evaluateJavaScript(receipt) as? Bool == true,
            !(try await capture()).contains("bikes allowed")
        else {
            throw BotError("The form changed outside the selected field.")
        }
        try await modify("box.value='';document.querySelector('input').type='password'")
        guard try await fields()["protected"] as? Bool == true,
            try await move("down")["protected"] as? Bool == true
        else { throw BotError("Sign-in page exposed.") }
        print("Verified blank field selection, stale controls, protected pages, one edit and zero submissions.")
    }
}
