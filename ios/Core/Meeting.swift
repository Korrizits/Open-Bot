import Foundation

struct MeetingRequest: Codable, Equatable, Sendable {
    enum Window: String, Codable { case day, morning, afternoon }
    let title: String
    let length: Int
    let range: AgendaRange
    let window: Window

    // Capture only prompts with an explicit day/window. Do not turn a
    // question about someone else's availability into a calendar operation.
    static func parse(_ raw: String) -> Self? {
        let clean = raw.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
        guard clean.count <= 360, !clean.contains(where: \.isNewline) else { return nil }
        let pattern =
            #"^(?:(?:book|schedule|find)\s+(?:(?:a|an)\s+)?(?:(\d{1,3})[\s-]*(?:minutes?|mins?|m)\s+)?(.{1,110}?)|when am i free|/slots)\s+(today|tomorrow|this week|next week)(?:[.,]?\s+(?:(?:prefer|in the)\s+)?(morning|afternoon)s?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean))
        else { return nil }
        func part(_ number: Int) -> String {
            guard let range = Range(match.range(at: number), in: clean) else { return "" }
            return String(clean[range]).trimmed
        }
        let length = Int(part(1)) ?? 30
        guard (5...180).contains(length) else { return nil }
        let name = part(2)
        let phrases = [
            "meeting", "intro", "call", "appointment", "catch-up", "check-in", "sync", "session",
            "chat", "interview", "time", "free time", "open time", "free slots", "a time", "time to meet",
            "slot",
        ]
        guard name.isEmpty || phrases.contains(where: { name.key == $0 || name.key.hasPrefix($0 + " with ") })
        else { return nil }
        let range: AgendaRange =
            switch part(3).key {
            case "next week": .nextWeek
            case "this week": .week
            case "tomorrow": .tomorrow
            default: .day
            }
        let title =
            name.isEmpty
                || ["free slots", "slot", "time", "free time", "open time", "time to meet"].contains(name.key)
            ? "Meeting" : name.prefix(1).uppercased() + name.dropFirst()
        return Self(title: title, length: length, range: range, window: Window(rawValue: part(4).key) ?? .day)
    }

    func propose(around now: Date, busy: [DateInterval], calendar: Calendar = .current) throws -> MeetingOptions
    {
        let span = try range.span(around: now, calendar: calendar)
        guard (5...180).contains(length) else { throw BotError("Choose a duration from 5 to 180 minutes.") }
        let startHour = window == .afternoon ? 13 : 9
        let endHour = window == .morning ? 12 : 17
        var first: [Date] = []
        var extra: [Date] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: span.start), day < span.end else {
                break
            }
            if (range == .week || range == .nextWeek) && calendar.isDateInWeekend(day) { continue }
            guard let opening = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: day),
                let closing = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: day)
            else { continue }
            var count = 0
            var start = opening
            while start < closing && count < 3 {
                let end = start.addingTimeInterval(TimeInterval(length * 60))
                if end > closing { break }
                if start > now, Self.isFree(from: start, to: end, busy: busy) {
                    if count == 0 { first.append(start) } else { extra.append(start) }
                    count += 1
                    start = start.addingTimeInterval(TimeInterval(((length + 14) / 15) * 900))
                } else {
                    start = start.addingTimeInterval(900)
                }
            }
            if first.count == 3 { break }
        }
        return MeetingOptions(request: self, starts: Array((first + extra).prefix(3)).sorted())
    }

    static func isFree(from start: Date, to end: Date, busy: [DateInterval]) -> Bool {
        start < end && !busy.contains { $0.start < end && $0.end > start }
    }
}

struct MeetingOptions: Codable, Equatable, Sendable {
    let request: MeetingRequest
    let starts: [Date]
    var saved: Bool = false

    var summary: String {
        if saved { return "Added the event to Calendar." }
        if starts.isEmpty { return "I couldn’t find a free time in that window. Try another day or duration." }
        if starts.count == 1 { return "I found one opening. Review it in Calendar." }
        return "I found \(starts.count) openings. Pick one to review in Calendar."
    }

    func appointment(_ date: Date, now: Date, busy: [DateInterval]) throws -> DateInterval {
        let end = date.addingTimeInterval(TimeInterval(request.length) * 60)
        guard !saved, date > now, starts.contains(date), (5...180).contains(request.length),
            MeetingRequest.isFree(from: date, to: end, busy: busy)
        else { throw BotError("That opening is no longer available. Check your calendar again.") }
        return DateInterval(start: date, end: end)
    }
}

extension Workshop {
    func showOpenings(_ options: MeetingOptions, in id: UUID, original: Draft, thread: UUID? = nil) throws {
        guard let room = conversation(id, at: thread), !room.hidden, !room.isGroup, !running(id),
            room.draft == original,
            PhoneRequest.suggest(room) == .times(options.request)
        else { throw BotError("The conversation changed. Check the request again.") }
        try change { state in
            state.edit(id) { chat in
                chat.posts.append(
                    Post(role: .user, text: original.text.trimmed, privateCommand: true, threadID: thread))
                chat.posts.append(
                    Post(
                        role: .local, text: options.summary, privateCommand: true, meeting: options,
                        threadID: thread))
                chat[draftFor: thread] = Draft()
                chat.updated = Date()
            }
        }
    }

    func updateOpenings(_ fresh: MeetingOptions, replacing previous: MeetingOptions, in id: UUID, post: UUID)
        throws
    {
        guard let room = room(id), !room.hidden, !room.isGroup, previous.request == fresh.request,
            !previous.saved, let index = room.posts.firstIndex(where: { $0.id == post }),
            room.posts[index].meeting == previous
        else { throw BotError("This choice changed. Check your latest options.") }
        try change { state in
            state.edit(id) { chat in
                chat.posts[index].meeting = fresh
                chat.posts[index].text = fresh.summary
            }
        }
    }
}
