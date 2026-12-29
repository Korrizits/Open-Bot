import Foundation

/// These settings travel with the local workspace. No location permission
/// or network geocoding is needed to answer a question about a time zone.
struct BotRegion: Codable, Equatable, Sendable {
    var timeZoneID: String?
    var languageID: String?
    var includeTime: Bool = false

    static let languages = [
        "ar-SA", "bn-IN", "cs-CZ", "da-DK", "de-DE", "el-GR", "en-GB", "en-US", "es-ES", "es-MX",
        "fi-FI", "fr-CA", "fr-FR", "he-IL", "hi-IN", "hu-HU", "id-ID", "it-IT", "ja-JP", "ko-KR",
        "ms-MY", "nl-NL", "no-NO", "pl-PL", "pt-BR", "pt-PT", "ro-RO", "ru-RU", "sv-SE", "th-TH",
        "tr-TR", "uk-UA", "vi-VN", "zh-CN", "zh-TW",
    ]

    var language: String? {
        guard let languageID, Self.languages.contains(languageID) else { return nil }
        return languageID
    }
    var locale: Locale { language.map(Locale.init(identifier:)) ?? .autoupdatingCurrent }
    var zone: TimeZone { timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .autoupdatingCurrent }
    var label: String { timeZoneID?.replacingOccurrences(of: "_", with: " ") ?? "Automatic" }
    var languageLabel: String {
        guard let language else { return "Automatic" }
        return Locale.autoupdatingCurrent.localizedString(forIdentifier: language) ?? language
    }
    var languageInstruction: String? {
        let english = Locale(identifier: "en_US")
        guard let language, let name = english.localizedString(forIdentifier: language) else { return nil }
        return "Reply in \(name) unless the user asks for a different language."
    }

    func timestamp(at date: Date) -> String? {
        guard includeTime else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "EEEE, yyyy-MM-dd HH:mm 'UTC'xxx"
        return "Current date and time for this conversation: \(formatter.string(from: date))."
    }
}

extension Workspace {
    var region: BotRegion { botRegion ?? BotRegion() }
}

struct ClockQuestion: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case time, date, tomorrow, yesterday }
    let kind: Kind
    let zoneID: String?
    var unknown = false

    private static let zones: [String: String] = {
        var ids = [String: String]()
        let known = TimeZone.knownTimeZoneIdentifiers
        let cities = Dictionary(grouping: known) { identifier in
            String(identifier.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " ").key
        }
        for (city, values) in cities where values.count == 1 { ids[city] = values[0] }
        for zone in known { ids[zone.key] = zone }
        ids["utc"] = "UTC"
        ids["gmt"] = "GMT"
        return ids
    }()

    static func parse(_ value: String) -> Self? {
        guard value.count <= 180, !value.contains(where: \.isNewline) else { return nil }
        let text = value.key.replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: "!? ."))
        switch text {
        case "/time", "what time is it", "what's the time", "what is the time", "what time is it now",
            "what time is it right now", "current time", "tell me the time":
            return Self(kind: .time, zoneID: nil)
        case "/date", "what day is it", "what day of the week is it", "what day is it today",
            "what day is today", "what's today's date", "what is today's date", "what is the date today",
            "what's the date", "what's the date today", "today's date":
            return Self(kind: .date, zoneID: nil)
        case "what day is tomorrow", "what's tomorrow's date", "what date is tomorrow":
            return Self(kind: .tomorrow, zoneID: nil)
        case "what day was yesterday", "what was yesterday's date":
            return Self(kind: .yesterday, zoneID: nil)
        default: break
        }
        for prefix in [
            "what time is it in ", "what's the time in ", "what is the time in ", "time in ",
            "what day is it in ", "what's the date in ", "/time ", "/date ",
        ] where text.hasPrefix(prefix) {
            var key = String(text.dropFirst(prefix.count)).trimmed
            for suffix in [" right now", " now"] where key.hasSuffix(suffix) {
                key = String(key.dropLast(suffix.count)).trimmed
            }
            let zone = zones[key]
            guard
                zone != nil || prefix.hasPrefix("/")
                    || (key.count < 70 && key.allSatisfy({ $0.isLetter || " _/-".contains($0) }))
            else { return nil }
            let kind: Kind = prefix.contains("time") ? .time : .date
            return Self(kind: kind, zoneID: zone, unknown: zone == nil)
        }
        return nil
    }

    func reply(at now: Date, region: BotRegion) -> String {
        guard !unknown else {
            return
                "Use an exact time zone or a city from Settings → Language & time, such as /time Europe/Paris."
        }
        let zone = zoneID.flatMap(TimeZone.init(identifier:)) ?? region.zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let offset = kind == .tomorrow ? 1 : kind == .yesterday ? -1 : 0
        let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let format = DateFormatter()
        format.locale = region.locale
        format.timeZone = zone
        format.dateStyle = .full
        format.timeStyle = kind == .time ? .short : .none
        let name = zone.identifier.replacingOccurrences(of: "_", with: " ")
        return "\(format.string(from: date))\n\(name)"
    }
}
