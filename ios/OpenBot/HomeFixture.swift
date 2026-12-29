#if DEBUG && targetEnvironment(simulator)
    import Foundation

    // Deliberately no HomeKit or LocalAuthentication objects in UI tests.
    @MainActor final class HomeFixture {
        let items: [HomeItem]
        private var readings: [HomeItem.Key: [HomeReading]] = [:]

        init() {
            let house = UUID()
            func item(_ name: String, room: String, kind: HomeRequest.Category) -> HomeItem {
                HomeItem(
                    id: .init(home: house, accessory: UUID(), service: UUID()), category: kind,
                    home: "Pine House", room: room, accessory: name, name: kind.rawValue)
            }
            func setting(_ kind: HomeProperty, _ value: Double) -> HomeReading {
                HomeReading(
                    id: UUID(), property: kind, value: value, control: HomeControl(id: UUID(), property: kind))
            }
            let lamp = item("Reading lamp", room: "Study", kind: .light)
            let thermostat = item("Downstairs", room: "Hall", kind: .thermostat)
            let lock = item("Front door", room: "Entry", kind: .lock)
            let sensor = item("Weather", room: "Porch", kind: .temperature)
            items = [lamp, thermostat, lock, sensor]
            readings[lamp.id] = [setting(.power, 0), setting(.brightness, 65)]
            readings[thermostat.id] = [setting(.temperature, 22), setting(.setPoint, 20.5)]
            readings[lock.id] = [setting(.lock, 1)]
            readings[sensor.id] = [setting(.temperature, 17)]
        }

        func read(_ item: HomeItem) throws -> [HomeReading] {
            guard items.contains(item), let list = readings[item.id] else {
                throw BotError("Unknown accessory.")
            }
            return list
        }

        func apply(_ change: HomeChange) throws {
            var list = try read(change.item)
            guard let i = list.firstIndex(where: { $0.id == change.reading.id }) else {
                throw BotError("Unknown control.")
            }
            let original = list[i]
            try change.validate(for: change.item, reading: original, authenticated: false)
            list[i] = HomeReading(
                id: original.id, property: original.property, value: change.target, control: original.control)
            readings[change.item.id] = list
        }
    }
#endif
