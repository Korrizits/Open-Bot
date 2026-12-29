import XCTest

extension XCTestCase {
    @MainActor func startBrowserTask(in app: XCUIApplication) {
        let run = app.buttons["web.run"]
        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: run)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
        for attempt in 0..<3 {
            guard run.exists, run.isHittable, run.isEnabled else { break }
            if attempt == 0 {
                run.press(forDuration: 0.17)
            } else {
                run.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.18)
            }
            if run.waitForNonExistence(timeout: 7) { return }
        }
        XCTAssertTrue(run.waitForNonExistence(timeout: 10), "The browser task did not start.")
    }
}
