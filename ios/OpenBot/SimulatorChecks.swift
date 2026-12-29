#if DEBUG && targetEnvironment(simulator)
    import Foundation

    // Simulator-only launch fixtures use a disposable, isolated storage path.
    // No testing flags or synthetic generations are compiled into an IPA.
    @MainActor enum SimulatorChecks {
        static func workspace() throws -> Workshop? {
            guard CommandLine.arguments.contains("--ui-test") else { return nil }
            let root = URL.temporaryDirectory.appendingPathComponent("ui-" + UUID().uuidString)
            let app = try Workshop(disk: WorkspaceDisk(directory: root), engine: TestModel())
            if CommandLine.arguments.contains("--chat-preview") {
                try app.change { state in
                    state.welcomed = true
                    guard let id = state.primaryID else { return }
                    state.edit(id) { room in
                        room.name = "Scout"
                        room.avatar = Avatar(tone: .ink, shape: .orbit)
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
                    }
                }
            }
            return app
        }

        static func launch(_ app: Workshop) async {
            guard CommandLine.arguments.contains("--ui-test") else { return }
            if CommandLine.arguments.contains("--chat-preview") {
                LaunchCenter.shared.request = Launch(room: app.state.primaryID, action: .open)
            }
            if CommandLine.arguments.contains("--test-island") {
                try? await Task.sleep(for: .seconds(1))
                let session = ActivityHub.shared.begin(.dictation, phase: .listening) { _ in }
                ActivityHub.shared.update(session, phase: .listening, canSend: true)
            }
        }
    }

    private struct TestModel: Inference {
        func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws
            -> String
        {
            await update("Preparing")
            try await Task.sleep(
                for: generation.messages.last?.text == "Hold" ? .seconds(30) : .milliseconds(250))
            return "Ready on device"
        }
    }
#endif
