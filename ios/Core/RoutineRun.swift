import Foundation

// Record an immutable link in the transcript. Changing a schedule later must
// not change what ran. Clearing chat also clears its routine history.
struct RoutineReceipt: Codable, Equatable, Sendable {
    var id = UUID()
    let routineID: UUID
    let name: String
    let scheduled: Date?
    let expected: Int
}

struct RoutineHistory: Identifiable, Equatable {
    let receipt: RoutineReceipt
    let request: Post
    let replies: [Post]
    let active: Bool
    var id: UUID { receipt.id }

    var status: Post.Status {
        if replies.contains(where: { $0.status == .failed }) { return .failed }
        if replies.contains(where: { $0.status == .interrupted }) { return .interrupted }
        if replies.count < receipt.expected || replies.contains(where: { $0.status == .streaming }) {
            return active ? .streaming : .interrupted
        }
        return .done
    }
}

extension Room {
    func runs(of routine: UUID, active: Bool = false) -> [RoutineHistory] {
        let tagged = posts.filter { $0.routine?.routineID == routine }
        let replies = Dictionary(grouping: tagged.filter { $0.role != .user }) { $0.routine?.id }
        let latest = active ? posts.last(where: { $0.role == .user && $0.delegation == nil })?.id : nil
        return tagged.reversed().compactMap { question in
            guard question.role == .user, let stamp = question.routine else { return nil }
            return RoutineHistory(
                receipt: stamp, request: question, replies: replies[stamp.id] ?? [],
                active: question.id == latest)
        }
    }
}

extension Routine {
    var isLocal: Bool { runLocally == true }

    var validSchedule: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (1...7).contains(weekday)
            && (timeZoneID == nil || timeZoneID.flatMap(TimeZone.init(identifier:)) != nil)
    }

    func next(after date: Date, calendar source: Calendar = .current) -> Date? {
        guard validSchedule else { return nil }
        var calendar = source
        if let id = timeZoneID, let zone = TimeZone(identifier: id) { calendar.timeZone = zone }
        return dates.compactMap { parts in
            calendar.nextDate(
                after: date, matching: parts, matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        }.min()
    }

    // Catch up only the most recent occurrence on activation or refresh.
    // The cursor is advanced atomically with the outgoing post, before the
    // first token. Relaunches, cancellation and failures never duplicate it.
    func due(at now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled, isLocal, let cursor = checkedThrough, cursor < now else { return nil }
        let recent = now.addingTimeInterval(-8 * 86400)
        var candidate = next(after: max(cursor, recent), calendar: calendar)
        var latest: Date?
        while let occurrence = candidate, occurrence <= now, occurrence > (latest ?? cursor) {
            latest = occurrence
            candidate = next(after: occurrence, calendar: calendar)
        }
        return latest
    }

    mutating func activate(_ value: Bool, now: Date = Date()) {
        enabled = value
        checkedThrough = enabled && isLocal ? now : nil
    }

    func validateLocal(in room: Room, workspace: Workspace) throws {
        guard isLocal else { return }
        guard room.modelID == nil, !room.isGroup, !room.hidden else {
            throw BotError("Automatic runs require a visible bot with an on-device model.")
        }
        var preview = room
        preview.draft = Draft(text: prompt)
        guard PhoneRequest.suggest(preview) == nil, WebIntent.suggest(preview.draft) == nil else {
            throw BotError("Choose a reminder for tasks that need a browser or an iPhone app.")
        }
        let plan = try Turn(preview, in: workspace, draft: preview.draft)
        try plan.checkRoutineCommand()
        guard plan.remote.isEmpty, plan.team == nil else {
            throw BotError("Choose a reminder for tasks that use other bots or online models.")
        }
    }
}

extension Turn {
    fileprivate func checkRoutineCommand() throws {
        if let command {
            if case .clock = command { return }
            guard case .local(let tool, _) = command, tool != .note else {
                throw BotError("Run note, memory, skill or stop commands from the chat.")
            }
        }
    }
}

struct RoutineTurn: Equatable {
    let item: Routine
    let turn: Turn
    let scheduled: Date?
}

extension Workspace {
    func nextRoutineRefresh(now: Date = Date()) -> Date? {
        var earliest: Date?
        for room in rooms where !room.hidden && !room.isGroup && room.modelID == nil {
            for item in room.routines where item.enabled && item.isLocal {
                guard let cursor = item.checkedThrough,
                    (try? item.validateLocal(in: room, workspace: self)) != nil,
                    let next = item.next(after: cursor)
                else { continue }
                let candidate = max(now, next)
                earliest = min(earliest ?? candidate, candidate)
            }
        }
        return earliest
    }
}

struct RoutineRefreshRun {
    let room: UUID
    let receipt: RoutineReceipt
    let token: UUID?
    let task: Task<Void, Never>?
}

extension Workshop {
    func beginRoutineRefresh(now: Date = Date()) throws -> RoutineRefreshRun? {
        guard let id = try runDueRoutine(now: now),
            let receipt = room(id)?.posts.last?.routine
        else { return nil }
        let work = active[id]
        return RoutineRefreshRun(room: id, receipt: receipt, token: work?.token, task: work?.task)
    }

    func refreshStatus(_ run: RoutineRefreshRun) -> Post.Status? {
        room(run.room)?.runs(of: run.receipt.routineID, active: running(run.room))
            .first(where: { $0.id == run.receipt.id })?.status
    }

    func expireRoutineRefresh(_ run: RoutineRefreshRun) {
        guard let token = run.token, active[run.room]?.token == token else { return }
        stop(run.room)
    }

    func prepareRoutine(_ item: Routine, in id: UUID, scheduled: Date? = nil) throws -> RoutineTurn {
        guard var room = state.room(id), room.routines.contains(item) else {
            throw BotError("This routine changed. Reopen it and try again.")
        }
        guard !running(id) else { throw BotError("Wait for this bot to finish or stop its reply first.") }
        let prompt = try item.prompt.checked("a prompt", limit: 6000)
        room.draft = Draft(text: prompt)
        guard PhoneRequest.suggest(room) == nil, WebIntent.suggest(room.draft) == nil else {
            throw BotError("This needs your iPhone or browser. Add the prompt to chat and open it there.")
        }
        let turn = try Turn(room, in: state, draft: room.draft, interactive: scheduled == nil)
        try turn.checkRoutineCommand()
        if scheduled != nil {
            guard item.enabled, item.isLocal, room.modelID == nil, !room.isGroup, !room.hidden,
                turn.remote.isEmpty, turn.team == nil
            else { throw BotError("Automatic runs require a visible bot with an on-device model.") }
        }
        return RoutineTurn(item: item, turn: turn, scheduled: scheduled)
    }

    // No daemon, remote fallback, implicit grants, or edits to the composer.
    // Only a single on-device run starts at a time.
    @discardableResult func runDueRoutine(now: Date = Date()) throws -> UUID? {
        guard active.isEmpty else { return nil }
        for room in state.rooms where !room.isGroup && !room.hidden && room.modelID == nil {
            for item in room.routines where item.enabled && item.isLocal {
                guard let date = item.due(at: now),
                    let request = try? prepareRoutine(item, in: room.id, scheduled: date)
                else { continue }
                try runRoutine(request, now: now)
                return room.id
            }
        }
        return nil
    }
}
