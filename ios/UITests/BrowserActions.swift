import XCTest

extension XCTestCase {
    @MainActor func startBrowserTask(in app: XCUIApplication) {
        // One send must be enough. Never press a second in-browser Run button.
        let run = app.buttons["chat.send"]
        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: run)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
        run.press(forDuration: 0.17)
        let markers = ["web.takeover", "web.saved.0", "web.draft.0", "bot.open.reply"]
        let progress = app.buttons.matching(NSPredicate(format: "identifier IN %@", markers as NSArray))
            .firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 25), "Sending should start research directly.")
        XCTAssertFalse(app.buttons["web.run"].exists)
    }
}
