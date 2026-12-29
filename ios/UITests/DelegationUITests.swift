import XCTest

final class DelegationUITests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--chat-preview", "--bot-messages"]
        app.launch()
        waitFor(app.staticTexts["Take the ridge path."])
        return app
    }

    @MainActor private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func waitFor(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), "Missing \(element)")
    }

    @MainActor private func open(_ button: XCUIElement, showing next: XCUIElement) {
        waitFor(button)
        button.press(forDuration: 0.15)
        for _ in 0..<2 {
            if next.waitForExistence(timeout: 6) { return }
            guard button.exists && button.isEnabled && button.isHittable && !next.exists else { break }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.19)
        }
        waitFor(next)
    }

    @MainActor private func enter(_ text: String, in app: XCUIApplication) -> XCUIElement {
        let field = element("chat.prompt", in: app)
        waitFor(field)
        let keyboard = app.keyboards.firstMatch
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.5)).press(forDuration: 0.16)
        if !keyboard.waitForExistence(timeout: 8) {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        }
        if !keyboard.waitForExistence(timeout: 7) { field.press(forDuration: 0.19) }
        waitFor(keyboard)
        field.typeText(text)
        return field
    }

    @MainActor private func openRobin(in app: XCUIApplication) {
        let robin = app.buttons.matching(NSPredicate(format: "label == %@", "Details for Robin")).firstMatch
        open(app.buttons["bot.open.reply"], showing: robin)
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
    }

    @MainActor private func reply(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    @MainActor func testAssignedResearchUsesRealBrowserThenRepliesInBothChats() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENBOT_LIVE_WEB"] == "1",
            "Opt in with TEST_RUNNER_OPENBOT_LIVE_WEB=1 for the live public site.")
        let app = launch()
        _ = enter("Ask Robin to read https://example.org", in: app)
        let run = app.buttons["web.run"]
        open(app.buttons["chat.send"], showing: run)
        XCTAssertTrue(run.label.contains("Robin"))
        XCTAssertFalse(app.buttons["bot.review"].exists)
        capture("Research with Robin")
        startBrowserTask(in: app)
        waitFor(reply("Robin verified the domain is a documentation example [1].", in: app))
        capture("Cited result in Scout")
        openRobin(in: app)
        waitFor(app.buttons["web.saved.0"].firstMatch)
        waitFor(reply("The example domain is for documentation [1].", in: app))
        capture("Source in Robin")
    }

    @MainActor func testNamedBotReceivesTheFileExcerptWithoutRelayingASecondMessage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test", "--chat-preview", "--bot-messages", "--file-handoff"]
        app.launch()
        waitFor(app.staticTexts["Take the ridge path."])
        open(app.buttons["chat.send"], showing: app.buttons["bot.open.reply"])
        waitFor(reply("You can go in at 7:30 am.", in: app))
        XCTAssertFalse(app.buttons["bot.review"].exists)
        XCTAssertFalse(app.buttons["bot.send"].exists)
        capture("File answer in Scout")
        openRobin(in: app)
        waitFor(reply("The center opens at 7:30 am.", in: app))
        let excerpt = app.buttons["bot.excerpt.0"].firstMatch
        waitFor(excerpt)
        XCTAssertTrue(excerpt.label.contains("Cedar.txt"))
        XCTAssertFalse(app.buttons["Remove Cedar.txt"].exists)
        capture("File excerpt in Robin")
        let text = element("bot.excerpt.text", in: app)
        open(excerpt, showing: text)
        XCTAssertEqual(text.label, "The visitor center opens at 7:30 am.")
        capture("Shared excerpt copy")
        app.buttons["bot.excerpt.close"].press(forDuration: 0.16)
        XCTAssertTrue(text.waitForNonExistence(timeout: 20))
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
    }

    @MainActor func testModelChoosesAnotherBotWithoutAnOwnerRelay() {
        let app = launch()
        _ = enter("Plan the hike.", in: app)
        open(app.buttons["chat.send"], showing: app.buttons["bot.open.reply"])
        waitFor(reply("We’ll take the ridge and avoid the closed bridge.", in: app))
        let last = reply("We’ll take the ridge and avoid the closed bridge.", in: app)
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: last)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 12), .completed)
        XCTAssertFalse(app.buttons["bot.review"].exists)
        XCTAssertFalse(app.buttons["bot.send"].exists)
        capture("Automatic bot conversation")
        openRobin(in: app)
        waitFor(reply("Which trail is safe?", in: app))
        waitFor(reply("The bridge is closed. Take the ridge.", in: app))
        XCTAssertFalse(reply("Plan the hike.", in: app).exists)
        capture("Automatic recipient")
    }

    @MainActor func testPrivateMentionReviewAndJumpToRecipient() {
        let app = launch()
        let prompt = enter("@ro", in: app)
        let suggestion = app.buttons["bot.mention.Robin"]
        waitFor(suggestion)
        capture("Mention a bot")
        suggestion.tap()
        XCTAssertEqual(prompt.value as? String, "@Robin ")
        prompt.typeText("Review my plan")
        open(app.buttons["chat.plus"], showing: app.buttons["bot.compose"])
        open(app.buttons["bot.compose"], showing: app.buttons["bot.review"])
        XCTAssertEqual(element("bot.request", in: app).value as? String, "Review my plan")
        let memory = app.buttons["bot.memory"]
        waitFor(memory)
        if !memory.isHittable { app.swipeUp() }
        XCTAssertEqual(memory.value as? String, "Excluded")
        memory.tap()
        let optedIn = NSPredicate(format: "value == 'Included'")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: optedIn, object: memory)],
                timeout: 5), .completed)
        capture("Choose recipient memory")
        open(app.buttons["bot.review"], showing: app.buttons["bot.send"])
        waitFor(element("bot.local", in: app))
        let reviewed = element("bot.message", in: app)
        waitFor(reviewed)
        XCTAssertEqual(reviewed.label, "Review my plan")
        capture("Review on-device question")
        open(app.buttons["bot.send"], showing: app.buttons["bot.open.reply"])
        // The fixture answers this way only with one user message, Robin's
        // local model, the matching skill and the explicitly chosen memory.
        waitFor(reply("Robin suggests a red shell.", in: app))
        capture("Answer in Scout")
        openRobin(in: app)
        waitFor(reply("Robin suggests a red shell.", in: app))
        capture("Linked answer in Robin")
    }

    @MainActor func testSelectOutputRewriteAndDeclineExternalRequest() {
        let app = launch()
        let answer = app.staticTexts["Take the ridge path."]
        answer.press(forDuration: 1.1)
        open(app.buttons["Ask another bot"], showing: app.buttons["bot.recipient.Atlas"])
        capture("Select a bot")
        open(app.buttons["bot.recipient.Atlas"], showing: app.buttons["bot.rewrite"])
        let message = element("bot.request", in: app)
        let initial = message.value as? String
        XCTAssertTrue(initial?.contains("> Take the ridge path.") == true)
        XCTAssertFalse(initial?.contains("Which trail") == true)
        open(app.buttons["bot.rewrite"], showing: app.buttons["bot.undo"])
        XCTAssertEqual(message.value as? String, "Could you double-check this trail?")
        app.buttons["bot.undo"].tap()
        XCTAssertEqual(message.value as? String, initial)
        open(app.buttons["bot.review"], showing: app.buttons["bot.decline"])
        let endpoint = element("bot.endpoint", in: app)
        waitFor(endpoint)
        XCTAssertEqual(endpoint.label, "https://example.org/v1/chat/completions")
        capture("Review external provider")
        app.buttons["bot.decline"].tap()
        XCTAssertTrue(app.buttons["bot.send"].waitForNonExistence(timeout: 10))
        waitFor(answer)
        XCTAssertFalse(app.buttons["bot.open.request"].exists)
        XCTAssertFalse(app.buttons["bot.open.reply"].exists)
    }

    @MainActor func testQueueCanBeCancelledWithoutInterruptingTheBusyBot() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["--ui-test", "--chat-preview", "--bot-messages", "--busy-bot"]
        app.launch()
        let cancel = app.buttons["bot.cancelQueued"]
        waitFor(cancel)
        waitFor(app.staticTexts["Waiting for Robin"])
        capture("Bot waiting for a teammate")
        open(app.navigationBars.buttons.element(boundBy: 0), showing: app.buttons["home.settings"])
        let helper = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Robin")).firstMatch
        open(helper, showing: app.staticTexts["Request from Scout"])
        waitFor(app.staticTexts["Working on another request"])
        capture("Incoming request while busy")
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 10))
        cancel.press(forDuration: 0.18)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Working on another request"].exists)
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
    }

    @MainActor func testCasualAskStopsAndReopensReviewFromDestination() {
        let app = launch()
        _ = enter("Have Robin review the map", in: app)
        open(app.buttons["chat.send"], showing: app.buttons["bot.open.reply"])
        waitFor(reply("Looking over the map", in: app))
        openRobin(in: app)
        open(app.buttons["bot.stop"], showing: app.buttons["Review again"])
        capture("Stopped from the recipient")
        open(app.buttons["Review again"], showing: app.buttons["bot.review"])
        XCTAssertEqual(element("bot.request", in: app).value as? String, "review the map")
        app.buttons["bot.cancel"].tap()
        XCTAssertTrue(app.buttons["bot.review"].waitForNonExistence(timeout: 10))
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
    }
}
