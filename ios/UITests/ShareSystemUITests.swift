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

        @MainActor func testShareSheetLinkWaitsForTheBrowser() throws {
            let (app, host) = try share("Share example link")
            let save = host.buttons["share.confirm"].firstMatch
            XCTAssertTrue(host.staticTexts["example.org"].firstMatch.waitForExistence(timeout: 40))
            XCTAssertEqual(save.label, "Save")
            capture("Save shared link")
            tap(save)
            XCTAssertTrue(host.staticTexts["Shared"].waitForExistence(timeout: 25))
            app.activate()
            tap(app.buttons["shares.item"].firstMatch)
            tap(app.buttons["Attach to Scout"])
            XCTAssertFalse(app.staticTexts["Ready on device"].exists)
            tap(app.buttons["chat.plus"])
            tap(app.buttons["chat.web"])
            XCTAssertTrue(app.buttons["web.run"].waitForExistence(timeout: 25))
            XCTAssertTrue(app.buttons["web.open"].label.contains("example.org"))
            capture("Review shared website from host")
        }

        @MainActor func testPhotoFromAnotherApplicationViaDeviceOnlyClipboard() throws {
            let (app, host) = try share("Share blue swatch")
            let confirm = host.buttons["share.confirm"].firstMatch
            XCTAssertTrue(host.staticTexts["Shared photo.jpg"].firstMatch.waitForExistence(timeout: 40))
            tap(host.buttons["share.copyMode"].firstMatch)
            XCTAssertTrue(confirm.wait(for: \.label, toEqual: "Copy", timeout: 10))
            capture("Share photo with clipboard")
            tap(confirm)
            XCTAssertTrue(host.staticTexts["Shared"].waitForExistence(timeout: 25))
            app.activate()
            tap(app.navigationBars.buttons["BackButton"])
            tap(app.buttons["home.add"])
            tap(app.buttons["Shared items"])
            XCTAssertFalse(app.buttons["shares.item"].firstMatch.exists)
            let paste = app.buttons["shares.paste"].firstMatch
            XCTAssertTrue(paste.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            tap(paste)
            let attach = app.buttons["Attach to Scout"]
            XCTAssertTrue(attach.waitForExistence(timeout: 30))
            capture("Review photo from clipboard")
            tap(attach)
            XCTAssertTrue(app.buttons["Remove Shared photo.jpg"].waitForExistence(timeout: 25))
            XCTAssertFalse(app.staticTexts["Ready on device"].exists)
            capture("Photo from share sheet in draft")
        }
    }
#endif
