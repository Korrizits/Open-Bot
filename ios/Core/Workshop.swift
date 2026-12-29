import Foundation
import Observation

@MainActor
@Observable
final class Workshop {
    private struct Work {
        let token: UUID
        let turn: Turn
        let task: Task<Void, Never>
    }

    private(set) var state: Workspace
    private var active: [UUID: Work] = [:]
    private(set) var focused: UUID?
    var error: String?
    @ObservationIgnored private var delayedSave: Task<Void, Never>?
    @ObservationIgnored private let engine: any Inference
    @ObservationIgnored private let secrets = SecretStore()
    let disk: WorkspaceDisk

    init(disk: WorkspaceDisk = .local, engine: any Inference = ModelDriver()) throws {
        self.engine = engine
        self.disk = disk
        state = try disk.load()
    }

    func running(_ id: UUID) -> Bool { active[id] != nil }
    func operation(_ id: UUID) -> Task<Void, Never>? { active[id]?.task }
    func room(_ id: UUID?) -> Room? { state.room(id) }
    func report(_ issue: Error) {
        error =
            (issue as? BotError)?.message
            ?? "Couldn’t save changes. Unlock your phone and check available storage."
    }

    func change(_ apply: (inout Workspace) throws -> Void) throws {
        var next = state
        try apply(&next)
        try disk.save(next)
        delayedSave?.cancel()
        state = next
    }

    func flush() {
        delayedSave?.cancel()
        do { try disk.save(state) } catch { report(error) }
    }

    private func deferSave() {
        delayedSave?.cancel()
        delayedSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.flush()
        }
    }

    func focus(_ id: UUID?) {
        focused = id
        if let id, state.room(id)?.unread == true {
            state.edit(id) { $0.unread = false }
            deferSave()
        }
    }

    func editDraft(_ id: UUID, _ action: (inout Draft) -> Void) {
        state.edit(id) { action(&$0.draft) }
        deferSave()
    }

    func react(_ emoji: String, to post: UUID, in id: UUID) {
        state.edit(id) { room in
            guard let index = room.posts.firstIndex(where: { $0.id == post }) else { return }
            room.posts[index].reaction = room.posts[index].reaction == emoji ? nil : emoji
        }
        deferSave()
    }

    func attach(_ file: Document, bytes: Data, to id: UUID) throws {
        guard room(id) != nil else { throw BotError("Open a conversation first.") }
        try disk.store(bytes, as: file)
        do {
            try change { state in
                try state.edit(id) { try $0.attach(file) }
                // Opening a document can be the first action after installation.
                state.welcomed = true
            }
        } catch {
            try? disk.discard(file)
            throw error
        }
    }

    func delete(_ file: Document, in id: UUID) throws {
        stop(id)
        try change { $0.edit(id) { $0.forgetFile(file.id) } }
        try disk.discard(file)
    }

    func erase(_ id: UUID) throws {
        let documents = room(id)?.documents ?? []
        stopAffected(by: id)
        try change { $0.remove(id) }
        for file in documents { try disk.discard(file) }
    }

    func reset(_ id: UUID) throws {
        stop(id)
        try change {
            $0.edit(id) { room in
                room.posts = []
                room.draft = Draft()
                room.unread = false
            }
        }
    }

    func saveProfile(_ profile: Room, creating: Bool) throws {
        var next = state
        try next.saveProfile(profile, creating: creating)
        if let old = state.room(profile.id),
            old.members != profile.members || old.selection != profile.selection
        {
            stopAffected(by: profile.id)
        }
        try change { try $0.saveProfile(profile, creating: creating) }
    }

    func selectModel(_ modelID: UUID?, for id: UUID) throws {
        try selectModel(modelID.map(ModelSelection.connection) ?? .local(.automatic), for: id)
    }

    func selectModel(_ choice: ModelSelection, for id: UUID) throws {
        guard var profile = room(id), !profile.isGroup else { throw BotError("Choose an individual bot.") }
        profile.selection = choice
        try saveProfile(profile, creating: false)
    }

    @discardableResult
    func addModel(_ input: Connection, key: String) throws -> UUID {
        var item = try input.checked()
        item.id = UUID()
        guard !state.models.contains(where: { $0.name.key == item.name.key }) else {
            throw BotError("Choose a different connection name.")
        }
        let value = try Connection.checkedKey(key)
        if (item.gateway == .chatGPT && !value.isEmpty) || (item.gateway == .openAIKey && value.isEmpty) {
            throw BotError("Check the credentials for this OpenAI connection.")
        }
        item.hasKey = !value.isEmpty
        if item.hasKey { try secrets.save(value, id: item.id) }
        do { try change { $0.models.append(item) } } catch {
            if item.hasKey { try? secrets.remove(item.id) }
            throw error
        }
        return item.id
    }

    func removeModel(_ id: UUID) throws {
        for (room, work) in active where work.turn.remote.contains(where: { $0.id == id }) {
            stop(room)
        }
        if state.model(id)?.hasKey == true { try secrets.remove(id) }
        try change { $0.removeModel(id) }
    }

    func prepare(_ id: UUID) throws -> Turn {
        guard let room = state.room(id) else { throw BotError("Open a conversation first.") }
        return try Turn(room, in: state, draft: room.draft)
    }

    // A recipient, file, skill, model, or draft may have changed while a
    // confirmation was on screen. Validate *before* replacing an active turn.
    func send(_ turn: Turn, approved: Bool = false) throws {
        let id = turn.roomID
        guard try prepare(id) == turn else {
            throw BotError("The message or its recipients changed. Review and send again.")
        }
        guard turn.remote.isEmpty || approved else { throw BotError("Review the destination before sending.") }
        let wasBusy = running(id)
        let user = Post(
            role: .user, text: turn.draft.text.trimmed, attachments: turn.draft.attachments,
            quote: turn.draft.quote, privateCommand: turn.command != nil)
        try change { workspace in
            try workspace.edit(id) { room in
                if wasBusy { Self.interrupt(&room) }
                room.posts.append(user)
                if let command = turn.command {
                    let result = try command.perform(in: &room, running: wasBusy)
                    room.posts.append(Post(role: .local, text: result, privateCommand: true))
                }
                room.updated = user.date
                room.draft = Draft()
                room.unread = false
            }
        }
        active.removeValue(forKey: id)?.task.cancel()
        if turn.command != nil { return }
        let token = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.run(turn, token: token, user: user.id)
        }
        active[id] = Work(token: token, turn: turn, task: task)
    }

    private func run(_ turn: Turn, token: UUID, user: UUID) async {
        let id = turn.roomID
        for speaker in turn.speakers {
            guard active[id]?.token == token, let current = room(id), !Task.isCancelled else { return }
            let generation = turn.generation(in: current, for: speaker, request: user)
            let answer = Post(
                role: .bot, text: "", author: speaker.id, authorName: speaker.name, status: .streaming)
            state.edit(id) { $0.posts.append(answer) }
            do {
                let result = try await engine.complete(generation, with: speaker.connection) {
                    [weak self] text in
                    await self?.update(id, token: token, message: answer.id, text: text, status: .streaming)
                }
                update(id, token: token, message: answer.id, text: result, status: .done)
            } catch {
                let message = (error as? BotError)?.message ?? "Couldn’t complete this reply. Try again."
                update(id, token: token, message: answer.id, text: message, status: .failed)
            }
            guard active[id]?.token == token else { return }
            state.edit(id) {
                $0.updated = Date()
                $0.unread = focused != id
            }
            flush()
        }
        if active[id]?.token == token { active[id] = nil }
    }

    private func update(_ id: UUID, token: UUID, message: UUID, text: String, status: Post.Status) {
        guard active[id]?.token == token else { return }
        state.edit(id) { room in
            guard room.posts.last?.id == message, room.posts.last?.status == .streaming else { return }
            let index = room.posts.count - 1
            if status == .failed, !room.posts[index].text.isEmpty {
                room.posts[index].text += "\n\n" + text
            } else {
                room.posts[index].text = text
            }
            room.posts[index].status = status
        }
    }

    private static func interrupt(_ room: inout Room) {
        if room.posts.last?.status == .streaming {
            let index = room.posts.count - 1
            room.posts[index].status = .interrupted
            if room.posts[index].text.isEmpty { room.posts[index].text = "Stopped" }
        }
    }

    func stop(_ id: UUID) {
        guard let work = active.removeValue(forKey: id) else { return }
        work.task.cancel()
        state.edit(id) { Self.interrupt(&$0) }
        flush()
    }

    private func stopAffected(by id: UUID) {
        for (room, work) in active where room == id || work.turn.speakers.contains(where: { $0.id == id }) {
            stop(room)
        }
    }
}
