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
        button.tap()
        if next.waitForExistence(timeout: 6) { return }
        if button.exists && button.isEnabled && button.isHittable && !next.exists {
            button.press(forDuration: 0.18)
        }
        waitFor(next)
    }

    @MainActor private func enter(_ text: String, in app: XCUIApplication) -> XCUIElement {
        let field = element("chat.prompt", in: app)
        waitFor(field)
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 6) { field.tap() }
        field.typeText(text)
        return field
    }

    @MainActor private func openRobin(in app: XCUIApplication) {
        let robin = app.buttons.matching(NSPredicate(format: "label == %@", "Details for Robin")).firstMatch
        open(app.buttons["bot.open.reply"], showing: robin)
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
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
        open(app.buttons["chat.send"], showing: app.buttons["bot.review"])
        XCTAssertEqual(element("bot.request", in: app).value as? String, "Review my plan")
        let memory = app.switches["bot.memory"].firstMatch
        waitFor(memory)
        if !memory.isHittable { app.swipeUp() }
        XCTAssertEqual(memory.value as? String, "0")
        memory.tap()
        let optedIn = NSPredicate(format: "value == '1'")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: optedIn, object: memory)], timeout: 3)
            != .completed, memory.value as? String == "0"
        {
            memory.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: optedIn, object: memory)],
            timeout: 5), .completed)
        capture("Choose recipient memory")
        open(app.buttons["bot.review"], showing: app.buttons["bot.send"])
        waitFor(element("bot.local", in: app))
        let reviewed = element("bot.message", in: app)
        waitFor(reviewed)
        XCTAssertEqual(reviewed.label, "Review my plan")
        capture("Review on-device question")
        app.buttons["bot.send"].tap()
        // The fixture answers this way only with one user message, Robin's
        // local model, the matching skill and the explicitly chosen memory.
        waitFor(app.staticTexts["Robin suggests a red shell."])
        capture("Answer in Scout")
        openRobin(in: app)
        waitFor(app.staticTexts["Robin suggests a red shell."])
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

    @MainActor func testCasualAskStopsAndReopensReviewFromDestination() {
        let app = launch()
        _ = enter("Have Robin review the map", in: app)
        open(app.buttons["chat.send"], showing: app.buttons["bot.review"])
        open(app.buttons["bot.review"], showing: app.buttons["bot.send"])
        app.buttons["bot.send"].tap()
        waitFor(app.staticTexts["Looking over the map"])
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
