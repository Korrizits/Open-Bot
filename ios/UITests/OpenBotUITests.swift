import XCTest

final class OpenBotUITests: XCTestCase {
    @MainActor private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test"] + arguments
        app.launch()
        return app
    }

    @MainActor private func capture(_ label: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = label
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func waitFor(_ view: XCUIElement) {
        XCTAssertTrue(view.waitForExistence(timeout: 30), "Missing \(view)")
    }

    // SwiftUI can expose elements from the underlying navigation stack
    // even while a modal sheet covers them. Check both sides of dismissal.
    @MainActor private func dismissSheet(_ done: XCUIElement, returningTo destination: XCUIElement) {
        waitFor(done)
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 20))
        // On a busy simulator the backing view can be accessible while
        // the dismissing sheet is still on screen. Retry only an unchanged
        // dismiss control, and verify that it is actually gone.
        let label = done.label
        let id = done.identifier
        done.press(forDuration: 0.15)
        for _ in 0..<2 {
            if done.waitForNonExistence(timeout: 5) { break }
            guard done.exists, done.isEnabled, done.isHittable, done.identifier == id, done.label == label
            else { break }
            done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.19)
        }
        XCTAssertTrue(done.waitForNonExistence(timeout: 18), "The sheet is still presented.")
        waitFor(destination)
        XCTAssertTrue(destination.wait(for: \.isHittable, toEqual: true, timeout: 20))
    }

    // A simulator under memory pressure can lose a touch while the keyboard
    // or a system animation is settling. Retry navigation only while the
    // source control is still active and the destination is still absent.
    @MainActor private func open(_ control: XCUIElement, expecting destination: XCUIElement) {
        waitFor(control)
        for attempt in 0..<3 {
            guard control.exists && control.isEnabled && (attempt == 0 || !destination.exists) else { break }
            if attempt == 0 {
                control.press(forDuration: 0.14)
            } else if control.isHittable {
                control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.19)
            } else {
                break
            }
            if destination.waitForExistence(timeout: 7) { return }
        }
        waitFor(destination)
    }

    @MainActor private func message(_ text: String, in app: XCUIApplication) {
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text))
            .firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 30), "Missing chat result: \(text)")
    }

    @MainActor private func type(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        waitFor(field)
        field.tap()
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 7) {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5)).tap()
        }
        if !keyboard.waitForExistence(timeout: 6) {
            field.press(forDuration: 0.18)
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "Keyboard did not focus the requested field")
        }
        field.typeText(text)
    }

    @MainActor private func send(_ text: String, in app: XCUIApplication) {
        let prompt = element("chat.prompt", in: app)
        type(text, into: prompt, in: app)
        let send = element("chat.send", in: app)
        waitFor(send)
        XCTAssertTrue(send.isEnabled)
        send.press(forDuration: 0.18)
        if !send.waitForNonExistence(timeout: 6), send.exists, send.isHittable,
            prompt.value as? String == text
        {
            send.tap()
        }
        XCTAssertTrue(send.waitForNonExistence(timeout: 10), "Sending must clear the draft")
    }

    @MainActor func testDirectHostedSendAndOptionalTextOnlyWithoutNetwork() {
        for photos in [false, true] {
            let app = launch(["--chat-preview", "--photo-review"])
            let send = app.buttons["chat.send"]
            waitFor(send)
            if photos {
                send.tap()
            } else {
                send.press(forDuration: 1)
                let text = app.buttons["Send text only"].firstMatch
                waitFor(text)
                text.tap()
            }
            XCTAssertFalse(app.staticTexts["Send to another model?"].exists)
            message(photos ? "One resized photo." : "Recognized text only.", in: app)
            XCTAssertFalse(app.staticTexts[photos ? "Recognized text only." : "One resized photo."].exists)
            self.send("Follow up", in: app)
            message("Direct reply without previous photos.", in: app)
        }
    }

    @MainActor func testVoiceChatStaysUnderTheHeaderWhileExpandedAndMinimized() {
        let app = launch(["--chat-preview"])
        waitFor(app.staticTexts["Keep the list handy, please."])
        let toggle = app.buttons["voice.expand"]
        let microphone = app.buttons["Start voice chat"]
        open(microphone, expecting: toggle)
        let end = app.buttons["voice.end"]
        waitFor(end)
        XCTAssertFalse(element("chat.prompt", in: app).exists)
        XCTAssertTrue(app.staticTexts["Keep the list handy, please."].exists)
        capture("Voice chat in conversation")
        let minimize = app.buttons["voice.minimize"]
        open(toggle, expecting: minimize)
        waitFor(app.buttons["Try again"])
        capture("Expanded voice chat")
        dismissSheet(minimize, returningTo: toggle)
        waitFor(end)
        open(end, expecting: microphone)
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 10))
        open(app.buttons["Start dictation"], expecting: app.buttons["Cancel"])
        dismissSheet(app.buttons["Cancel"], returningTo: microphone)
        XCTAssertFalse(end.exists)
    }

    @MainActor func testLocalVoiceMemoRendersAndSeeksWithoutPlayingOnTheHost() {
        let app = launch(["--chat-preview"])
        waitFor(app.staticTexts["Keep the list handy, please."])
        send("Send me a voice memo about the trail", in: app)
        let play = app.buttons["memo.play"]
        waitFor(play)
        XCTAssertEqual(play.label, "Play voice memo")
        open(app.buttons["memo.transcript"], expecting: app.staticTexts["Ready on device"])
        open(app.buttons["memo.actions"], expecting: app.buttons["memo.prepare"])
        let duration = element("memo.duration", in: app)
        open(app.buttons["memo.prepare"], expecting: duration)
        XCTAssertTrue(duration.label.contains("/"))
        let rate = app.buttons["memo.speed"]
        waitFor(rate)
        rate.tap()
        XCTAssertEqual(rate.value as? String, "1.5")
        let waveform = element("memo.waveform", in: app)
        waitFor(waveform)
        waveform.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertEqual(play.label, "Play voice memo")
        capture("Voice memo")
        open(app.buttons["memo.actions"], expecting: app.buttons["memo.save"])
        XCTAssertTrue(app.buttons["memo.save"].isEnabled)
        XCTAssertFalse(app.buttons["memo.prepare"].exists)
    }

    @MainActor func testReplyThreadKeepsBothDraftsAndReopensFromTheIndex() {
        let app = launch(["--chat-preview"])
        let root = app.staticTexts["Keep the list handy, please."]
        waitFor(root)
        let prompt = element("chat.prompt", in: app)
        type("Unsent main message", into: prompt, in: app)
        root.press(forDuration: 1.1)
        open(app.buttons["Reply in Thread"], expecting: element("thread.divider", in: app))
        let mainHeader = app.buttons["Details for Scout"]
        XCTAssertNotEqual(prompt.value as? String, "Unsent main message")
        send("Add a map", in: app)
        message("Ready on device", in: app)
        type("Unsent follow-up", into: prompt, in: app)
        capture("Conversation thread")
        open(app.navigationBars.buttons.element(boundBy: 0), expecting: mainHeader)
        let link = app.buttons["thread.open"]
        waitFor(link)
        XCTAssertEqual(prompt.value as? String, "Unsent main message")
        XCTAssertFalse(app.staticTexts["Add a map"].exists)
        capture("Thread in conversation")
        open(app.buttons["chat.actions"], expecting: app.buttons["chat.threads"])
        open(app.buttons["chat.threads"], expecting: app.buttons["thread.item"])
        capture("Threads")
        open(app.buttons["thread.item"], expecting: element("thread.divider", in: app))
        message("Add a map", in: app)
        XCTAssertEqual(prompt.value as? String, "Unsent follow-up")
        open(app.navigationBars.buttons.element(boundBy: 0), expecting: mainHeader)
        open(link, expecting: element("thread.divider", in: app))
        XCTAssertEqual(prompt.value as? String, "Unsent follow-up")
    }

    @MainActor func testLargerOfflineModelRequiresExplicitDownloadAndDefaultsToWiFi() {
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.offline"])
        let download = app.buttons["models.offline.start"]
        open(app.buttons["models.offline"], expecting: download)
        let cellular = app.switches["Allow cellular data"].firstMatch
        waitFor(cellular)
        XCTAssertEqual(cellular.value as? String, "0")
        capture("Optional offline model")
        open(download, expecting: app.buttons["Download over Wi-Fi"])
        let cancel = app.alerts.buttons["Cancel"]
        waitFor(cancel)
        cancel.press(forDuration: 0.18)
        XCTAssertTrue(app.buttons["Download over Wi-Fi"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(download.isEnabled)
        XCTAssertFalse(app.buttons["Cancel download"].exists)
    }

    @MainActor func testPrivateConversation() {
        let app = launch()
        let first = app.buttons["welcome.start"]
        waitFor(first)
        capture("Welcome")
        open(first, expecting: app.buttons["chat.details"])
        capture("Empty chat")
        send("Remember that Friday is free.", in: app)
        message("I’ll remember that in this chat.", in: app)
        send("What do you remember?", in: app)
        message("1. Friday is free.", in: app)
        send("/stats one two three", in: app)
        message("3 words · 13 characters", in: app)
        send("Hold", in: app)
        message("Preparing", in: app)
        send("Stop now", in: app)
        message("Stopped.", in: app)
        send("Try this", in: app)
        message("Ready on device", in: app)
        capture("Conversation")
        open(app.buttons["chat.details"], expecting: element("profile.name", in: app))
        capture("Profile")
        app.buttons["profile.save"].tap()
        waitFor(element("chat.actions", in: app))
    }

    @MainActor func testBotCreationAndModelList() {
        let app = launch()
        let details = app.buttons["chat.details"]
        open(app.buttons["welcome.start"], expecting: details)
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.add"])
        open(app.buttons["home.add"], expecting: app.buttons["New Bot"])
        let field = element("profile.name", in: app)
        open(app.buttons["New Bot"], expecting: field)
        type("Scout", into: field, in: app)
        open(app.buttons["profile.save"], expecting: details)
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        capture("Bot list")
        open(app.buttons["home.settings"], expecting: app.buttons["Models"])
        let addModel = app.buttons["models.add"]
        open(app.buttons["Models"], expecting: addModel)
        // The last row can report hittable with its center over the home indicator.
        let bottom = app.frame.maxY - 34
        if addModel.frame.maxY > bottom {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(addModel.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertLessThanOrEqual(addModel.frame.maxY, bottom)
        capture("On-device mode")
        let name = element("model.name", in: app)
        open(addModel, expecting: name)
        XCTAssertEqual(name.value as? String, "Custom")
        XCTAssertFalse(app.buttons["model.browse"].isEnabled)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        capture("Custom connection")
        open(app.buttons["model.preset"], expecting: app.buttons["External CLIProxyAPI"])
        app.buttons["External CLIProxyAPI"].tap()
        XCTAssertTrue(app.buttons["model.browse"].wait(for: \.isEnabled, toEqual: true, timeout: 12))
        XCTAssertEqual(element("model.base", in: app).value as? String, "http://127.0.0.1:8317/v1")
        capture("Connection")
        let catalog = app.navigationBars["Choose a model"]
        open(app.buttons["model.browse"], expecting: catalog)
        XCTAssertFalse(app.buttons["Fetch models"].exists)
        capture("Direct model lookup")
        catalog.buttons["Cancel"].tap()
        XCTAssertTrue(catalog.waitForNonExistence(timeout: 6))
        XCTAssertEqual(name.value as? String, "External CLIProxyAPI")
        XCTAssertEqual(element("model.base", in: app).value as? String, "http://127.0.0.1:8317/v1")
    }

    @MainActor func testModelCheckIsExplicitAndDoesNotSendOrClearTheChatDraft() {
        let app = launch(["--chat-preview", "--photo-review"])
        let prompt = element("chat.prompt", in: app)
        waitFor(prompt)
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        open(app.buttons["home.settings"], expecting: app.buttons["Models"])
        let manage = app.buttons.matching(identifier: "models.manage").firstMatch
        open(app.buttons["Models"], expecting: manage)
        let check = app.buttons.matching(identifier: "connection.test").firstMatch
        open(manage, expecting: check)
        XCTAssertFalse(element("connection.success", in: app).exists)
        open(check, expecting: element("connection.success", in: app))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture("Connection received reply")
        let toggle = app.switches.matching(identifier: "connection.stream").firstMatch
        waitFor(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        setSwitch(toggle, to: "0")
        let save = app.buttons.matching(identifier: "connection.save").firstMatch
        waitFor(save)
        XCTAssertFalse(check.isEnabled)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(check.isEnabled)
        XCTAssertFalse(element("connection.success", in: app).exists)
        open(app.buttons["connection.close"], expecting: manage)
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["settings.connected"])
        dismissSheet(app.buttons["Done"], returningTo: app.buttons["home.settings"])
        open(
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Scout")).firstMatch,
            expecting: prompt)
        XCTAssertEqual(prompt.value as? String, "Which color is this?")
        XCTAssertFalse(app.staticTexts["OK"].exists)
    }

    @MainActor func testTimeInAnotherCityUsesLocalAnswerAndClockSharingIsOffByDefault() {
        let app = launch()
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: prompt)
        send("What time is it in Tokyo?", in: app)
        let clock = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Asia/Tokyo")).firstMatch
        waitFor(clock)
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
        capture("Offline city time")
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        let settings = element("settings.region", in: app)
        open(app.buttons["home.settings"], expecting: settings)
        let zone = element("region.zone", in: app)
        open(settings, expecting: zone)
        let include = app.switches.matching(identifier: "region.context").firstMatch
        waitFor(include)
        XCTAssertEqual(include.value as? String, "0")
        capture("Bot language and time")
        open(zone, expecting: app.searchFields.firstMatch)
        type("Tokyo", into: app.searchFields.firstMatch, in: app)
        let tokyo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Asia/Tokyo")).firstMatch
        open(tokyo, expecting: zone)
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 10))
        waitFor(app.staticTexts.matching(NSPredicate(format: "label == %@", "Asia/Tokyo")).firstMatch)
        XCTAssertEqual(include.value as? String, "0")
    }

    @MainActor func testKeychainStoresReplacesAndRemovesOnlyTheChosenModelKey() {
        let app = launch(["--test-keychain"])
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 45))
        XCTAssertTrue(
            app.staticTexts["Keychain replacement verified"].exists, app.alerts.firstMatch.debugDescription)
    }

    @MainActor func testHuggingFaceAuthorizationRequiresPublicClientAndCanCancelOffline() {
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.providers"])
        open(app.buttons["models.providers"], expecting: app.searchFields.firstMatch)
        type("Hugging Face", into: app.searchFields.firstMatch, in: app)
        let login = app.buttons["provider.hub.login"]
        open(app.buttons["provider.Hugging Face"], expecting: login)
        let request = app.buttons["hub.request"]
        open(login, expecting: request)
        XCTAssertFalse(request.isEnabled)
        capture("Hugging Face device setup")
        type("public-test", into: app.textFields["hub.client"], in: app)
        XCTAssertTrue(request.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        // Cancel before asking a live provider for a code.
        dismissSheet(app.buttons["hub.cancel"], returningTo: login)
        XCTAssertFalse(app.buttons["provider.save"].isEnabled)
    }

    @MainActor func testImportRealWeightsAssignTestAndRemoveThePrivateCopy() {
        let app = launch(["--offline-check", "--model-file-source"])
        let files = app.buttons["models.files"]
        let details = app.buttons["chat.details"]
        let manage = app.buttons["profile.models"]
        open(app.buttons["welcome.start"], expecting: details)
        open(details, expecting: manage)
        open(manage, expecting: files)
        let choose = app.buttons["model.file.choose"]
        open(files, expecting: choose)
        let start = app.buttons["model.file.import"]
        open(choose, expecting: start)
        let name = element("model.file.name", in: app)
        waitFor(name)
        XCTAssertEqual(name.value as? String, "qwen")
        capture("Import local weights")
        let row = app.buttons["model.file.row"]
        start.press(forDuration: 0.18)
        XCTAssertTrue(row.waitForExistence(timeout: 150))
        capture("Local model files")
        let test = app.buttons["model.file.test"]
        open(row, expecting: test)
        let bot = app.buttons["model.file.assign"].firstMatch
        waitFor(bot)
        XCTAssertEqual(bot.value as? String, "Choose")
        test.press(forDuration: 0.18)
        let answer = element("model.file.answer", in: app)
        XCTAssertTrue(answer.waitForExistence(timeout: 180))
        XCTAssertTrue(answer.label.localizedCaseInsensitiveContains("Paris"))
        XCTAssertEqual(bot.value as? String, "Choose")
        bot.press(forDuration: 0.18)
        XCTAssertTrue(bot.wait(for: \.isSelected, toEqual: true, timeout: 15))
        capture("Local model test and assignment")
        let back = app.navigationBars.buttons["BackButton"]
        open(back, expecting: row)
        open(back, expecting: files)
        open(back, expecting: manage)
        open(app.buttons["profile.save"], expecting: details)
        waitFor(app.staticTexts["qwen · Offline"])
        open(details, expecting: manage)
        open(manage, expecting: files)
        open(files, expecting: row)
        open(row, expecting: test)
        XCTAssertTrue(bot.wait(for: \.isSelected, toEqual: true, timeout: 15))
        let remove = app.buttons["model.file.remove"]
        let confirm = app.buttons["Remove and use included Qwen"]
        open(remove, expecting: confirm)
        confirm.press(forDuration: 0.18)
        XCTAssertTrue(row.waitForNonExistence(timeout: 25))
        waitFor(choose)
        XCTAssertFalse(app.buttons["model.file.test"].exists)
        open(back, expecting: files)
        open(back, expecting: manage)
        open(app.buttons["profile.save"], expecting: details)
        waitFor(app.staticTexts["Qwen 2.5 · Offline"])
    }

    @MainActor func testQwenWorkspaceKeepsCredentialsPinnedToTheChosenRegion() {
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.providers"])
        open(app.buttons["models.providers"], expecting: app.searchFields.firstMatch)
        type("Qwen Workspace", into: app.searchFields.firstMatch, in: app)
        let workspace = app.textFields["provider.location"]
        open(app.buttons["provider.Alibaba Qwen Workspace"], expecting: workspace)
        let key = app.secureTextFields["provider.key"]
        waitFor(key)
        XCTAssertFalse(key.isEnabled)
        let region = element("provider.region", in: app)
        let tokyo = app.buttons["Tokyo"].firstMatch
        open(region, expecting: tokyo)
        tokyo.tap()
        XCTAssertTrue(tokyo.waitForNonExistence(timeout: 10))
        type("llm-example", into: workspace, in: app)
        let endpoint = element("provider.endpoint", in: app)
        waitFor(endpoint)
        XCTAssertEqual(endpoint.value as? String, "llm-example.ap-northeast-1.maas.aliyuncs.com")
        capture("Dedicated workspace region")
        XCTAssertTrue(key.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        type("sample", into: key, in: app)
        XCTAssertTrue(region.wait(for: \.isEnabled, toEqual: false, timeout: 10))
        XCTAssertFalse(workspace.isEnabled)
        XCTAssertFalse(app.buttons["provider.save"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["provider.test"].isEnabled)
    }

    @MainActor func testWorkersAIPinsTheAccountBeforeEnablingCredentials() {
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.providers"])
        open(app.buttons["models.providers"], expecting: app.searchFields.firstMatch)
        type("Workers AI", into: app.searchFields.firstMatch, in: app)
        let account = app.textFields["provider.location"]
        open(app.buttons["provider.Cloudflare Workers AI"], expecting: account)
        let apiKey = app.secureTextFields["provider.key"]
        waitFor(apiKey)
        XCTAssertFalse(apiKey.isEnabled)
        XCTAssertFalse(app.buttons["provider.save"].firstMatch.isEnabled)
        type(String(repeating: "ab01", count: 8), into: account, in: app)
        XCTAssertTrue(apiKey.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let endpoint = element("provider.endpoint", in: app)
        waitFor(endpoint)
        XCTAssertEqual(endpoint.value as? String, "api.cloudflare.com")
        XCTAssertFalse(app.buttons["provider.browse"].exists)
        XCTAssertFalse(app.buttons["provider.save"].firstMatch.isEnabled)
        capture("Cloudflare account setup")
    }

    @MainActor func testPublicProviderCatalogOnPhoneWithoutSendingCredentials() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENBOT_LIVE_WEB"] == "1",
            "Opt in with TEST_RUNNER_OPENBOT_LIVE_WEB=1 to load the public catalog.")
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.providers"])
        open(app.buttons["models.providers"], expecting: app.buttons["provider.OpenRouter"])
        capture("Choose a hosted provider")
        let browse = app.buttons["provider.browse"]
        open(app.buttons["provider.OpenRouter"], expecting: browse)
        XCTAssertTrue(browse.isEnabled)
        XCTAssertFalse(app.buttons["provider.save"].firstMatch.isEnabled)
        let item = app.buttons["catalog.item"].firstMatch
        open(browse, expecting: item)
        let id = item.label
        XCTAssertFalse(id.isEmpty)
        capture("Public provider catalog")
        open(item, expecting: browse)
        XCTAssertEqual(element("provider.model", in: app).value as? String, id)
        XCTAssertFalse(app.buttons["provider.save"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["provider.test"].isEnabled)
    }

    @MainActor func testEmbeddedGPTSetupRequiresExplicitCredentials() {
        let app = launch()
        open(app.buttons["welcome.models"], expecting: app.buttons["models.gpt"])
        open(app.buttons["models.gpt"], expecting: app.buttons["gpt.signin"])
        XCTAssertFalse(app.buttons["gpt.save"].isEnabled)
        capture("Connect GPT")
        open(app.buttons["API key"], expecting: element("gpt.key", in: app))
        XCTAssertFalse(app.buttons["gpt.save"].isEnabled)
        XCTAssertFalse(app.buttons["Browse models"].isEnabled)
        capture("Direct API key")
        open(app.buttons["ChatGPT plan"], expecting: app.buttons["gpt.signin"])
        open(app.buttons["Close"], expecting: app.buttons["models.gpt"])
    }

    @MainActor func testDevicePermissionsAreListedWithoutRequestingAccess() {
        let app = launch()
        open(app.buttons["welcome.start"], expecting: app.buttons["chat.details"])
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        open(app.buttons["home.settings"], expecting: app.buttons["settings.connected"])
        open(app.buttons["settings.connected"], expecting: app.buttons["device.Calendar"])
        waitFor(app.buttons["device.Contacts"])
        waitFor(app.buttons["device.Reminders"])
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture("Connected apps")
    }

    #if targetEnvironment(simulator)
        @MainActor func testCalendarOpeningsWaitForTheSystemEventEditor() throws {
            try XCTSkipUnless(
                ProcessInfo.processInfo.environment["OPENBOT_CALENDAR"] == "1",
                "Requires an isolated simulator with Calendar test access.")
            let app = launch(["--chat-preview", "--meeting-check"])
            let first = app.buttons["meeting.option.0"]
            open(app.buttons["chat.send"], expecting: first)
            waitFor(app.buttons["meeting.option.2"])
            XCTAssertFalse(app.staticTexts["Ready on device"].exists)
            capture("Calendar openings")
            open(first, expecting: app.navigationBars["New Event"])
            capture("Review opening")
            open(app.buttons["Cancel"].firstMatch, expecting: first)
            XCTAssertTrue(app.navigationBars["New Event"].waitForNonExistence(timeout: 15))
            waitFor(first)
            XCTAssertFalse(app.staticTexts["Added the event to Calendar."].exists)
        }

        @MainActor func testSimulatorStoreRoundTripAndSelectedPhoneDetails() throws {
            try XCTSkipUnless(
                ProcessInfo.processInfo.environment["OPENBOT_CALENDAR"] == "1",
                "Requires an isolated simulator with Calendar and Reminders test access.")
            let app = launch(["--chat-preview", "--test-phone-store"])
            let data = app.buttons["phone.draftData"]
            XCTAssertTrue(
                data.waitForExistence(timeout: 90),
                "The local event and reminder lifecycle must finish before a preview appears.")
            open(data, expecting: element("phone.details", in: app))
            let value = element("phone.details", in: app).value as? String ?? ""
            XCTAssertTrue(value.contains("Trail planning"))
            XCTAssertTrue(value.contains("Pack trail shoes"))
            XCTAssertTrue(value.contains("Robin"))
            XCTAssertFalse(value.contains("robin@example.org"), "Unselected contact fields must not be copied.")
            let save = app.buttons["phone.saveDetails"].firstMatch
            XCTAssertTrue(save.isEnabled)
            capture("iPhone selection")
            save.press(forDuration: 0.18)
            if !save.waitForNonExistence(timeout: 6), save.isHittable { save.tap() }
            XCTAssertTrue(element("phone.details", in: app).waitForNonExistence(timeout: 10))
            waitFor(data)
            open(app.buttons["chat.send"], expecting: app.buttons["phone.savedData"])
            message("Ready on device", in: app)
            XCTAssertFalse(data.exists)
        }
    #endif

    @MainActor private func previewBrowser(in app: XCUIApplication) {
        open(app.buttons["chat.plus"], expecting: app.buttons["chat.web"])
        open(app.buttons["chat.web"], expecting: app.buttons["web.open"])
    }

    @MainActor func testWebRequestCanBeCancelledWithoutAnAutomaticSend() {
        let app = launch()
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: prompt)
        type("Look up Jupiter", into: prompt, in: app)
        previewBrowser(in: app)
        XCTAssertEqual(element("web.address", in: app).value as? String, "Jupiter")
        XCTAssertFalse(app.buttons["web.capture"].exists)
        capture("Web search approval")
        open(app.buttons["Cancel"], expecting: app.buttons["chat.send"])
        XCTAssertEqual(prompt.value as? String, "Look up Jupiter")
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testLocationReviewDoesNotRequestPermissionOnOpen() {
        let app = launch()
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: prompt)
        type("Where am I?", into: prompt, in: app)
        open(app.buttons["chat.send"], expecting: app.buttons["location.read"])
        XCTAssertFalse(app.buttons["location.add"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture("Location review")
        open(app.buttons["Cancel"], expecting: app.buttons["Close"])
        open(app.buttons["Close"], expecting: app.buttons["chat.send"])
        XCTAssertEqual(prompt.value as? String, "Where am I?")
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testTimerRequiresReviewAndSurvivesCancellation() {
        let app = launch()
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: prompt)
        type("Set a timer for 90 seconds", into: prompt, in: app)
        open(app.buttons["chat.send"], expecting: app.buttons["clock.review"])
        open(app.buttons["clock.review"], expecting: app.buttons["clock.start"].firstMatch)
        XCTAssertEqual(app.buttons["clock.start"].firstMatch.label, "Start a timer for 1:30")
        capture("Confirm timer")
        app.alerts.buttons["Keep editing"].firstMatch.press(forDuration: 0.18)
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertFalse(element("clock.saved", in: app).exists)
        open(app.buttons["Done"], expecting: app.buttons["Close"])
        open(app.buttons["Close"], expecting: app.buttons["chat.send"])
        XCTAssertEqual(prompt.value as? String, "Set a timer for 90 seconds")
    }

    #if targetEnvironment(simulator)
        @MainActor private func homeRequest(_ text: String) -> XCUIApplication {
            let app = launch(["--test-home"])
            let prompt = element("chat.prompt", in: app)
            open(app.buttons["welcome.start"], expecting: prompt)
            type(text, into: prompt, in: app)
            open(app.buttons["chat.send"], expecting: app.buttons["homeKit.connect"])
            capture("Connect Apple Home")
            XCTAssertFalse(element("homeKit.receipt", in: app).exists)
            return app
        }

        @MainActor func testAppleHomeControlNeedsExplicitConfirmationAndKeepsAPrivateReceipt() {
            let app = homeRequest("Turn on the study lamp")
            let item = element("homeKit.item.Reading lamp", in: app)
            open(app.buttons["homeKit.connect"], expecting: item)
            XCTAssertFalse(element("homeKit.item.Front door", in: app).exists)
            capture("Apple Home filter")
            let turnOn = app.buttons["homeKit.set.On"]
            open(item, expecting: turnOn)
            let confirm = app.alerts.buttons["Confirm change"].firstMatch
            open(turnOn, expecting: confirm)
            capture("Review accessory change")
            app.alerts.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 12))
            XCTAssertFalse(element("homeKit.receipt", in: app).exists)
            open(turnOn, expecting: confirm)
            confirm.tap()
            waitFor(element("homeKit.receipt", in: app))
            waitFor(app.buttons["homeKit.set.Off"])
            XCTAssertFalse(turnOn.exists)
            capture("Updated Apple Home accessory")
            open(
                app.navigationBars["Reading lamp"].buttons["BackButton"].firstMatch,
                expecting: app.buttons["homeKit.done"])
            dismissSheet(app.buttons["homeKit.done"], returningTo: app.buttons["Close"])
            waitFor(element("phone.receipt", in: app))
            dismissSheet(app.buttons["Close"], returningTo: element("chat.prompt", in: app))
            message("Reading lamp is on.", in: app)
            XCTAssertFalse(app.buttons["chat.send"].exists)
            XCTAssertNotEqual(element("chat.prompt", in: app).value as? String, "Turn on the study lamp")
            capture("Private Apple Home receipt")
            XCTAssertFalse(element("message.bot", in: app).exists)
        }

        @MainActor func testSecurityAccessoryRequiresDeviceAuthenticationAndLeavesDraftAlone() {
            let request = "Unlock the front door"
            let app = homeRequest(request)
            let item = element("homeKit.item.Front door", in: app)
            open(app.buttons["homeKit.connect"], expecting: item)
            open(item, expecting: app.buttons["homeKit.set.Unlocked"])
            let confirm = app.alerts.buttons["Authenticate and change"].firstMatch
            open(app.buttons["homeKit.set.Unlocked"], expecting: confirm)
            capture("Security confirmation")
            // The fixture never prompts the OS or approves authentication.
            confirm.tap()
            waitFor(element("homeKit.issue", in: app))
            XCTAssertFalse(element("homeKit.receipt", in: app).exists)
            open(app.buttons["homeKit.refresh"], expecting: app.buttons["homeKit.set.Unlocked"])
            open(
                app.navigationBars["Front door"].buttons["BackButton"].firstMatch,
                expecting: app.buttons["homeKit.done"])
            dismissSheet(app.buttons["homeKit.done"], returningTo: app.buttons["Close"])
            dismissSheet(app.buttons["Close"], returningTo: app.buttons["chat.send"])
            XCTAssertEqual(element("chat.prompt", in: app).value as? String, request)
            XCTAssertFalse(element("message.user", in: app).exists)
        }

        @MainActor func testSystemTimerCanPauseResumeAndCancel() throws {
            try XCTSkipUnless(
                ProcessInfo.processInfo.environment["OPENBOT_ALARM"] == "1",
                "Only run with TEST_RUNNER_OPENBOT_ALARM=1 on an isolated Simulator.")
            let app = launch()
            let prompt = element("chat.prompt", in: app)
            open(app.buttons["welcome.start"], expecting: prompt)
            type("/timer 45m", into: prompt, in: app)
            open(app.buttons["chat.send"], expecting: app.buttons["clock.review"])
            let start = app.buttons["clock.start"].firstMatch
            open(app.buttons["clock.review"], expecting: start)
            XCTAssertEqual(start.label, "Start a timer for 45:00")
            start.press(forDuration: 0.18)
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let promptAlert = system.alerts.firstMatch
            if promptAlert.waitForExistence(timeout: 12) {
                // On a busy simulator SpringBoard can expose the new alert
                // before its first tap is effective. Only act on this app's
                // timer question, and verify that it actually disappeared.
                for _ in 0..<2 {
                    let alarm = promptAlert.staticTexts.matching(
                        NSPredicate(format: "label CONTAINS[c] 'alarm' AND label CONTAINS[c] 'Open Bot'"))
                    guard alarm.firstMatch.exists else {
                        XCTFail("Expected the Open Bot alarm permission prompt.")
                        return
                    }
                    let allow = promptAlert.buttons["Allow"]
                    XCTAssertTrue(allow.wait(for: \.isHittable, toEqual: true, timeout: 8))
                    allow.press(forDuration: 0.2)
                    if promptAlert.waitForNonExistence(timeout: 5) { break }
                }
                XCTAssertTrue(promptAlert.waitForNonExistence(timeout: 5))
            }
            waitFor(element("clock.saved", in: app))
            waitFor(app.buttons["Pause"])
            capture("Active timer")
            open(app.buttons["Pause"], expecting: app.buttons["Resume"])
            open(app.buttons["Resume"], expecting: app.buttons["Pause"])
            let cancel = app.buttons["clock.confirmCancel"].firstMatch
            open(app.buttons["clock.cancel"], expecting: cancel)
            cancel.press(forDuration: 0.18)
            XCTAssertTrue(app.buttons["clock.cancel"].waitForNonExistence(timeout: 15))
        }
    #endif

    @MainActor func testChooseOneLiveTableRowAndAttachOnlyThatRow() throws {
        let app = try browserTask("Read www.w3.org/WAI/tutorials/tables/one-header/", preview: true)
        let capturePage = app.buttons["web.capture"]
        open(app.buttons["web.open"], expecting: capturePage)
        XCTAssertTrue(capturePage.wait(for: \.isEnabled, toEqual: true, timeout: 60))
        let table = element("web.table.0", in: app)
        open(capturePage, expecting: table)
        let row = element("web.table.row.1", in: app)
        open(table, expecting: row)
        let use = app.buttons.matching(identifier: "web.table.use").firstMatch
        let csv = app.buttons.matching(identifier: "web.table.csv").firstMatch
        waitFor(use)
        waitFor(csv)
        XCTAssertTrue(
            use.wait(for: \.isEnabled, toEqual: false, timeout: 5), app.navigationBars.debugDescription)
        XCTAssertTrue(csv.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        XCTAssertTrue(row.label.contains("West Wing"))
        row.tap()
        XCTAssertTrue(use.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(csv.isEnabled)
        capture("Browser table rows")
        open(use, expecting: app.buttons["web.attach"])
        let field = element("web.excerpt", in: app)
        waitFor(field)
        let text = field.value as? String ?? ""
        XCTAssertTrue(text.contains("Venue = West Wing"))
        XCTAssertFalse(text.contains("Main Hall"))
        capture("Selected website row")
        open(app.buttons["web.attach"], expecting: app.buttons["web.draft.0"])
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testBrowserTabsAndOfflinePageReturnToDraftWithoutSending() throws {
        let app = try browserTask("Summarize https://example.org", preview: true)
        let use = app.buttons["web.capture"]
        open(app.buttons["web.open"], expecting: use)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: use)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 60), .completed)
        let settings = app.buttons["web.settings"]
        let save = app.buttons["web.saveOffline"]
        open(settings, expecting: save)
        open(save, expecting: element("web.offline.saved", in: app))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let tabs = app.buttons["web.tabs"]
        let add = app.buttons["web.tab.add"]
        open(tabs, expecting: add)
        waitFor(app.buttons["web.offline"])
        open(add, expecting: app.buttons["web.open"])
        XCTAssertFalse(use.exists)
        open(tabs, expecting: add)
        XCTAssertEqual(app.buttons.matching(identifier: "web.tab").count, 2)
        XCTAssertTrue(app.buttons.matching(identifier: "web.tab").firstMatch.label.contains("New tab"))
        capture("Browser tabs and saved text")
        open(app.buttons.matching(identifier: "web.tab").element(boundBy: 1), expecting: use)
        XCTAssertTrue(use.isEnabled)
        open(tabs, expecting: add)
        open(app.buttons["Close example.org"], expecting: add)
        XCTAssertEqual(app.buttons.matching(identifier: "web.tab").count, 1)
        open(app.buttons["web.offline"], expecting: app.buttons["web.attach"])
        let text = element("web.excerpt", in: app).value as? String ?? ""
        XCTAssertTrue(text.localizedCaseInsensitiveContains("documentation"))
        open(app.buttons["web.attach"], expecting: app.buttons["web.draft.0"])
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testCaptureRealWebsiteAndKeepSourceOffline() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENBOT_LIVE_WEB"] == "1",
            "Opt in with TEST_RUNNER_OPENBOT_LIVE_WEB=1 when a network is available.")
        let app = launch()
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: prompt)
        type("Summarize https://example.org", into: prompt, in: app)
        previewBrowser(in: app)
        open(app.buttons["web.open"], expecting: app.buttons["web.capture"])
        let use = app.buttons["web.capture"]
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: use)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 60), .completed)
        capture("Private web page")
        open(use, expecting: app.buttons["web.attach"])
        let text = element("web.excerpt", in: app).value as? String ?? ""
        XCTAssertTrue(text.lowercased().contains("documentation"))
        capture("Web excerpt")
        open(app.buttons["web.attach"], expecting: app.buttons["web.draft.0"])
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
        open(app.buttons["chat.send"], expecting: app.buttons["web.saved.0"])
        message("Ready on device", in: app)
        capture("Source in chat")
        open(app.buttons["web.saved.0"], expecting: app.navigationBars["Saved source"])
        let excerpt = element("web.saved.excerpt", in: app)
        waitFor(excerpt)
        XCTAssertTrue(excerpt.label.localizedCaseInsensitiveContains("documentation"))
    }

    @MainActor private func browserTask(_ question: String, arguments: [String] = [], preview: Bool = false)
        throws -> XCUIApplication
    {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENBOT_LIVE_WEB"] == "1",
            "Opt in with TEST_RUNNER_OPENBOT_LIVE_WEB=1 when a network is available.")
        let app = launch(arguments)
        let field = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: field)
        type(question, into: field, in: app)
        if preview { previewBrowser(in: app) } else { startBrowserTask(in: app) }
        return app
    }

    @MainActor func testOnPageMovesIgnoreFormsChallengesDuplicateHeadingsAndReloads() {
        let app = launch(["--test-page-moves"])
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Page actions verified"].exists, app.alerts.firstMatch.debugDescription)
    }

    @MainActor private func openTrailRequest(_ question: String, submit: Bool = false) -> XCUIApplication {
        let app = launch(["--test-page-sample"])
        let field = element("chat.prompt", in: app)
        open(app.buttons["welcome.start"], expecting: field)
        type(question, into: field, in: app)
        if submit { startBrowserTask(in: app) } else { previewBrowser(in: app) }
        return app
    }

    @MainActor func testOfflineSaveKeepsTabsAvailableWithoutAnAlert() {
        let app = openTrailRequest("Read example.org/cedar-trail")
        open(app.buttons["web.open"], expecting: app.buttons["web.controls"])
        let save = app.buttons["web.saveOffline"]
        open(app.buttons["web.settings"], expecting: save)
        save.tap()
        waitFor(element("web.offline.saved", in: app))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        open(app.buttons["web.tabs"], expecting: app.buttons["web.offline"])
        XCTAssertFalse(element("message.user", in: app).exists)
    }

    @MainActor func testDraftFillsBlankFieldInOneTapWithoutSubmittingOrChangingChat() {
        let app = openTrailRequest("Read example.org/cedar-trail")
        let controls = app.buttons["web.controls"]
        open(app.buttons["web.open"], expecting: controls)
        let field = app.buttons["web.writer.field"]
        open(controls, expecting: field)
        XCTAssertEqual(app.buttons.matching(identifier: "web.writer.field").count, 1)
        let goal = element("web.writer.goal", in: app)
        open(field, expecting: goal)
        let fill = app.buttons["web.writer.fill"]
        waitFor(fill)
        XCTAssertFalse(fill.isEnabled)
        type("Ask about parking", into: goal, in: app)
        app.buttons["web.writer.generate"].press(forDuration: 0.17)
        XCTAssertTrue(fill.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        XCTAssertEqual(
            element("web.writer.text", in: app).value as? String, "Is there parking by the east gate?")
        XCTAssertTrue(fill.wait(for: \.isHittable, toEqual: true, timeout: 20))
        fill.tap()
        XCTAssertTrue(fill.waitForNonExistence(timeout: 18))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(controls.wait(for: \.isHittable, toEqual: true, timeout: 20))
        XCTAssertFalse(app.buttons["web.writer.generate"].exists)
        capture("Local text in test website")
        open(controls, expecting: app.buttons["web.expand.0"])
        XCTAssertFalse(field.exists)
        XCTAssertFalse(element("message.user", in: app).exists)
    }

    @MainActor func testChooseTwoLiveTabsAndReturnOnlyTheirReviewedExcerptsToMyDraft() {
        let question = "Read example.org/cedar-trail"
        let app = openTrailRequest(question)
        let visit = app.buttons["web.open"]
        let controls = app.buttons["web.controls"]
        open(visit, expecting: controls)
        let tabs = app.buttons["web.tabs"]
        let add = app.buttons["web.tab.add"]
        open(tabs, expecting: add)
        open(add, expecting: visit)
        type("example.net/birch-hill", into: element("web.address", in: app), in: app)
        open(visit, expecting: controls)
        let compare = app.buttons["web.tabs.compare"]
        open(tabs, expecting: compare)
        let choices = app.buttons.matching(identifier: "web.compare.choice")
        let preview = app.buttons["web.compare.preview"]
        open(compare, expecting: preview)
        XCTAssertEqual(choices.count, 2)
        XCTAssertFalse(preview.isEnabled)
        choices.element(boundBy: 1).press(forDuration: 0.18)
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let attach = app.buttons["web.compare.add"]
        open(preview, expecting: attach)
        let quotes = app.textViews.matching(identifier: "web.compare.excerpt")
        XCTAssertEqual(quotes.count, 2)
        let first = quotes.firstMatch.value as? String ?? ""
        XCTAssertTrue(first.contains("Birch Hill"))
        XCTAssertFalse(first.contains("exclude private input"))
        capture("Review two open tabs")
        open(attach, expecting: app.buttons["web.draft.1"])
        waitFor(app.buttons["web.draft.0"])
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, question)
        XCTAssertFalse(element("message.user", in: app).exists)
        capture("Two tabs back in chat")
    }

    @MainActor func testSubmittedLocalResearchWithSavedWebsiteDataAnswersWithoutSecondSend() {
        let app = openTrailRequest("Summarize example.org/cedar-trail")
        let persist = app.switches["web.persist"].firstMatch
        waitFor(persist)
        setSwitch(persist, to: "1")
        dismissSheet(app.navigationBars.buttons["Cancel"].firstMatch, returningTo: app.buttons["chat.send"])
        startBrowserTask(in: app)
        let source = app.buttons["web.saved.0"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["web.draft.0"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        open(source, expecting: app.navigationBars["Saved source"])
        XCTAssertEqual(element("web.saved.url", in: app).label, "https://example.org/cedar-trail")
    }

    @MainActor func testSavedTabsReopenOnDemandAndKeepTheUnsentDraft() {
        let question = "Read example.org/cedar-trail"
        let app = openTrailRequest(question)
        let persist = app.switches["web.persist"].firstMatch
        waitFor(persist)
        setSwitch(persist, to: "1")
        let controls = app.buttons["web.controls"]
        open(app.buttons["web.open"], expecting: controls)
        let save = app.buttons["web.tabs.save"]
        open(app.buttons["web.tabs"], expecting: save)
        open(save, expecting: app.buttons["web.tabs.forget"])
        waitFor(element("web.tabs.address", in: app))
        capture("Saved browser tabs")
        let closeTabs = app.buttons["web.tabs.done"]
        dismissSheet(closeTabs, returningTo: controls)
        let send = app.buttons["chat.send"]
        dismissSheet(app.navigationBars.buttons["Cancel"].firstMatch, returningTo: send)
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, question)
        let saved = app.buttons["web.savedTabs"]
        previewBrowser(in: app)
        waitFor(saved)
        XCTAssertFalse(controls.exists)
        let restore = app.buttons["web.tabs.restore"]
        open(saved, expecting: restore)
        capture("Reopen selected tabs")
        dismissSheet(restore, returningTo: controls)
        open(controls, expecting: app.buttons["web.expand.0"])
        XCTAssertTrue(app.buttons["web.expand.0"].label.contains("Visitor hours"))
        XCTAssertFalse(element("message.user", in: app).exists)
    }

    @MainActor func testMinimizeAndRestoreBrowserKeepsTheLivePageAndTheDraft() {
        let question = "Read example.org/cedar-trail"
        let app = openTrailRequest(question)
        let controls = app.buttons["web.controls"]
        open(app.buttons["web.open"], expecting: controls)
        let collapse = app.buttons["web.minimize"]
        open(collapse, expecting: app.buttons["web.expandBrowser"])
        let expanded = app.buttons["web.expandBrowser"]
        XCTAssertTrue(expanded.label.contains("example.org"))
        let preview = element("web.chat.draft", in: app)
        waitFor(preview)
        XCTAssertEqual(preview.label, question)
        XCTAssertTrue(element("web.chat.session", in: app).label.contains("example.org"))
        XCTAssertFalse(element("message.user", in: app).exists)
        capture("Browser above chat")
        open(expanded, expecting: controls)
        open(controls, expecting: app.buttons["web.expand.0"])
        XCTAssertTrue(app.buttons["web.expand.0"].label.contains("Visitor hours"))
        dismissSheet(app.buttons["web.controls.close"], returningTo: collapse)
        open(collapse, expecting: app.buttons["web.shelf.close"])
        let prompt = element("chat.prompt", in: app)
        open(app.buttons["web.shelf.close"], expecting: prompt)
        XCTAssertEqual(prompt.value as? String, question)
        XCTAssertFalse(app.buttons["web.draft.0"].exists)
    }

    @MainActor func testBrowserReturnsAnExactTotalWithoutInvokingTheChatModel() {
        let app = openTrailRequest("What is the total Fee on example.org/cedar-trail?", submit: true)
        XCTAssertTrue(app.buttons["web.saved.0"].waitForExistence(timeout: 90))
        let answer = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "message.bot", "$10")
        ).firstMatch
        waitFor(answer)
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
        capture("Local total with source")
    }

    @MainActor func testLocalWebAnalyticsRespectSelectionAndAttachOnlyASummary() {
        let app = openTrailRequest("Read example.org/cedar-trail")
        open(app.buttons["web.open"], expecting: app.buttons["web.controls"])
        let table = element("web.table.0", in: app)
        open(app.buttons["web.capture"], expecting: table)
        let analyze = app.buttons["web.table.analyze"]
        open(table, expecting: analyze)
        open(analyze, expecting: app.buttons["web.metric.use"])
        waitFor(element("web.metric.total", in: app))
        capture("Local table calculations")
        dismissSheet(app.buttons["web.metric.cancel"], returningTo: analyze)
        let first = element("web.table.row.0", in: app)
        waitFor(first)
        first.tap()
        let second = element("web.table.row.1", in: app)
        waitFor(second)
        second.tap()
        open(analyze, expecting: app.buttons["web.metric.use"])
        capture("Selected rows and chart")
        open(app.buttons["web.metric.use"], expecting: app.buttons["web.attach"])
        let field = element("web.excerpt", in: app)
        waitFor(field)
        let contents = field.value as? String ?? ""
        XCTAssertTrue(contents.contains("7.6 mi"))
        XCTAssertTrue(contents.contains("3.8 mi"))
        XCTAssertTrue(contents.contains("2 numeric values from 2 of 4 captured rows"))
        XCTAssertFalse(contents.contains("Creek"))
        open(app.buttons["web.attach"], expecting: app.buttons["web.draft.0"])
        XCTAssertFalse(app.buttons["web.saved.0"].exists)
    }

    @MainActor func testTapLinkThenExpandOnDestinationWithoutAnotherPrompt() {
        let app = openTrailRequest(
            "Open example.net/birch-hill and tap Cedar trail, then expand Visitor hours.", submit: true)
        let destination = app.buttons["web.saved.1"].firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 90))
        open(destination, expecting: app.navigationBars["Saved source"])
        let quote = element("web.saved.excerpt", in: app)
        waitFor(quote)
        XCTAssertEqual(element("web.saved.url", in: app).label, "https://example.org/cedar-trail")
        XCTAssertTrue(quote.label.contains("7:30 am"))
        XCTAssertFalse(quote.label.contains("southern steps"))
        XCTAssertFalse(quote.label.contains("exclude private input"))
    }

    @MainActor func testBotOpensOnlyTheRequestedSectionAndQuotesItsAnswer() {
        let app = openTrailRequest("Open example.org/cedar-trail and expand Visitor hours", submit: true)
        let source = app.buttons["web.saved.0"]
        XCTAssertTrue(source.waitForExistence(timeout: 90))
        open(source, expecting: app.navigationBars["Saved source"])
        let quote = element("web.saved.excerpt", in: app)
        waitFor(quote)
        XCTAssertTrue(quote.label.contains("7:30 am"))
        XCTAssertFalse(quote.label.contains("southern steps"))
        XCTAssertFalse(quote.label.contains("Private form field"))
        capture("Expanded page source")
    }

    @MainActor func testAskingInsideBrowserKeepsMyInitialDraftAndStaysOnThisPage() {
        let question = "Read example.org/cedar-trail"
        let app = openTrailRequest(question)
        let controls = app.buttons["web.controls"]
        open(app.buttons["web.open"], expecting: controls)
        let field = element("web.ask.text", in: app)
        open(controls, expecting: field)
        let choice = app.buttons["web.expand.0"]
        waitFor(choice)
        XCTAssertTrue(choice.label.contains("Visitor hours"))
        capture("Page controls")
        dismissSheet(choice, returningTo: controls)
        XCTAssertTrue(controls.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        capture("Expanded visiting hours")
        open(controls, expecting: field)
        type("Find on page 7:30 am", into: field, in: app)
        open(app.buttons["web.ask.read"], expecting: app.buttons["web.draft.0"])
        let prompt = element("chat.prompt", in: app)
        XCTAssertEqual(prompt.value as? String, question)
        XCTAssertFalse(app.buttons["web.saved.0"].exists)
        capture("Excerpt in original draft")
    }

    @MainActor func testBrowserReadsResultRowsAndExcludesFormData() {
        let app = launch(["--test-web-result-forms"])
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Search results verified"].exists, app.alerts.firstMatch.debugDescription)
    }

    @MainActor func testBotUsesActualWebsiteSearchForm() throws {
        let app = try browserTask("Search www.python.org for asyncio")
        let card = app.buttons["web.saved.0"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 120))
        message("Ready on device", in: app)
        open(card, expecting: app.navigationBars["Saved source"])
        let result = element("web.saved.excerpt", in: app)
        waitFor(result)
        XCTAssertEqual(element("web.saved.url", in: app).label, "https://www.python.org/search/")
        XCTAssertTrue(result.label.localizedCaseInsensitiveContains("Results"))
        XCTAssertGreaterThan(result.label.count, 120, "A page heading alone is not a list of results.")
        capture("Website search result")
        open(app.buttons["web.saved.browse"], expecting: app.buttons["web.open"])
        XCTAssertTrue(app.buttons["web.open"].label.contains("python.org"))
        XCTAssertFalse(app.buttons["web.capture"].exists)
    }

    @MainActor func testArticleThumbnailsAppearWithTheirCitationsAndCanBeDisabled() {
        let app = launch(["--chat-preview", "--test-article-cards"])
        let first = app.buttons["web.saved.0"].firstMatch
        let second = app.buttons["web.saved.1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 80))
        waitFor(second)
        XCTAssertTrue(first.label.contains("Birch Loop"))
        XCTAssertTrue(second.label.contains("Ridge Trail"))
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 15))
        capture("Website comparison cards")
        open(second, expecting: element("web.saved.excerpt", in: app))
        XCTAssertTrue(element("web.saved.excerpt", in: app).label.contains("steep climb"))
        capture("Saved website preview")
        dismissSheet(app.buttons["Done"], returningTo: first)
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        open(app.buttons["home.settings"], expecting: app.buttons["settings.browser"])
        let previews = app.switches["browser.previews"].firstMatch
        open(app.buttons["settings.browser"], expecting: previews)
        setSwitch(previews, to: "0")
        capture("Browser privacy")
    }

    @MainActor func testSharedBrowserHasAnIndependentSessionAndReturnsToPersonalData() {
        let app = launch(["--chat-preview", "--test-shared-browser"])
        let selected = app.switches["web.useShared"].firstMatch
        let prefs = app.buttons["web.settings"]
        let manage = app.buttons["web.siteData"]
        let personal = app.buttons["Remove example.net"]
        let shared = app.buttons["Remove example.org"]
        previewBrowser(in: app)
        waitFor(selected)
        XCTAssertEqual(selected.value as? String, "0")
        open(prefs, expecting: manage)
        open(manage, expecting: personal)
        XCTAssertFalse(shared.exists)
        dismissSheet(app.buttons["web.data.done"], returningTo: prefs)
        setSwitch(selected, to: "1")
        capture("Shared browser enabled")
        open(prefs, expecting: manage)
        open(manage, expecting: shared)
        XCTAssertFalse(personal.exists)
        capture("Shared website data")
        open(shared, expecting: app.buttons["Remove website data"])
        open(app.buttons["Remove website data"], expecting: element("web.noData", in: app))
        dismissSheet(app.buttons["web.data.done"], returningTo: prefs)
        setSwitch(selected, to: "0")
        open(prefs, expecting: manage)
        open(manage, expecting: personal)
        XCTAssertFalse(shared.exists)
    }

    @MainActor func testSavedWebsiteDataSeparatedClearedAndReopened() {
        let app = launch(["--chat-preview", "--test-web-stores"])
        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 90))
        previewBrowser(in: app)
        waitFor(app.buttons["web.settings"])
        let manage = app.buttons["web.siteData"]
        open(app.buttons["web.settings"], expecting: manage)
        let first = app.buttons["Remove example.org"]
        let other = app.buttons["Remove example.net"]
        open(manage, expecting: first)
        waitFor(other)
        capture("Website data")
        open(first, expecting: app.buttons["Remove website data"])
        app.buttons["Remove website data"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 30))
        waitFor(other)
        dismissSheet(app.buttons["web.data.done"], returningTo: app.buttons["web.settings"])
        open(app.buttons["web.settings"], expecting: manage)
        open(manage, expecting: other)
        XCTAssertFalse(first.exists)
        open(other, expecting: app.buttons["Remove website data"])
        open(app.buttons["Remove website data"], expecting: element("web.noData", in: app))
        capture("Cleared site data")
    }

    @MainActor func testReadExplicitSmallPDFInWebKitAndAttachTextWithCitation() throws {
        let app = try browserTask(
            "Summarize https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf", preview: true)
        let first = element("web.pdf.0", in: app)
        open(app.buttons["web.open"], expecting: first)
        XCTAssertTrue(first.label.localizedCaseInsensitiveContains("Dummy PDF"))
        capture("Document from the browser")
        open(app.buttons["web.capture"], expecting: app.buttons["web.attach"])
        let text = element("web.excerpt", in: app).value as? String ?? ""
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Dummy PDF"))
        open(app.buttons["web.attach"], expecting: app.buttons["web.draft.0"])
        open(app.buttons["chat.send"], expecting: app.buttons["web.saved.0"])
        open(app.buttons["web.saved.0"], expecting: app.navigationBars["Saved source"])
        XCTAssertTrue(element("web.saved.url", in: app).label.hasSuffix("/dummy.pdf"))
    }

    @MainActor func testCompareTwoReviewedWebsitesWithoutFollowingUnrelatedLinks() throws {
        let app = try browserTask("Compare https://example.org and https://example.net")
        let second = app.buttons["web.saved.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 100))
        waitFor(app.buttons["web.saved.0"])
        message("Ready on device", in: app)
        XCTAssertFalse(app.buttons["web.saved.2"].exists)
        capture("Two sites compared")
        open(second, expecting: app.navigationBars["Saved source"])
        XCTAssertEqual(URL(string: element("web.saved.url", in: app).label)?.host, "example.net")
    }

    @MainActor func testBotReadsRealLinksAndCitesBothPages() throws {
        let app = try browserTask("Read https://example.org and follow the first link")
        XCTAssertTrue(app.buttons["web.saved.1"].waitForExistence(timeout: 100))
        waitFor(app.buttons["web.saved.0"])
        message("Ready on device", in: app)
        capture("Two sources read by bot")
        open(app.buttons["web.saved.1"], expecting: app.navigationBars["Saved source"])
        let citation = element("web.saved.url", in: app)
        waitFor(citation)
        let host = URL(string: citation.label)?.host
        XCTAssertTrue(host == "iana.org" || host == "www.iana.org")
        XCTAssertTrue(element("web.saved.excerpt", in: app).label.localizedCaseInsensitiveContains("domain"))
        capture("Real link destination")
    }

    @MainActor func testHandBackBrowserAfterReadingRealPage() throws {
        let app = try browserTask("Read https://example.org and pause here")
        verifyBrowserHandback(in: app)
    }

    @MainActor func testLocalBrowserHandbackReturnsSourcesWithoutSending() {
        let app = openTrailRequest("Read https://example.net/birch-hill and pause here", submit: true)
        verifyBrowserHandback(in: app)
        XCTAssertFalse(element("message.user", in: app).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor private func verifyBrowserHandback(in app: XCUIApplication) {
        waitFor(app.buttons["web.takeover"])
        waitFor(app.staticTexts["Checking links on this iPhone"])
        capture("Bot checking links")
        open(app.buttons["web.takeover"], expecting: app.buttons["web.resume"])
        waitFor(app.buttons["web.useSources"])
        capture("Taking over")
        open(app.buttons["web.resume"], expecting: app.buttons["web.takeover"])
        waitFor(app.staticTexts["Checking links on this iPhone"])
        open(app.buttons["web.takeover"], expecting: app.buttons["web.useSources"])
        open(app.buttons["web.useSources"], expecting: app.buttons["web.draft.0"])
        XCTAssertFalse(app.buttons["web.saved.0"].exists)
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testRealLocalTeamSendsWebsiteAnswerToOwner() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENBOT_LIVE_WEB"] == "1",
            "Opt in with TEST_RUNNER_OPENBOT_LIVE_WEB=1 to access a real page.")
        let app = launch(["--chat-preview", "--offline-check", "--offline-research"])
        startBrowserTask(in: app)
        let answer = app.buttons["bot.open.reply"]
        XCTAssertTrue(answer.waitForExistence(timeout: 200))
        XCTAssertTrue(app.buttons["Stop reply"].waitForNonExistence(timeout: 240))
        let grounded = app.descendants(matching: .any).matching(
            NSPredicate(
                format:
                    "identifier == %@ AND (label CONTAINS[c] 'example' OR label CONTAINS[c] 'document' OR label CONTAINS[c] 'domain')",
                "message.bot")
        )
        XCTAssertTrue(grounded.firstMatch.waitForExistence(timeout: 30))
        XCTAssertGreaterThanOrEqual(
            grounded.count, 2, "Both Robin and the final owner response should use the source.")
        XCTAssertGreaterThanOrEqual(
            app.descendants(matching: .any).matching(identifier: "message.bot").count, 2)
        capture("Real research handoff")
        if !answer.isHittable { app.swipeDown() }
        open(answer, expecting: app.buttons["Details for Robin"])
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Unsent field notes")
        waitFor(app.buttons["web.saved.0"].firstMatch)
    }

    @MainActor func testRealOnDeviceModelReadsLiveWebsite() throws {
        let app = try browserTask(
            "Summarize https://example.org in one sentence", arguments: ["--offline-check"])
        XCTAssertTrue(app.buttons["web.saved.0"].waitForExistence(timeout: 160))
        let response = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == %@ AND (label CONTAINS[c] 'example' OR label CONTAINS[c] 'document')",
                "message.bot")
        ).firstMatch
        XCTAssertTrue(
            response.waitForExistence(timeout: 120), "An offline model should answer using the fetched website."
        )
        XCTAssertTrue(app.buttons["Stop reply"].waitForNonExistence(timeout: 90))
        capture("Local model on live website")
    }

    @MainActor func testSaveReplyOpenLibraryAndAttachPageCopy() {
        let app = launch(["--chat-preview", "--reply-cards"])
        let response = element("message.bot", in: app)
        waitFor(response)
        response.press(forDuration: 1.1)
        open(app.buttons["message.savePage"], expecting: app.buttons["page.save"])
        open(app.buttons["page.save"], expecting: element("page.title", in: app))
        capture("Page reader")
        app.buttons["page.close"].tap()
        XCTAssertTrue(app.buttons["page.close"].waitForNonExistence(timeout: 15))
        waitFor(app.buttons["message.page"])
        open(app.buttons["chat.actions"], expecting: app.buttons["chat.library"])
        open(app.buttons["chat.library"], expecting: app.buttons["library.pages"])
        waitFor(app.buttons["library.links"])
        capture("Library")
        open(app.buttons["library.pages"], expecting: app.buttons["page.attach"])
        open(app.buttons["page.attach"], expecting: app.buttons["page.confirmAttach"])
        open(app.buttons["page.confirmAttach"], expecting: app.buttons["library.new"])
        XCTAssertTrue(app.buttons["page.attach"].waitForNonExistence(timeout: 10))
        dismissSheet(app.navigationBars["Library"].buttons["Done"], returningTo: app.buttons["chat.send"])
        XCTAssertFalse(app.buttons["library.new"].exists)
        XCTAssertFalse(app.staticTexts["Ready on device"].exists)
    }

    @MainActor func testAttachAndRemoveSavedPageFromMailCardWithoutSending() {
        let app = launch(["--chat-preview", "--mail-check", "--mail-files"])
        let edit = app.buttons["mail.edit"]
        open(app.buttons["chat.send"], expecting: edit)
        let add = app.buttons["mail.addFile"]
        let remove = app.buttons["mail.attachment.remove"]
        let choice = app.buttons["mail.file.choice"].firstMatch
        let badge = element("mail.attachment", in: app)
        open(edit, expecting: add)
        open(add, expecting: choice)
        XCTAssertTrue(choice.label.contains("Friday pricing"))
        open(choice, expecting: remove)
        capture("Selected Mail attachment")
        open(app.buttons["mail.save"], expecting: badge)
        XCTAssertTrue(badge.label.contains("Friday pricing.md"))
        capture("Mail card with a page")
        open(edit, expecting: remove)
        remove.press(forDuration: 0.18)
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10))
        dismissSheet(app.buttons["mail.save"], returningTo: edit)
        XCTAssertTrue(badge.waitForNonExistence(timeout: 10))
        waitFor(app.buttons["mail.review"])
    }

    @MainActor func testEditMailCardWithoutSending() {
        let app = launch(["--chat-preview", "--mail-check"])
        let edit = app.buttons["mail.edit"]
        open(app.buttons["chat.send"], expecting: edit)
        waitFor(app.buttons["mail.review"])
        capture("Email draft")
        let field = element("mail.subject", in: app)
        open(edit, expecting: field)
        XCTAssertEqual(element("mail.recipient", in: app).value as? String, "paul@example.org")
        XCTAssertEqual(field.value as? String, "Updated pricing")
        XCTAssertTrue((element("mail.body", in: app).value as? String ?? "").contains("Hi Paul"))
        capture("Edit email draft")
        open(app.buttons["mail.save"], expecting: app.staticTexts["Saved on iPhone"])
        waitFor(app.buttons["mail.review"])
        let keep = app.alerts.buttons["Keep draft"]
        open(app.buttons["mail.discard"], expecting: keep)
        dismissSheet(keep, returningTo: app.buttons["mail.review"])
        waitFor(app.staticTexts["Saved on iPhone"])
        let confirm = app.alerts.buttons["Discard draft"].firstMatch
        open(app.buttons["mail.discard"], expecting: confirm)
        capture("Confirm draft removal")
        dismissSheet(confirm, returningTo: element("message.bot", in: app))
        XCTAssertTrue(app.buttons["mail.review"].waitForNonExistence(timeout: 20))
        waitFor(element("message.bot", in: app))
    }

    @MainActor private func setSwitch(_ control: XCUIElement, to value: String) {
        for _ in 0..<2 {
            if control.value as? String == value { return }
            // SwiftUI can expose both the full row and its nested switch.
            // Address the thumb, regardless of which accessibility frame wins.
            let x: CGFloat = control.frame.width > 100 ? 0.92 : 0.5
            control.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).press(forDuration: 0.15)
            let state = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", value), object: control)
            if XCTWaiter.wait(for: [state], timeout: 10) == .completed { return }
        }
        XCTAssertEqual(control.value as? String, value)
    }

    @MainActor func testRoutineRunsWithHistoryWithoutReplacingChatDraft() {
        let app = launch(["--chat-preview", "--routine-check"])
        open(app.buttons["chat.actions"], expecting: app.buttons["chat.routines"])
        open(app.buttons["chat.routines"], expecting: app.buttons["routine.item"])
        open(app.buttons["routine.item"], expecting: app.buttons["routine.run"])
        let active = app.switches["routine.active"].firstMatch
        waitFor(active)
        XCTAssertEqual(active.value as? String, "0")
        setSwitch(active, to: "1")
        waitFor(element("routine.next", in: app))
        let history = app.buttons["routine.history"].firstMatch
        open(app.buttons["routine.run"], expecting: history)
        XCTAssertTrue(history.label.contains("Completed"))
        capture("Routine overview")
        open(history, expecting: app.navigationBars["Run details"])
        capture("Routine result")
        // The Bots navigation stack is still in the accessibility tree
        // while this sheet presents its own stack.
        open(
            app.navigationBars["Run details"].buttons["BackButton"],
            expecting: app.navigationBars["Quick count"])
        open(
            app.navigationBars["Quick count"].buttons["BackButton"],
            expecting: app.navigationBars["Routines"])
        dismissSheet(
            app.navigationBars["Routines"].buttons["Done"], returningTo: app.buttons["routine.receipt"])
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this unsent")
        let export = app.buttons["message.export"]
        waitFor(export)
        XCTAssertTrue(export.label.contains("Quick count"))
        capture("Routine result in chat")
        open(app.buttons["routine.receipt"], expecting: app.buttons["routine.run"])
        waitFor(history)
        let resumed = app.switches["routine.active"].firstMatch
        setSwitch(resumed, to: "0")
    }

    @MainActor func testMemoryImportRequiresSelectionAndPersistsLocally() {
        let app = launch()
        open(app.buttons["welcome.start"], expecting: app.buttons["chat.details"])
        open(app.navigationBars.buttons["BackButton"], expecting: app.buttons["home.settings"])
        open(app.buttons["home.settings"], expecting: app.buttons["settings.memory"])
        let field = element("memory.text", in: app)
        open(app.buttons["settings.memory"], expecting: field)
        type("Use metric units", into: field, in: app)
        let preview = app.buttons["memory.preview"]
        if !preview.isHittable { app.swipeUp() }
        let note = app.buttons["memory.choice.0"]
        open(preview, expecting: note)
        let apply = app.buttons["memory.confirm"]
        XCTAssertFalse(apply.isEnabled)
        note.tap()
        XCTAssertTrue(apply.isEnabled)
        capture("Import memory")
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 16))
        waitFor(app.buttons["settings.memory"])
    }

    @MainActor func testPreviewConversation() {
        let app = launch(["--chat-preview"])
        waitFor(app.staticTexts["Keep the list handy, please."])
        capture("Chat preview")
        open(app.buttons["chat.plus"], expecting: app.buttons["Offline tools"])
        capture("Composer tools")
    }

    @MainActor func testSharedTextAndNoteAppendToAnUnsentDraft() {
        let app = launch(["--share-queue"])
        let item = app.buttons["shares.item"].firstMatch
        waitFor(item)
        capture("Shared items")
        let attach = app.buttons["Attach to Robin"]
        open(item, expecting: attach)
        waitFor(app.staticTexts["When should I go?"])
        capture("Shared text review")
        open(attach, expecting: app.buttons["Remove Shared text.txt"])
        XCTAssertEqual(
            element("chat.prompt", in: app).value as? String, "Unsent field notes\n\nWhen should I go?")
        XCTAssertFalse(element("message.user", in: app).exists)
        capture("Shared attachment in draft")
    }

    @MainActor func testSendFromTheShareExtensionTargetsTheLocalBotAndPreservesItsDraft() {
        let app = launch(["--share-queue", "--share-send"])
        message("Take the morning trail.", in: app)
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Unsent field notes")
        XCTAssertFalse(app.buttons["shares.item"].firstMatch.exists)
        capture("On device shared answer")
    }

    @MainActor func testSharedLinkWaitsForWebsiteApproval() {
        let app = launch(["--share-queue", "--share-link"])
        let attach = app.buttons["Attach to Robin"]
        open(app.buttons["shares.item"].firstMatch, expecting: attach)
        open(attach, expecting: app.buttons["chat.send"])
        XCTAssertFalse(element("message.user", in: app).exists)
        previewBrowser(in: app)
        capture("Website approval from share")
    }

    @MainActor func testIncomingFileKeepsDraftUnsent() {
        let app = launch(["--test-handoff"])
        let add = app.buttons["Attach to Open Bot"]
        waitFor(add)
        waitFor(app.staticTexts["Open Bot test brief.txt"])
        capture("Open in Open Bot")
        open(add, expecting: app.buttons["chat.details"])
        waitFor(app.buttons["Remove Open Bot test brief.txt"])
        XCTAssertEqual(element("chat.prompt", in: app).value as? String, "Keep this draft.")
        XCTAssertFalse(element("message.user", in: app).exists)
        XCTAssertFalse(element("message.bot", in: app).exists)
        capture("Unsent file draft")
    }

    @MainActor func testOfflineToolWithProductionDriver() {
        let app = launch(["--offline-check"])
        open(app.buttons["welcome.start"], expecting: app.buttons["chat.details"])
        send("/stats one two three", in: app)
        message("3 words · 13 characters", in: app)
    }

    @MainActor func testAutomaticLocalChatWithProductionDriver() {
        let app = launch(["--offline-check"])
        open(app.buttons["welcome.start"], expecting: app.buttons["chat.details"])
        send("What is 7 plus 4? Reply in digits only.", in: app)
        let answer = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "message.bot", "11")
        ).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 100), "A new bot should answer without a server.")
        XCTAssertTrue(app.buttons["Stop reply"].waitForNonExistence(timeout: 45))
        capture("Automatic on-device answer")
    }

    @MainActor func testBundledQwenSelectedInBotProfile() {
        let app = launch(["--offline-check"])
        let details = app.buttons["chat.details"]
        open(app.buttons["welcome.start"], expecting: details)
        open(details, expecting: element("profile.name", in: app))
        let choice = app.buttons["Qwen 2.5"].firstMatch
        open(element("profile.model", in: app), expecting: choice)
        choice.tap()
        capture("Qwen selected")
        open(app.buttons["profile.save"], expecting: details)
        waitFor(app.staticTexts["Qwen 2.5 · Offline"])
        send("What is the capital of France? Give just one word.", in: app)
        let answer = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS[c] %@", "message.bot", "Paris")
        ).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 90), "Missing bundled model result.")
        XCTAssertTrue(app.buttons["Stop reply"].waitForNonExistence(timeout: 45))
        capture("Offline Qwen reply")
    }

    @MainActor func testAppleIntelligenceWhenAvailable() throws {
        let app = launch(["--offline-check", "--apple-check"])
        open(app.buttons["welcome.start"], expecting: app.buttons["chat.details"])
        if app.staticTexts["Available offline"].waitForExistence(timeout: 2) {
            throw XCTSkip("The system reports that its on-device model is unavailable.")
        }
        send("What is 7 plus 4? Reply in digits only.", in: app)
        let answer = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "identifier == %@ AND label != %@ AND label != %@", "message.bot", "Thinking", "")
            )
            .firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 150), "Missing on-device result.")
        XCTAssertTrue(app.buttons["Stop reply"].waitForNonExistence(timeout: 30))
        capture("Apple Intelligence")
        if answer.label.hasPrefix("Apple Intelligence couldn’t load its on-device model.") {
            XCTAssertTrue(app.buttons["Try again"].exists)
            throw XCTSkip("Apple’s model catalog is missing from this runtime.")
        }
        XCTAssertTrue(answer.label.contains("11"), "Unexpected on-device response: \(answer.label)")
    }

    @MainActor func testTextExportAndLocalLinkReview() {
        let app = launch(["--chat-preview", "--reply-cards"])
        let link = app.buttons["message.link"]
        waitFor(link)
        waitFor(app.buttons["message.export"])
        capture("Text and link cards")
        open(link, expecting: app.buttons["Open in browser"])
        waitFor(app.staticTexts["example.org"])
        capture("Review link")
        app.buttons["Keep chatting"].tap()
        XCTAssertTrue(app.buttons["Open in browser"].waitForNonExistence(timeout: 8))
        waitFor(app.buttons["message.export"])
    }

    // SpringBoard can still be starting the extension when ActivityKit
    // reports .active. The compact island isn't an accessibility button.
    // Wait for the black capsule at the top of this simulator's screen.
    @MainActor private func waitForCompactIsland() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while ContinuousClock.now < deadline {
            if let image = XCUIScreen.main.screenshot().image.cgImage,
                let center = image.cropping(
                    to: CGRect(
                        x: CGFloat(image.width) * 0.46, y: CGFloat(image.height) * 0.033,
                        width: CGFloat(image.width) * 0.08, height: CGFloat(image.height) * 0.01)),
                let gray = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            {
                gray.interpolationQuality = .high
                gray.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                if let bytes = gray.data, bytes.load(as: UInt8.self) < 14 {
                    try await Task.sleep(for: .seconds(1))
                    return
                }
            }
            try await Task.sleep(for: .seconds(1))
        }
        capture("Island timeout")
        XCTFail("SpringBoard did not render the compact Live Activity.")
    }

    @MainActor func testDynamicIslandOnIPhone17Pro() async throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone18,1" else {
            throw XCTSkip("This test uses the iPhone 17 Pro island position.")
        }
        let app = launch(["--test-island"])
        waitFor(app.buttons["welcome.start"])
        waitFor(app.staticTexts["Live Activity started"])
        app.buttons["OK"].tap()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: 12) || app.state == .runningBackgroundSuspended)
        try await waitForCompactIsland()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        capture("Compact activity")
        let island = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.038))
        island.press(forDuration: 1.25)
        try await Task.sleep(for: .milliseconds(800))
        // SpringBoard can either expand the activity or route directly to
        // its deep link. In the expanded view tap the title, above Send
        // and Cancel. In either case the active chat must be the destination.
        if app.state != .runningForeground {
            capture("Dynamic Island")
            let title = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.325, dy: 0.045))
            title.tap()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        waitFor(app.buttons["chat.details"])
        XCTAssertEqual(app.buttons["chat.details"].label, "Details for Open Bot")
        capture("Activity return")
    }
}
