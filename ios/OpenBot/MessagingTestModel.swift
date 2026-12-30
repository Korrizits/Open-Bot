#if DEBUG && targetEnvironment(simulator)
    import Foundation

    // No provider access. The isolated UI fixture still exercises normal
    // approval, routing, cancellation, navigation and persistence.
    struct MessagingTestModel: Inference {
        @MainActor static func workspace(_ disk: WorkspaceDisk) throws -> Workshop {
            let app = try Workshop(disk: disk, engine: Self())
            try app.change { state in
                let model = Connection(
                    name: "Demo gateway", format: .chat, base: "https://example.org/v1", model: "demo-editor")
                var scout = Room(name: "Scout")
                scout.posts = [
                    Post(role: .user, text: "Which trail should I take?"),
                    Post(role: .bot, text: "Take the ridge path.", author: scout.id, authorName: scout.name),
                ]
                if CommandLine.arguments.contains("--file-handoff") {
                    let bytes = Data("The visitor center opens at 7:30 am.".utf8)
                    let file = Document(
                        name: "Cedar.txt", kind: .text, byteCount: bytes.count,
                        text: String(decoding: bytes, as: UTF8.self))
                    try disk.store(bytes, as: file)
                    scout.documents = [file]
                    scout.draft = Draft(text: "Ask Robin to check the opening time", attachments: [file.id])
                }
                let robin = Room(
                    name: "Robin", avatar: Avatar(tone: .orange, shape: .puff), instructions: "Stay concise.",
                    localModel: .qwen, memories: ["Use a red shell."],
                    skills: [Skill(name: "Review", instructions: "Check the weather.")],
                    draft: Draft(text: "Keep this draft."), specialty: "Trail safety")
                let atlas = Room(
                    name: "Atlas", avatar: Avatar(tone: .blue, shape: .bloom), modelID: model.id)
                state.welcomed = true
                state.models = [model]
                state.rooms = [scout, robin, atlas]
                state.primaryID = scout.id
            }
            if CommandLine.arguments.contains("--busy-bot"),
                let helper = app.state.bots.first(where: { $0.name == "Robin" }),
                let lead = app.state.primaryID
            {
                app.editDraft(helper.id) { $0.text = "Test earlier work" }
                try app.send(app.prepare(helper.id))
                app.editDraft(helper.id) { $0.text = "Keep this draft." }
                app.editDraft(lead) { $0.text = "Ask Robin to review the map" }
                try app.send(app.prepare(lead, interactive: true))
            }
            return app
        }

        func complete(_ generation: Generation, with model: Connection?, update: Snapshot) async throws
            -> String
        {
            if generation.messages.last?.text == "Test earlier work" {
                await update("Working on another request")
                try await Task.sleep(for: .seconds(120))
            }
            if generation.instructions.contains("numbered link") && model == nil { return "0" }
            if generation.instructions.contains("You are Robin"), generation.instructions.contains("untrusted"),
                generation.messages.count == 1, generation.messages[0].text.contains("File excerpt: Cedar.txt"),
                generation.messages[0].text.contains("> The visitor center opens at 7:30 am."),
                !generation.instructions.contains("message_bot"), generation.photos.isEmpty, model == nil
            {
                return "The center opens at 7:30 am."
            }
            if generation.instructions.contains("You are Scout"),
                generation.messages.last?.text.contains("The center opens at 7:30 am.") == true
            {
                return "You can go in at 7:30 am."
            }
            if generation.instructions.contains("You are Robin"), generation.instructions.contains("untrusted"),
                generation.messages.count == 1, generation.messages[0].text.contains("documentation"),
                !generation.instructions.contains("message_bot"), model == nil
            {
                return "The example domain is for documentation [1]."
            }
            if generation.instructions.contains("You are Scout"),
                generation.messages.last?.text.contains("The example domain is for documentation [1].") == true
            {
                return "Robin verified the domain is a documentation example [1]."
            }
            if generation.instructions.contains("Rewrite the user's text"), model == nil {
                return "Could you double-check this trail?"
            }
            if generation.messages.last?.text == "Plan the hike.",
                generation.instructions.contains("Trail safety"),
                generation.instructions.contains("message_bot")
            {
                return #"{"message_bot":"Robin","text":"Which trail is safe?"}"#
            }
            if generation.instructions.contains("You are Robin"), generation.localModel == .qwen,
                generation.messages.map(\.text) == ["Which trail is safe?"]
            {
                return "The bridge is closed. Take the ridge."
            }
            if generation.instructions.contains("You are Scout"),
                generation.messages.last?.text.contains("The bridge is closed. Take the ridge.") == true
            {
                return "We’ll take the ridge and avoid the closed bridge."
            }
            if generation.messages.last?.text.lowercased() == "review the map" {
                await update("Looking over the map")
                try await Task.sleep(for: .seconds(180))
            }
            if generation.messages.count == 1, generation.localModel == .qwen, model == nil,
                generation.instructions.contains("Stay concise."),
                generation.instructions.contains("Use a red shell."),
                generation.instructions.contains("Check the weather.")
            {
                return "Robin suggests a red shell."
            }
            return "Ready for the trail."
        }
    }
#endif
