import AVFoundation
import AlarmKit
import Contacts
import CoreLocation
import EventKit
import Speech
import SwiftUI
import UserNotifications

private enum PhoneService: String, CaseIterable, Identifiable {
    case calendar = "Calendar"
    case reminders = "Reminders"
    case contacts = "Contacts"
    case location = "Location"
    case alarms = "Alarms"
    case microphone = "Microphone"
    case speech = "Speech recognition"
    case camera = "Camera"
    case notifications = "Notifications"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "list.bullet"
        case .contacts: "person.crop.circle"
        case .location: "location"
        case .alarms: "alarm"
        case .microphone: "mic"
        case .speech: "waveform"
        case .camera: "camera"
        case .notifications: "bell"
        }
    }
    var detail: String {
        switch self {
        case .calendar: "Read dates you choose and edit individual events. You confirm changes in Calendar."
        case .reminders: "Pick reminders to share, add or edit a task, check it off or delete it."
        case .contacts:
            "Search the names you allow. You can also choose a single contact without granting this permission."
        case .location:
            "Request a single position while the app is open. Choose how precise it is before adding it to a draft."
        case .alarms: "Create and manage Open Bot alarms and timers. Alerts can ring in Silent mode."
        case .microphone: "Record audio when you start voice chat or dictate a message."
        case .speech: "Transcribe your voice on this iPhone with a supported language."
        case .camera: "Take a photo for a chat and extract readable text on your device."
        case .notifications: "Receive reminders to run a routine on this iPhone."
        }
    }
}

private enum AccessState: String {
    case unknown = "Checking"
    case denied = "Denied"
    case allowed = "Allowed"
    case limited = "Limited"
    case ask = "Not connected"
    case restricted = "Restricted"
}

struct DeviceAccess: View {
    @State private var status: [PhoneService: AccessState] = [:]
    @State private var location = CLLocationManager()
    @State private var selected: PhoneService?
    @State private var home = false
    @State private var busy = false
    @State private var problem: String?
    @Environment(\.openURL) private var open
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                ForEach(PhoneService.allCases) { app in
                    Button {
                        selected = app
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: app.symbol).frame(width: 28)
                            Text(app.rawValue).foregroundStyle(.primary)
                            Spacer()
                            Text((status[app] ?? .unknown).rawValue).font(.subheadline).foregroundStyle(
                                .secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.frame(minHeight: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("device." + app.rawValue)
                }
                Button {
                    home = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "house").frame(width: 28)
                        Text("Apple Home")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.frame(minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("device.home")
            } header: {
                Text("This iPhone")
            } footer: {
                Text(
                    "Open a private chat and tap + to use these apps. Permissions don’t grant a bot background access or give the model control of your phone."
                )
            }
            Section {
                LabeledContent("Device", value: UIDevice.current.model)
                LabeledContent("Software", value: "iOS " + UIDevice.current.systemVersion)
                LabeledContent("Time zone", value: TimeZone.autoupdatingCurrent.identifier)
                LabeledContent("Model routing", value: "On this iPhone")
            }
        }
        .navigationTitle("Connected apps").navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .sheet(isPresented: $home) { HomePanel(request: HomeRequest()) }
        .task(id: phase) { if phase == .active { await reload() } }
        .refreshable { await reload() }
        .alert(selected?.rawValue ?? "Connect", isPresented: .hasValue($selected), presenting: selected) {
            app in
            if status[app] == .ask {
                Button("Allow") { Task { await authorize(app) } }.accessibilityIdentifier("device.allow")
            } else {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { open(url) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { app in
            Text(app.detail)
        }
        .problem($problem)
    }

    private func reload() async {
        for service in PhoneService.allCases { status[service] = access(service) }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: status[.notifications] = .ask
        case .denied: status[.notifications] = .denied
        default: status[.notifications] = .allowed
        }
    }

    private func access(_ item: PhoneService) -> AccessState {
        switch item {
        case .calendar, .reminders:
            switch EKEventStore.authorizationStatus(for: item == .calendar ? .event : .reminder) {
            case .fullAccess: return .allowed
            case .writeOnly: return .limited
            case .notDetermined: return .ask
            case .restricted: return .restricted
            default: return .denied
            }
        case .contacts:
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized: return .allowed
            case .limited: return .limited
            case .notDetermined: return .ask
            case .restricted: return .restricted
            default: return .denied
            }
        case .location:
            switch location.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                return location.accuracyAuthorization == .fullAccuracy ? .allowed : .limited
            case .notDetermined: return .ask
            case .restricted: return .restricted
            default: return .denied
            }
        case .alarms:
            switch AlarmManager.shared.authorizationState {
            case .authorized: return .allowed
            case .notDetermined: return .ask
            default: return .denied
            }
        case .camera, .microphone:
            switch AVCaptureDevice.authorizationStatus(for: item == .camera ? .video : .audio) {
            case .authorized: return .allowed
            case .notDetermined: return .ask
            case .restricted: return .restricted
            default: return .denied
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .allowed
            case .notDetermined: return .ask
            case .restricted: return .restricted
            default: return .denied
            }
        case .notifications: return .unknown
        }
    }

    private func authorize(_ item: PhoneService) async {
        busy = true
        defer { busy = false }
        do {
            switch item {
            case .calendar, .reminders:
                try await AgendaStore.allow(item == .calendar ? .calendar : .reminders, store: EKEventStore())
            case .contacts: _ = try await CNContactStore().requestAccess(for: .contacts)
            case .alarms: _ = try await AlarmManager.shared.requestAuthorization()
            case .location: location.requestWhenInUseAuthorization()
            case .microphone: _ = await AVAudioApplication.requestRecordPermission()
            case .speech:
                _ = await withCheckedContinuation { next in
                    SFSpeechRecognizer.requestAuthorization { next.resume(returning: $0) }
                }
            case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
            case .notifications:
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            }
        } catch { problem = error.localizedDescription }
        await reload()
    }
}
