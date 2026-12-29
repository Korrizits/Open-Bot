#if targetEnvironment(simulator)
    import XCTest

    // Install the separate, simulator-only ShareHost fixture before running.
    final class ShareSystemUITests: XCTestCase {
        @MainActor private func capture(_ title: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = title
            image.lifetime = .keepAlways
            add(image)
        }

        @MainActor private func tap(_ item: XCUIElement) {
            guard item.waitForExistence(timeout: 35) else {
                XCTFail("Missing \(item)")
                return
            }
            if !item.isHittable { _ = item.wait(for: \.isHittable, toEqual: true, timeout: 10) }
            item.tap()
        }

        @MainActor private func share(_ sample: String) throws -> (XCUIApplication, XCUIApplication) {
            try XCTSkipUnless(
                ProcessInfo.processInfo.environment["OPENBOT_SYSTEM_SHARE"] == "1",
                "Use the ShareHost fixture on a fresh simulator.")
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test", "--chat-preview", "--share-system"]
            app.launch()
            XCTAssertTrue(app.buttons["Details for Scout"].waitForExistence(timeout: 40))
            let host = XCUIApplication(bundleIdentifier: "com.korrizits.openbot.sharetesthost")
            host.launch()
            tap(host.buttons[sample])
            let target = host.cells.matching(NSPredicate(format: "label == %@", "Open Bot")).firstMatch
            if !target.waitForExistence(timeout: 12) {
                capture("System share options")
                let more = host.cells.matching(NSPredicate(format: "label == %@", "More")).firstMatch
                if more.exists { tap(more) }
            }
            capture("System share sheet")
            tap(target)
            return (app, host)
        }

        @MainActor func testTextFromASeparateApplicationThroughTheSystemShareSheet() throws {
            let (app, host) = try share("Share trail note")
            let submit = host.buttons["share.confirm"].firstMatch
            XCTAssertTrue(submit.waitForExistence(timeout: 45))
            XCTAssertTrue(host.staticTexts["The north trail is open until noon."].waitForExistence(timeout: 20))
            XCTAssertEqual(submit.label, "Send")
            capture("Send to Open Bot")
            tap(host.buttons["share.to"].firstMatch)
            XCTAssertTrue(host.searchFields.firstMatch.waitForExistence(timeout: 15))
            capture("Choose share recipient")
            tap(host.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Scout")).firstMatch)
            tap(submit)
            XCTAssertTrue(host.staticTexts["Shared"].waitForExistence(timeout: 25))
            app.activate()
            XCTAssertTrue(app.staticTexts["Ready on device"].waitForExistence(timeout: 45))
            XCTAssertTrue(
                app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@", "Shared text.txt")
                ).firstMatch.exists)
            capture("Shared reply from host")
        }
    }
#endif
