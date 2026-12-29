import CoreLocation
import SwiftUI

@MainActor @Observable private final class PositionReader: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var timeout: Task<Void, Never>?
    private var requesting = false
    private(set) var waiting = false
    private(set) var denied = false
    private(set) var position: Position?
    private(set) var issue: String?

    func start() {
        guard !waiting else { return }
        issue = nil
        waiting = true
        denied = false
        position = nil
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        waiting = false
        requesting = false
        manager.stopUpdatingLocation()
        manager.delegate = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waiting else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requesting else { return }
            requesting = true
            manager.requestLocation()
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(18)) } catch { return }
                self?.issue = "Couldn’t get a recent position. Try again where you have a clearer signal."
                self?.stop()
            }
        case .denied, .restricted:
            denied = true
            issue = "Allow location access while using Open Bot in iPhone Settings."
            stop()
        case .notDetermined: break
        @unknown default:
            issue = "Location is unavailable on this device."
            stop()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations values: [CLLocation]) {
        guard waiting else { return }
        for value in values.reversed() {
            let coords = value.coordinate
            if let latest = Position(
                latitude: coords.latitude, longitude: coords.longitude,
                accuracy: value.horizontalAccuracy, sampled: value.timestamp)
            {
                position = latest
                break
            }
        }
        if position == nil { issue = "Couldn’t get a recent position. Try again." }
        stop()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard waiting else { return }
        issue = "Couldn’t get your position. Check Location Services and try again."
        stop()
    }
}

struct LocationEditor: View {
    let add: (String) -> Void
    @State private var reader = PositionReader()
    @State private var rounded = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if reader.waiting {
                        ProgressView("Finding your location…")
                    } else {
                        Button {
                            reader.start()
                        } label: {
                            Label(
                                reader.position == nil ? "Use current location" : "Refresh location",
                                systemImage: "location.fill")
                        }.accessibilityIdentifier("location.read")
                    }
                    if let issue = reader.issue {
                        Text(issue).foregroundStyle(.secondary)
                        if reader.denied {
                            Button("Open Settings") { open(URL(string: UIApplication.openSettingsURLString)!) }
                        }
                    }
                } footer: {
                    Text(
                        "Open Bot checks once. Your position stays on this phone unless you choose to share it."
                    )
                }
                if let position = reader.position {
                    Section {
                        Text(verbatim: position.text(rounded: rounded)).font(.title3.monospacedDigit())
                            .textSelection(.enabled).accessibilityIdentifier("location.value")
                        LabeledContent(
                            "Measured at", value: position.sampled.formatted(date: .omitted, time: .standard))
                        LabeledContent(
                            "Reported accuracy",
                            value: "±\(position.accuracy.formatted(.number.precision(.fractionLength(0)))) m")
                        Toggle("Round to two decimals", isOn: $rounded)
                        Button("Add to draft") {
                            add(
                                "My location at "
                                    + position.sampled.formatted(date: .abbreviated, time: .shortened)
                                    + "\n" + position.text(rounded: rounded))
                        }.accessibilityIdentifier("location.add")
                    } header: {
                        Text("Review coordinates")
                    } footer: {
                        Text(
                            "Rounding hides some detail. The result can still identify your neighborhood. Review the draft before sending it."
                        )
                    }
                }
            }
            .navigationTitle("My location").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
            .onDisappear { reader.stop() }
        }
    }
}
