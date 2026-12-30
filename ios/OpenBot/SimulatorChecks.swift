#if DEBUG && targetEnvironment(simulator)
    import ActivityKit
    import Foundation
    import UIKit
    // Simulator-only launch fixtures use a disposable, isolated storage path.
    // No testing flags or synthetic generations are compiled into an IPA.
    @MainActor enum SimulatorChecks {
        static func workspace() throws -> Workshop? {
            guard CommandLine.arguments.contains("--ui-test") else { return nil }
            let root = URL.temporaryDirectory.appendingPathComponent("ui-" + UUID().uuidString)
            let disk = WorkspaceDisk(directory: root)
            if CommandLine.arguments.contains("--bot-messages") {
                return try MessagingTestModel.workspace(disk)
            }
            if CommandLine.arguments.contains("--offline-check") {
                let app = try Workshop(disk: disk)
                if CommandLine.arguments.contains("--offline-research") {
                    let owner = Room(
                        name: "Scout", localModel: .qwen,
                        draft: Draft(text: "Ask Robin to summarize https://example.org in one sentence"))
                    let reader = Room(
                        name: "Robin", avatar: Avatar(tone: .orange, shape: .puff),
                        localModel: .qwen, draft: Draft(text: "Unsent field notes"))
                    try app.change { state in
                        state.rooms = [owner, reader]
                        state.primaryID = owner.id
                        state.welcomed = true
                    }
                }
                if CommandLine.arguments.contains("--apple-check"), let id = app.state.primaryID {
                    try app.selectModel(.local(.apple), for: id)
                }
                return app
            }
            let app = try Workshop(disk: disk, engine: TestModel())
            if CommandLine.arguments.contains("--share-queue"), let inbox = ShareInbox.shared {
                let link = CommandLine.arguments.contains("--share-link")
                let bot = Room(name: "Robin", draft: Draft(text: link ? "" : "Unsent field notes"))
                try app.change { state in
                    state.welcomed = true
                    state.rooms = [bot, Room(name: "Scout")]
                    state.primaryID = bot.id
                }
                try inbox.publish(app.state.shareRecipients)
                var item = SharePackage(
                    kind: link ? .link : .text, name: link ? "example.org" : "Shared text.txt",
                    bytes: Data((link ? "https://example.org" : "Rain expected after 3 pm.").utf8),
                    note: link ? "Find the main point" : "When should I go?",
                    recipient: inbox.recipients().first(where: \.primary))
                item.sendLocally = CommandLine.arguments.contains("--share-send")
                try inbox.enqueue(item)
                return app
            }
            if CommandLine.arguments.contains("--photo-review") {
                let bytes = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).jpegData(
                    withCompressionQuality: 0.75
                ) { context in
                    UIColor.systemMint.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
                }
                let file = Document(
                    name: "Swatch.jpg", kind: .image, byteCount: bytes.count, text: "Color swatch")
                try disk.store(bytes, as: file)
                let model = Connection(
                    name: "Vision preview", format: .chat, base: "https://example.org/v1", model: "sample")
                var chat = Room(name: "Scout", modelID: model.id)
                chat.documents = [file]
                chat.draft = Draft(text: "Which color is this?", attachments: [file.id])
                try app.change { state in
                    state.welcomed = true
                    state.models = [model]
                    state.rooms = [chat]
                    state.primaryID = chat.id
                }
                return app
            }
            if CommandLine.arguments.contains("--chat-preview") {
                try app.change { state in
                    state.welcomed = true
                    guard let id = state.primaryID else { return }
                    state.edit(id) { room in
                        room.name = "Scout"
                        room.avatar = Avatar(tone: .ink, shape: .orbit)
                        if CommandLine.arguments.contains("--mail-check") {
                            if CommandLine.arguments.contains("--mail-files") {
                                room.pages = [
                                    try? BotPage(title: "Friday pricing", text: "A short price list.")
                                ].compactMap { $0 }
                            }
                            room.draft = Draft(
                                text: "Draft an email to paul@example.org about updated pricing for Friday.")
                            return
                        }
                        if CommandLine.arguments.contains("--meeting-check") {
                            room.draft = Draft(
                                text: "Book a 30-min intro with Jordan next week. Prefer mornings.")
                            return
                        }
                        if CommandLine.arguments.contains("--routine-check") {
                            room.routines = [
                                Routine(
                                    name: "Quick count", prompt: "/stats Pack the blue raincoat",
                                    schedule: .weekdays, hour: 9, minute: 15, runLocally: true,
                                    timeZoneID: "America/New_York")
                            ]
                            room.draft = Draft(text: "Keep this unsent")
                            return
                        }
                        room.posts = [
                            Post(role: .user, text: "What should I pack for the trail tomorrow?"),
                            Post(
                                role: .bot,
                                text:
                                    "Here’s a quick list for a day hike.\n\n1. **Water** and a snack\n2. A **rain shell** and dry socks\n3. An offline map and a charged phone",
                                author: id, authorName: room.name),
                            Post(role: .user, text: "Keep the list handy, please."),
                            Post(
                                role: .bot,
                                text: "You can save it as a note or add it to Reminders from the + menu.",
                                author: id, authorName: room.name),
                        ]
                        if CommandLine.arguments.contains("--reply-cards") {
                            room.posts = [
                                Post(role: .user, text: "Could you make a packing list I can save?"),
                                Post(
                                    role: .bot,
                                    text: """
                                        **Day hike**

                                        • Refillable water bottle
                                        • Trail mix
                                        • Spare socks
                                        • Rain shell
                                        • Charged phone

                                        Review the [trail map](https://example.org/trail-map) before you go.
                                        """, author: id, authorName: room.name),
                            ]
                        }
                    }
                }
            }
            return app
        }

        private static func verifyKeyReplacement(_ app: Workshop) throws {
            guard app.disk.directory.path.contains("/ui-"), let bot = app.state.primaryID else {
                throw BotError("Choose a disposable simulator.")
            }
            let keys = SecretStore()
            let first = UUID().uuidString
            let second = UUID().uuidString
            let id = try app.addModel(
                PhoneProvider.huggingFace.connection(model: "fixture"),
                key: first, assignTo: bot)
            guard let initial = app.state.model(id) else { throw BotError("Missing test connection.") }
            defer { try? keys.remove(initial.keySlot) }
            guard try keys.read(initial.keySlot) == first else {
                throw BotError("The initial key wasn’t readable.")
            }
            let replacement = try app.replaceKey(for: initial, with: second)
            defer { try? keys.remove(replacement.keySlot) }
            let fresh = try Workshop(disk: app.disk)
            guard (try? keys.read(initial.keySlot)) == nil,
                try keys.read(replacement.keySlot) == second,
                fresh.room(bot)?.modelID == id, fresh.state.model(id) == replacement
            else { throw BotError("Couldn’t isolate the replacement credential.") }
            try app.removeModel(id)
            guard (try? keys.read(replacement.keySlot)) == nil && app.room(bot)?.modelID == nil else {
                throw BotError("Removing the connection didn’t remove its credential.")
            }
        }

        static func launch(_ app: Workshop) async {
            guard CommandLine.arguments.contains("--ui-test") else { return }
            if CommandLine.arguments.contains("--chat-preview") {
                LaunchCenter.shared.request = Launch(room: app.state.primaryID, action: .open)
            }
            if CommandLine.arguments.contains("--test-keychain") {
                do {
                    try verifyKeyReplacement(app)
                    app.error = "Keychain replacement verified"
                } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-phone-store") {
                do { try await PhoneStoreChecks.exercise(app) } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-article-cards") {
                do { try await WebComparisonChecks.seed(app) } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-shared-browser") {
                do { try await WebsiteStoreChecks.seedShared(app) } catch {
                    app.error = error.localizedDescription
                }
            }
            if CommandLine.arguments.contains("--test-web-stores") {
                do { try await WebsiteStoreChecks.seed(app) } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-page-moves") {
                do {
                    try await PageControlChecks.verify()
                    app.error = "Page actions verified"
                } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-web-result-forms") {
                do {
                    try await WebsiteStoreChecks.checkResults()
                    app.error = "Search results verified"
                } catch { app.error = error.localizedDescription }
            }
            if CommandLine.arguments.contains("--test-handoff"), let id = app.state.primaryID {
                do {
                    let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
                    let file = inbox.appending(path: "Open Bot test brief.txt")
                    try Data("Review the trail map.".utf8).write(to: file, options: .atomic)
                    app.editDraft(id) { $0.text = "Keep this draft." }
                    LaunchCenter.shared.receive(file)
                } catch {
                    app.error = "The fixture file could not be created."
                }
            }
            if CommandLine.arguments.contains("--test-island") {
                try? await Task.sleep(for: .seconds(1))
                do {
                    try await verifyActivity(app)
                    app.error = "Live Activity started"
                } catch {
                    app.error = error.localizedDescription
                }
            }
        }

        // Exercise real ActivityKit requests and both intent handlers without
        // opening a microphone, using personal data or relying on access to
        // SpringBoard's private accessibility hierarchy.
        private static func verifyActivity(_ app: Workshop) async throws {
            let hub = ActivityHub.shared
            guard let room = app.state.primaryID else { throw BotError("Missing primary bot") }
            var received: [Bool] = []
            guard
                let first = hub.begin(
                    .dictation, room: room, phase: .listening, action: { received.append($0) }),
                let route = URL(string: "openbot-live://session/" + first),
                hub.destination(route) == room, hub.destination(route.appendingPathComponent("send")) == nil
            else { throw BotError("Failed to start or route a Live Activity") }
            _ = try await SendBotDictation(first).perform()
            _ = try await EndBotActivity(first).perform()
            guard received == [false], hub.destination(route) == nil else {
                throw BotError("Unexpected empty dictation or stale route")
            }
            guard
                let second = hub.begin(
                    .dictation, room: room, phase: .listening, action: { received.append($0) })
            else { throw BotError("Failed to start dictation") }
            hub.update(second, phase: .ready, canSend: true)
            _ = try await EndBotActivity(first).perform()
            _ = try await SendBotDictation(second).perform()
            guard received == [false, true] else { throw BotError("Incorrect activity action") }

            guard let display = hub.begin(.dictation, room: room, phase: .listening, action: { _ in })
            else { throw BotError("Failed to start the display fixture") }
            hub.update(display, phase: .listening, canSend: true)
            for _ in 0..<40 {
                if let activity = Activity<BotActivity>.activities.first(where: {
                    $0.attributes.token == display
                }),
                    activity.activityState == .active, activity.content.state.canSend
                {
                    return
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            throw BotError("The system did not publish the activity update")
        }
    }

    private struct TestModel: Inference {
        func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws
            -> String
        {
            if CommandLine.arguments.contains("--share-send") {
                guard model == nil, let message = generation.messages.last?.text,
                    message.contains("Rain expected after 3 pm."), !message.contains("Unsent field notes")
                else { throw BotError("Incorrect share route.") }
                return "Take the morning trail."
            }
            if let model, CommandLine.arguments.contains("--photo-review") {
                if generation.messages.last?.text == "Follow up" {
                    guard generation.photos.isEmpty else { throw BotError("Unexpected previous image.") }
                    return "Direct reply without previous photos."
                }
                if generation == ConnectionCheck.request {
                    guard model.host == "example.org", generation.photos.isEmpty,
                        generation.messages.count == 1
                    else { throw BotError("Unexpected diagnostic request.") }
                    return "OK"
                }
                let body = try model.request(key: "", generation: generation).httpBody ?? Data()
                let includesImage = String(decoding: body, as: UTF8.self).contains("base64,")
                guard generation.messages.last?.text.contains("Color swatch") == true,
                    includesImage == (generation.photos.count == 1)
                else { throw BotError("Unexpected photo payload.") }
                return includesImage ? "One resized photo." : "Recognized text only."
            }
            if generation.instructions.contains("for a website field."),
                CommandLine.arguments.contains("--test-page-sample")
            {
                guard model == nil, generation.messages.count == 1, generation.photos.isEmpty,
                    generation.messages.first?.text == "Ask about parking"
                else {
                    throw BotError("A page draft used unexpected context.")
                }
                return "Is there parking by the east gate?"
            }
            if generation.instructions.contains("numbered link"), model == nil,
                let task = generation.messages.last?.text
            {
                if task.contains("pause here") {
                    try await Task.sleep(for: .seconds(90))
                }
                if task.contains("follow the first link"), task.contains(#""site":"example.org""#),
                    task.contains(#""option":"1""#)
                {
                    return "1"
                }
                return "0"
            }
            if generation.instructions.contains("Subject:") && CommandLine.arguments.contains("--mail-check") {
                return
                    "Subject: Updated pricing\n\nHi Paul,\n\nI’ve updated the pricing for Friday. Let me know if you’d like to review it together.\n\nThanks!"
            }
            await update("Preparing")
            try await Task.sleep(
                for: generation.messages.last?.text == "Hold" ? .seconds(180) : .milliseconds(250))
            return "Ready on device"
        }
    }
#endif
