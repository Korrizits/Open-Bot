import Foundation

struct HomeItem: Equatable, Sendable, Identifiable {
    struct Key: Equatable, Hashable, Sendable {
        let home: UUID
        let accessory: UUID
        let service: UUID
    }
    let id: Key
    let category: HomeRequest.Category
    let home: String
    let room: String
    let accessory: String
    let name: String
    var location: String { [home, room].filter { !$0.isEmpty }.joined(separator: " · ") }

    var title: String {
        if name.isEmpty || name.key == category.rawValue.key || name.key == accessory.key { return accessory }
        return accessory.isEmpty ? name : "\(accessory) · \(name)"
    }

    func matches(_ query: String, category filter: HomeRequest.Category?) -> Bool {
        guard filter == nil || filter == category else { return false }
        let text = [home, room, accessory, name, category.rawValue].joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.localizedStandardContains(String($0))
        }
    }
}

/// A write must satisfy both the app's limits and the accessory's metadata.
/// Each step is relative to the accessory minimum, even when the app accepts
/// a narrower interval. Invalid metadata disables changes, not status reads.
struct HomeControl: Equatable, Sendable {
    let id: UUID
    let property: HomeProperty
    let values: [Double]

    init?(
        id: UUID, property: HomeProperty, minimum: Double? = nil, maximum: Double? = nil,
        step: Double? = nil, allowed: [Double]? = nil
    ) {
        guard let limits = property.limits else { return nil }
        let origin = minimum ?? limits.lowerBound
        let upper = maximum ?? limits.upperBound
        let delta = step ?? (property == .setPoint ? 0.5 : 1.0)
        guard origin.isFinite, upper.isFinite, delta.isFinite, delta > 0, origin <= upper,
            abs(origin) < 1_000_000, abs(upper) < 1_000_000, delta >= 0.01
        else { return nil }
        let lowerBound = max(origin, limits.lowerBound)
        let upperBound = min(upper, limits.upperBound)
        guard lowerBound <= upperBound else { return nil }
        let initial = Int(ceil((lowerBound - origin) / delta - 0.0000001))
        let last = Int(floor((upperBound - origin) / delta + 0.0000001))
        guard initial <= last, last - initial <= 10_000 else { return nil }
        var output: [Double] = []
        for i in initial...last {
            let v = ((origin + Double(i) * delta) * 1_000_000).rounded() / 1_000_000
            if let choices = property.choices {
                guard let index = Int(exactly: v), choices.indices.contains(index) else { continue }
            }
            guard limits.contains(v), v >= origin, v <= upper else { continue }
            if let allowed, !allowed.contains(where: { abs($0 - v) < 0.000001 }) { continue }
            output.append(v)
        }
        guard !output.isEmpty else { return nil }
        self.id = id
        self.property = property
        self.values = output
    }

    func closest(to requested: Double?) -> Double? {
        guard let requested, requested.isFinite else { return nil }
        return values.min { abs(requested - $0) < abs(requested - $1) }
    }
}

struct HomeReading: Identifiable, Equatable, Sendable {
    let id: UUID
    let property: HomeProperty
    let value: Double?
    let control: HomeControl?

    var text: String { property.display(value) }

    func change(to proposed: Double, for item: HomeItem) throws -> HomeChange {
        guard let value, value.isFinite, let control, control.property == property,
            control.values.contains(proposed), proposed != value
        else {
            throw BotError("Refresh the accessory and choose a different supported value.")
        }
        if property.sensitive {
            // Never command a jammed lock, moving door or active alarm.
            guard let choices = property.choices, let index = Int(exactly: value),
                choices.indices.contains(index)
            else {
                throw BotError("Check the accessory in Apple Home before making changes.")
            }
        }
        return HomeChange(item: item, reading: self, target: proposed)
    }
}

/// Bind consent to the precise HomeKit path, characteristic, old state and
/// new value. Re-read the state after authentication and before any write.
struct HomeChange: Equatable, Sendable {
    let item: HomeItem
    let reading: HomeReading
    let target: Double

    func validate(for current: HomeItem, reading latest: HomeReading, authenticated: Bool) throws {
        guard item == current, reading == latest,
            try latest.change(to: target, for: current) == self
        else {
            throw BotError("The accessory changed. Check the latest status and try again.")
        }
        guard !reading.property.sensitive || authenticated else {
            throw BotError("Unlock with Face ID, Touch ID or your passcode first.")
        }
    }

    func receipt(after latest: [HomeReading]) -> String {
        let property = reading.property
        let text = property.display(target)
        let verified = latest.first { $0.id == reading.id && $0.property == property }?.value == target
        if !verified {
            return
                "Apple Home accepted the request for \(item.title) (\(property.rawValue.lowercased()) · \(text)). Check the accessory for its latest status."
        }
        switch property {
        case .power, .lock, .garage:
            return "\(item.title) is \(text.lowercased())."
        default:
            return "\(item.title) · \(property.rawValue) is now \(text)."
        }
    }

    var summary: String {
        "\(item.title) · \(item.location)\n\(reading.property.rawValue) from \(reading.text) to \(reading.property.display(target))"
    }
}
