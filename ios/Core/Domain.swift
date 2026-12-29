import Foundation

struct BotError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var key: String {
        trimmed.folding(
            options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    func checked(_ label: String, limit: Int, required: Bool = true) throws -> String {
        let value = trimmed
        if required && value.isEmpty { throw BotError("Enter \(label).") }
        guard value.count <= limit, !value.contains("\0") else {
            throw BotError("Use up to \(limit) characters for \(label).")
        }
        return value
    }
}

enum AvatarShape: String, CaseIterable, Codable { case orbit, puff, bloom, pebble, tile, drop }
enum Tone: String, CaseIterable, Codable { case ink, orange, blue, mint, pink, violet, coral }

struct Avatar: Codable, Equatable {
    var tone: Tone = .ink
    var shape: AvatarShape = .orbit
}

struct Skill: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var instructions: String
    var enabled: Bool = true
}

struct Routine: Codable, Identifiable, Equatable {
    enum RepeatRule: String, CaseIterable, Codable { case daily, weekdays, weekly }
    var id = UUID()
    var name: String
    var prompt: String
    var schedule: RepeatRule = .daily
    var weekday: Int = 2
    var hour: Int = 9
    var minute: Int = 0
    var enabled = false
    // Older workspaces have reminder-only schedules. A local run can never
    // be enabled by migration, copying a bot or receiving a notification.
    var runLocally: Bool?
    var checkedThrough: Date?
    var timeZoneID: String?

    var dates: [DateComponents] {
        let days: [Int?]
        switch schedule {
        case .daily: days = [nil]
        case .weekdays: days = [2, 3, 4, 5, 6]
        case .weekly: days = [weekday]
        }
        return days.map {
            DateComponents(
                timeZone: timeZoneID.flatMap(TimeZone.init(identifier:)), hour: hour, minute: minute,
                weekday: $0)
        }
    }
}

// The source file is held once in the protected workspace directory. The index
// stores the extraction so neither Quick Look nor a provider needs its URL.
struct Document: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case text, image, pdf }
    var id = UUID()
    var name: String
    var kind: Kind
    var byteCount: Int
    var text: String
    var date = Date()
    var webAddress: URL?
    // Dedupe a completed import if the app was interrupted before the
    // extension's copy could be deleted.
    var shareID: UUID?
    var storageName: String {
        switch kind {
        case .image: return id.uuidString + ".jpg"
        case .pdf: return id.uuidString + ".pdf"
        case .text: return id.uuidString + ".txt"
        }
    }
}

struct Draft: Codable, Equatable {
    var text = ""
    var attachments: [UUID] = []
    var quote: UUID?
    var webSources: [WebSource]?
    var phoneData: String?
    var ready: Bool { !text.trimmed.isEmpty || !attachments.isEmpty || hasWebSources || phoneData != nil }
}

struct Post: Identifiable, Codable, Equatable {
    enum Role: String, Codable { case user, bot, local }
    enum Status: String, Codable { case streaming, done, interrupted, failed }

    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
    var author: UUID?
    var authorName: String?
    var attachments: [UUID] = []
    var quote: UUID?
    var status: Status = .done
    var reaction: String?
    // Explicit commands and their local confirmations must never become
    // ordinary model history after a memory is forgotten.
    var privateCommand = false

    // An optional field keeps existing schema-1 workspaces readable. Neither
    // side of a bot exchange becomes context for a later model automatically.
    var delegation: DelegationStamp?
    var sharedExcerpts: [BotFileExcerpt]?
    var webSources: [WebSource]?
    var phoneData: String?
    var answersPhoneData: Bool?
    // Pair visual citations with their answer while preserving the original
    // question and excerpts as the single source of truth.
    var sourceQuestion: UUID?
    var routine: RoutineReceipt?
    var meeting: MeetingOptions?
    var mail: MailDraft?
    // A nil parent means a message belongs to the main transcript. A
    // quoted message is independent of which conversation it appears in.
    var threadID: UUID?
    var voiceMemo: Bool?

    var partOfHistory: Bool {
        delegation == nil && !privateCommand && role != .local && status == .done
            && phoneData == nil && answersPhoneData != true
    }

    var byline: String? {
        guard let delegation else { return nil }
        let from = delegation.sender.name
        let to = delegation.recipient.name
        return role == .user ? "\(from) → \(to)" : "\(to) → \(from)"
    }
}

struct Room: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var avatar = Avatar()
    var instructions = ""
    var isGroup = false
    var members: [UUID] = []
    var modelID: UUID?
    var localModel: LocalModel?
    var memories: [String] = []
    var skills: [Skill] = []
    var routines: [Routine] = []
    var draft = Draft()
    var threadDrafts: [String: Draft]?
    var posts: [Post] = []
    var documents: [Document] = []
    var pages: [BotPage]?
    // This short role is visible to teammates. Instructions and memories
    // never form part of the directory.
    var specialty: String?
    var saveWebsiteData: Bool?
    var keptTabs: SavedTabs?
    var pinned = false
    var hidden = false
    var unread = false
    var updated = Date()

    var lastPreview: String {
        guard let last = posts.last else {
            return isGroup
                ? "\(members.count) bots" : (instructions.isEmpty ? "Start a conversation" : instructions)
        }
        if last.text.isEmpty { return last.attachments.isEmpty ? "Working…" : "Attachment" }
        if let byline = last.byline { return byline + " · " + last.text }
        return (last.role == .user ? "You · " : "") + last.text
    }

    func document(_ id: UUID) -> Document? { documents.first { $0.id == id } }
    func post(_ id: UUID?) -> Post? { posts.first { $0.id == id } }

    mutating func attach(_ file: Document, thread: UUID? = nil) throws {
        guard conversation(at: thread) != nil else { throw BotError("This thread has been removed.") }
        guard self[draftFor: thread].attachments.count < 4 else {
            throw BotError("Choose up to four files per message.")
        }
        guard !documents.contains(where: { $0.id == file.id }) else { throw BotError("Already attached.") }
        documents.append(file)
        self[draftFor: thread].attachments.append(file.id)
    }

    mutating func forgetFile(_ id: UUID) {
        documents.removeAll { $0.id == id }
        draft.attachments.removeAll { $0 == id }
        for key in threadDrafts?.keys.map({ $0 }) ?? [] {
            guard let parent = UUID(uuidString: key) else { continue }
            self[draftFor: parent].attachments.removeAll { $0 == id }
        }
        for i in posts.indices where posts[i].attachments.contains(id) {
            posts[i].attachments.removeAll { $0 == id }
        }
    }

    mutating func recover() {
        for i in posts.indices where posts[i].status == .streaming {
            posts[i].status = .interrupted
            if posts[i].text.isEmpty { posts[i].text = "Reply interrupted" }
        }
    }
}

struct Workspace: Equatable, Codable {
    let schema: Int
    var welcomed: Bool
    var rooms: [Room]
    var primaryID: UUID?
    var models: [Connection] = []
    var localFiles: [ImportedModel]?
    var alertLabels: [String: String]?
    var includeRemoteBots: Bool?
    var botRegion: BotRegion?
    var sharedBrowser: SharedBrowser?
    var saveSourceThumbnails: Bool?
    var retiredKeys: [KeySlot]?

    init() {
        let first = Room(name: "Open Bot", avatar: Avatar(tone: .blue, shape: .drop))
        schema = 1
        welcomed = false
        rooms = [first]
        primaryID = first.id
    }

    var visible: [Room] {
        rooms.filter { !$0.hidden }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.updated > $1.updated
        }
    }

    var bots: [Room] { rooms.filter { !$0.isGroup } }

    func room(_ id: UUID?) -> Room? { rooms.first { $0.id == id } }
    func model(_ id: UUID?) -> Connection? { models.first { $0.id == id } }

    mutating func edit(_ id: UUID, _ transform: (inout Room) throws -> Void) rethrows {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        try transform(&rooms[i])
        if rooms[i].hidden { sharedBrowser?.members.remove(id) }
    }

    // The editor works on a snapshot. Merge profile fields into the latest
    // conversation so editing an avatar cannot undo a newly arrived reply.
    mutating func saveProfile(_ input: Room, creating: Bool) throws {
        let name = try input.name.checked("a name", limit: 48)
        guard !name.contains(where: \.isNewline), !name.contains("@"), name.key != "everyone" else {
            throw BotError("Choose a one-line name without @. Everyone is reserved for groups.")
        }
        guard !rooms.contains(where: { $0.id != input.id && $0.name.key == name.key }) else {
            throw BotError("A conversation already uses this name.")
        }
        let instructions = try input.instructions.checked("instructions", limit: 4_000, required: false)
        let role = try (input.specialty ?? "").checked("a teammate role", limit: 120, required: false)
        guard !role.contains(where: \.isNewline) else { throw BotError("Keep the teammate role on one line.") }
        if input.isGroup {
            guard (2...6).contains(input.members.count), Set(input.members).count == input.members.count,
                input.members.allSatisfy({ room($0)?.isGroup == false && $0 != input.id })
            else {
                throw BotError("Choose two to six different bots.")
            }
        } else if let modelID = input.modelID, model(modelID) == nil {
            throw BotError("Select an available model.")
        } else if case .local(.imported(let file)) = input.selection, !importedModels.contains(file) {
            throw BotError("This local model was removed. Choose another model before saving.")
        }
        if creating {
            guard room(input.id) == nil else { throw BotError("This bot already exists.") }
            var new = Room(id: input.id, name: name, isGroup: input.isGroup)
            new.skills = input.skills
            // A duplicate has its own reminders. Never turn one on by copying a profile.
            new.routines = input.routines.map { source in
                var copy = source
                copy.id = UUID()
                copy.enabled = false
                copy.checkedThrough = nil
                return copy
            }
            rooms.append(new)
            if !new.isGroup && primaryID == nil { primaryID = new.id }
        } else if room(input.id)?.isGroup != input.isGroup {
            throw BotError("This conversation no longer exists.")
        }
        edit(input.id) {
            $0.name = name
            $0.avatar = input.avatar
            $0.instructions = instructions
            $0.specialty = input.isGroup || role.isEmpty ? nil : role
            $0.selection = input.isGroup ? .local(.automatic) : input.selection
            $0.members = input.isGroup ? input.members : []
        }
    }

    func duplicate(_ id: UUID) throws -> Room {
        guard let bot = room(id), !bot.isGroup else { throw BotError("Choose a bot to duplicate.") }
        var copy = Room(
            name: String(bot.name.prefix(36)) + " copy", avatar: bot.avatar,
            instructions: bot.instructions, modelID: bot.modelID, localModel: bot.localModel)
        var n = 1
        while rooms.contains(where: { $0.name.key == copy.name.key }) {
            n += 1
            copy.name = String(bot.name.prefix(36)) + " copy \(n)"
        }
        copy.specialty = bot.specialty
        copy.skills = bot.skills.map {
            Skill(name: $0.name, instructions: $0.instructions, enabled: $0.enabled)
        }
        copy.routines = bot.routines.map { source in
            var item = source
            item.enabled = false
            item.checkedThrough = nil
            return item
        }
        return copy
    }

    mutating func remove(_ id: UUID) {
        rooms.removeAll { $0.id == id }
        sharedBrowser?.members.remove(id)
        for index in rooms.indices { rooms[index].members.removeAll { $0 == id } }
        if primaryID == id { primaryID = bots.first?.id }
    }

    mutating func removeModel(_ id: UUID) {
        models.removeAll { $0.id == id }
        for index in rooms.indices where rooms[index].modelID == id {
            rooms[index].selection = .local(.automatic)
        }
    }

    mutating func recover() throws {
        guard schema == 1 else { throw BotError("Open this workspace with a newer version of Open Bot.") }
        guard Set(rooms.map(\.id)).count == rooms.count, Set(models.map(\.id)).count == models.count else {
            throw BotError("This workspace contains conflicting IDs.")
        }
        try validateModelLibrary()
        if let profile = sharedBrowser {
            if room(profile.id) != nil {
                sharedBrowser = nil
            } else {
                let available = Set(bots.filter { !$0.hidden }.map(\.id))
                sharedBrowser?.members.formIntersection(available)
            }
        }
        for index in rooms.indices {
            rooms[index].recover()
        }
    }
}
