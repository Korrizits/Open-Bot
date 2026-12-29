import Foundation

// Recognize only direct, complete requests entered by the owner. A suggested
// action opens a review step. It never grants a permission or performs a write.
enum PhoneRequest: Equatable {
    case today
    case clock(ClockRequest)
    case location
    case home(HomeRequest)
    case reminders
    case contact
    case event
    case newEvent(String)
    case times(MeetingRequest)
    case agenda(PhoneAgenda)
    case lookup(String)
    case mail
    case textMessage(String)
    case remind(String)
    case routine(Routine)

    static func suggest(_ room: Room) -> Self? {
        let draft = room.draft
        let value = draft.text.trimmed
        guard draft.quote == nil, draft.attachments.isEmpty, draft.phoneData == nil, !draft.hasWebSources,
            value.count <= 2_000,
            !value.contains(where: \.isNewline)
        else { return nil }
        if let item = Routine.parse(value) { return .routine(item) }
        guard !room.isGroup else { return nil }
        if let home = HomeRequest.parse(value) { return .home(home) }
        if let clock = ClockRequest.parse(value) { return .clock(clock) }
        if let meeting = MeetingRequest.parse(value) { return .times(meeting) }
        let phrase = value.key.trimmingCharacters(in: CharacterSet(charactersIn: "?.!"))
        let normalized = phrase.replacingOccurrences(of: "’", with: "'")
        switch normalized {
        case "where am i", "get my location", "show my location", "my current location", "/location":
            return .location
        case "show my calendar", "show my calendar today", "what's on my calendar today",
            "what is on my calendar today", "/today":
            return .today
        case "show my reminders", "show open reminders", "list my reminders", "/reminders":
            return .reminders
        case "find a contact", "choose a contact", "/contact": return .contact
        case "new event", "create a calendar event", "/event": return .event
        case "draft an email", "/mail": return .mail
        case "draft a text", "draft a text message", "open messages", "/sms": return .textMessage("")
        case "list my contacts", "show my contacts", "/contacts": return .lookup("")
        default:
            if let request = PhoneAgenda.parse(value) { return .agenda(request) }
            for prefix in [
                "add calendar event ", "create calendar event ", "schedule an event ", "new event ", "/event ",
            ] {
                if value.lowercased().hasPrefix(prefix) {
                    return .newEvent(String(value.dropFirst(prefix.count)).trimmed)
                }
            }
            for prefix in ["find my contact ", "find contact ", "look up contact ", "/contact "] {
                if value.lowercased().hasPrefix(prefix) {
                    return .lookup(String(value.dropFirst(prefix.count)).trimmed)
                }
            }
            for prefix in ["draft a text: ", "draft a text message: ", "/sms "] {
                if value.lowercased().hasPrefix(prefix) {
                    return .textMessage(String(value.dropFirst(prefix.count)).trimmed)
                }
            }
            for prefix in ["remind me to ", "add a reminder to ", "/remind "] {
                if value.lowercased().hasPrefix(prefix) {
                    let title = String(value.dropFirst(prefix.count)).trimmed
                    if !title.isEmpty { return .remind(title) }
                }
            }
            return nil
        }
    }

    var title: String {
        switch self {
        case .clock(.timer): "Review timer"
        case .clock(.alarm): "Review alarm"
        case .location: "Review my location"
        case .home: "Open Apple Home controls"
        case .today: "Review today’s calendar"
        case .reminders: "Review open reminders"
        case .contact: "Choose a contact"
        case .lookup: "Search Contacts"
        case .event, .newEvent: "Review a calendar event"
        case .times: "Find openings"
        case .agenda(let request): "Open \(request.source.rawValue)"
        case .mail: "Open a Mail draft"
        case .textMessage: "Draft in Messages"
        case .remind: "Review a reminder"
        case .routine: "Set up a routine"
        }
    }

    var explanation: String {
        switch self {
        case .home:
            "Choose an accessory on your iPhone. Check its status and confirm each change. Your bot won’t receive your Home data."
        case .agenda(let request):
            request.instruction + " No changes are made until you confirm them on this iPhone."
        case .times(let request):
            "Check your calendar on this iPhone for \(request.length)-minute openings. Only your availability is checked. You can choose a time and add guests in Calendar."
        case .today, .reminders, .contact, .lookup, .location:
            "Choose the information to add to your draft on this iPhone. You can review it before sending anything."
        case .event, .newEvent, .mail, .textMessage, .remind, .clock:
            "No changes are made until you confirm them on this iPhone."
        case .routine:
            "Open Bot can save a reusable prompt and remind you locally. Review and send it when you’re ready."
        }
    }
}

extension Routine {
    static func parse(_ value: String) -> Routine? {
        let dayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let weekdays = dayNames.joined(separator: "|")
        let regex =
            #"^(?:every\s+(day|weekday|weekdays|"# + weekdays
            + #")|(daily|weekdays))\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?:\s*[,.:]\s*|\s+)(.+)$"#
        guard let pattern = try? NSRegularExpression(pattern: regex, options: .caseInsensitive),
            let match = pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        else { return nil }
        func part(_ number: Int) -> String {
            guard let range = Range(match.range(at: number), in: value) else { return "" }
            return String(value[range])
        }
        guard var hour = Int(part(3)), (0...23).contains(hour) else { return nil }
        let minute = Int(part(4)) ?? 0
        guard minute < 60 else { return nil }
        let meridiem = part(5).lowercased()
        if !meridiem.isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (meridiem == "pm" ? 12 : 0)
        }
        let day = (part(1) + part(2)).lowercased()
        let weekday = dayNames.firstIndex(of: day)
        let rule: RepeatRule = weekday != nil ? .weekly : (day.hasPrefix("weekday") ? .weekdays : .daily)
        let prompt = part(6).trimmed
        guard !prompt.isEmpty else { return nil }
        return Routine(
            name: String(prompt.prefix(58)), prompt: prompt, schedule: rule, weekday: (weekday ?? 1) + 1,
            hour: hour, minute: minute, enabled: false)
    }
}
