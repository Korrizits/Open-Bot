import HomeKit
import LocalAuthentication
import Observation
import UIKit

/// A HomeKit session lives only while its sheet is in use. No names, paths
/// or readings are put into the model context, and opening chat alone never
/// creates a manager or requests Home access.
@MainActor @Observable final class HomeKitBridge: NSObject, HMHomeManagerDelegate {
    enum Status: Equatable { case idle, connecting, connected, denied, unavailable }
    private(set) var status = Status.idle
    private(set) var items: [HomeItem] = []
    @ObservationIgnored private var manager: HMHomeManager?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var authentication: LAContext?
    @ObservationIgnored private var version = UUID()

    #if DEBUG && targetEnvironment(simulator)
        @ObservationIgnored private var sample: HomeFixture?
    #endif

    func connect() {
        guard status != .connecting, status != .connected else { return }
        #if DEBUG && targetEnvironment(simulator)
            if CommandLine.arguments.contains("--ui-test") {
                guard CommandLine.arguments.contains("--test-home") else {
                    status = .unavailable
                    return
                }
                let fixture = HomeFixture()
                sample = fixture
                items = fixture.items
                status = .connected
                return
            }
        #endif
        status = .connecting
        if manager == nil {
            manager = HMHomeManager()
            manager?.delegate = self
        }
        refresh()
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, self?.status == .connecting else { return }
            self?.status = .unavailable
        }
    }

    func close() {
        cancel()
        manager?.delegate = nil
        manager = nil
        waiting?.cancel()
        waiting = nil
        items = []
        status = .idle
        loaded = false
        #if DEBUG && targetEnvironment(simulator)
            sample = nil
        #endif
    }

    func cancel() {
        version = UUID()
        authentication?.invalidate()
        authentication = nil
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        let identity = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, let manager = self.manager, ObjectIdentifier(manager) == identity else { return }
            self.loaded = true
            self.refresh()
        }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    func refresh() {
        guard let manager else { return }
        let access = manager.authorizationStatus
        guard access.contains(.authorized) else {
            items = []
            if access.contains(.restricted) || access.contains(.determined) || loaded {
                status = .denied
                cancel()
            }
            return
        }
        guard loaded else { return }
        status = .connected
        waiting?.cancel()
        items = connections().map(\.item).sorted { left, right in
            (left.location + left.title).localizedStandardCompare(right.location + right.title)
                == .orderedAscending
        }
    }

    private struct Endpoint {
        let item: HomeItem
        let service: HMService
        let accessory: HMAccessory
    }

    private func connections() -> [Endpoint] {
        guard let manager, manager.authorizationStatus.contains(.authorized), loaded else { return [] }
        var entries: [Endpoint] = []
        for home in manager.homes {
            for accessory in home.accessories {
                for service in accessory.services {
                    guard let type = HomeRequest.Category(service.serviceType) else { continue }
                    let key = HomeItem.Key(
                        home: home.uniqueIdentifier, accessory: accessory.uniqueIdentifier,
                        service: service.uniqueIdentifier)
                    let item = HomeItem(
                        id: key, category: type, home: home.name, room: accessory.room?.name ?? "",
                        accessory: accessory.name, name: service.name)
                    entries.append(Endpoint(item: item, service: service, accessory: accessory))
                }
            }
        }
        return entries
    }

    private func resolve(_ item: HomeItem) throws -> HMService {
        guard status == .connected, let endpoint = connections().first(where: { $0.item == item }) else {
            throw BotError("Apple Home changed or access ended. Reopen the accessory.")
        }
        guard endpoint.accessory.isReachable else {
            throw BotError("The accessory isn’t responding. Check the connection in Apple Home.")
        }
        return endpoint.service
    }

    /// Refresh the selected service only. A failed characteristic is shown as
    /// unavailable without disabling other readable parts of the accessory.
    func read(_ item: HomeItem) async throws -> [HomeReading] {
        #if DEBUG && targetEnvironment(simulator)
            if let sample { return try sample.read(item) }
        #endif
        let session = version
        let service = try resolve(item)
        let paths = HomePath.available(in: service, category: item.category)
        var readings: [HomeReading] = []
        for path in paths {
            try Task.checkCancellation()
            guard version == session else { throw CancellationError() }
            do { readings.append(try await path.fetch()) } catch { readings.append(path.reading(nil)) }
        }
        guard version == session else { throw CancellationError() }
        _ = try resolve(item)
        return readings
    }

    private func path(for change: HomeChange) throws -> HomePath {
        let service = try resolve(change.item)
        guard
            let path = HomePath.available(in: service, category: change.item.category).first(where: {
                $0.input.uniqueIdentifier == change.reading.id
                    && $0.output?.uniqueIdentifier == change.reading.control?.id
            })
        else { throw BotError("The control changed or is read-only. Refresh the accessory.") }
        return path
    }

    func apply(_ change: HomeChange) async throws {
        let session = version
        #if DEBUG && targetEnvironment(simulator)
            if let sample {
                try sample.apply(change)
                return
            }
        #endif
        _ = try path(for: change)
        var authenticated = false
        if change.reading.property.sensitive {
            let context = LAContext()
            authentication = context
            defer {
                context.invalidate()
                authentication = nil
            }
            authenticated = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Confirm this Apple Home change.\n\(change.summary)")
        }
        try Task.checkCancellation()
        guard session == version else { throw CancellationError() }
        let latest = try await path(for: change).fetch()
        try change.validate(for: change.item, reading: latest, authenticated: authenticated)
        try Task.checkCancellation()
        guard session == version, UIApplication.shared.applicationState == .active,
            UIApplication.shared.isProtectedDataAvailable
        else {
            throw BotError("Keep Open Bot open and your phone unlocked. Check the accessory and try again.")
        }
        let current = try path(for: change)
        guard let output = current.output, current.reading(latest.value) == latest else {
            throw BotError("The control changed. Check the accessory and try again.")
        }
        let number =
            output.characteristicType == HMCharacteristicTypePowerState
            ? NSNumber(value: change.target == 1) : NSNumber(value: change.target)
        // Never retry a write. An error or interruption might have arrived
        // after the accessory received the request.
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            output.writeValue(number) { error in
                if error != nil {
                    completion.resume(
                        throwing: BotError("Couldn’t verify the result. Check Apple Home before trying again."))
                } else {
                    completion.resume()
                }
            }
        }
    }
}

extension HomeRequest.Category {
    fileprivate init?(_ type: String) {
        switch type {
        case HMServiceTypeLightbulb: self = .light
        case HMServiceTypeFan, HMServiceTypeVentilationFan: self = .fan
        case HMServiceTypeOutlet: self = .outlet
        case HMServiceTypeSwitch: self = .toggle
        case HMServiceTypeThermostat: self = .thermostat
        case HMServiceTypeWindowCovering: self = .blinds
        case HMServiceTypeLockMechanism: self = .lock
        case HMServiceTypeGarageDoorOpener: self = .garage
        case HMServiceTypeSecuritySystem: self = .security
        case HMServiceTypeMotionSensor: self = .motion
        case HMServiceTypeContactSensor: self = .contact
        case HMServiceTypeTemperatureSensor: self = .temperature
        case HMServiceTypeHumiditySensor: self = .humidity
        default: return nil
        }
    }
}

@MainActor private struct HomePath {
    let property: HomeProperty
    let input: HMCharacteristic
    let output: HMCharacteristic?

    static func available(in service: HMService, category: HomeRequest.Category) -> [Self] {
        var result: [Self] = []
        func add(_ property: HomeProperty, _ current: String, _ target: String? = nil) {
            guard !result.contains(where: { $0.property == property }),
                let input = service.characteristics.first(where: {
                    $0.characteristicType == current && $0.properties.contains(HMCharacteristicPropertyReadable)
                })
            else { return }
            let output = target.flatMap { requested in
                service.characteristics.first(where: {
                    $0.characteristicType == requested
                        && $0.properties.contains(HMCharacteristicPropertyWritable)
                })
            }
            result.append(Self(property: property, input: input, output: output))
        }
        switch category {
        case .light, .outlet, .toggle, .fan:
            add(.power, HMCharacteristicTypePowerState, HMCharacteristicTypePowerState)
            add(.power, HMCharacteristicTypeActive, HMCharacteristicTypeActive)
            if category == .light {
                add(.brightness, HMCharacteristicTypeBrightness, HMCharacteristicTypeBrightness)
            }
            if category == .fan {
                add(.speed, HMCharacteristicTypeRotationSpeed, HMCharacteristicTypeRotationSpeed)
            }
        case .temperature, .thermostat:
            add(.temperature, HMCharacteristicTypeCurrentTemperature)
            if category == .thermostat {
                add(.setPoint, HMCharacteristicTypeTargetTemperature, HMCharacteristicTypeTargetTemperature)
                add(.humidity, HMCharacteristicTypeCurrentRelativeHumidity)
            }
        case .humidity: add(.humidity, HMCharacteristicTypeCurrentRelativeHumidity)
        case .blinds: add(.position, HMCharacteristicTypeCurrentPosition, HMCharacteristicTypeTargetPosition)
        case .lock:
            add(
                .lock, HMCharacteristicTypeCurrentLockMechanismState,
                HMCharacteristicTypeTargetLockMechanismState)
        case .garage: add(.garage, HMCharacteristicTypeCurrentDoorState, HMCharacteristicTypeTargetDoorState)
        case .security:
            add(
                .security, HMCharacteristicTypeCurrentSecuritySystemState,
                HMCharacteristicTypeTargetSecuritySystemState)
        case .motion: add(.motion, HMCharacteristicTypeMotionDetected)
        case .contact: add(.contact, HMCharacteristicTypeContactState)
        }
        return result
    }

    func reading(_ value: Double?) -> HomeReading {
        let control: HomeControl? = output.flatMap { characteristic in
            let limits = characteristic.metadata
            return HomeControl(
                id: characteristic.uniqueIdentifier, property: property,
                minimum: limits?.minimumValue?.doubleValue, maximum: limits?.maximumValue?.doubleValue,
                step: limits?.stepValue?.doubleValue, allowed: limits?.validValues?.map(\.doubleValue))
        }
        return HomeReading(id: input.uniqueIdentifier, property: property, value: value, control: control)
    }

    func fetch() async throws -> HomeReading {
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            input.readValue { error in
                if error != nil {
                    completion.resume(throwing: BotError("No current reading."))
                } else {
                    completion.resume()
                }
            }
        }
        guard let value = (input.value as? NSNumber)?.doubleValue, value.isFinite else {
            throw BotError("No current reading.")
        }
        return reading(value)
    }
}
