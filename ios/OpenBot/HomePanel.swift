import SwiftUI

struct HomePanel: View {
    let request: HomeRequest
    let receipt: ((String) -> Void)?
    @State private var bridge = HomeKitBridge()
    @State private var query: String
    @State private var category: HomeRequest.Category?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var open

    init(request: HomeRequest, receipt: ((String) -> Void)? = nil) {
        self.request = request
        self.receipt = receipt
        _query = State(initialValue: request.query)
        _category = State(initialValue: request.category)
    }

    private var matches: [HomeItem] {
        bridge.items.filter { $0.matches(query, category: category) }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch bridge.status {
                case .idle, .denied, .unavailable: introduction
                case .connecting: ProgressView("Connecting to Apple Home")
                case .connected: list
                }
            }
            .navigationTitle("Apple Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("homeKit.done")
                }
            }
        }
        .onChange(of: phase) { _, current in
            if current == .background { bridge.close() }
            if current == .active { bridge.refresh() }
        }
        .onDisappear { bridge.close() }
    }

    private var introduction: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 32)
                Image(systemName: "house.fill").font(.system(size: 44)).foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(bridge.status == .idle ? "Use Apple Home" : "Apple Home is unavailable")
                    .font(.title2.bold())
                if bridge.status == .idle {
                    Text(
                        "Find an accessory by name or room, check its status and confirm changes here on your iPhone."
                    )
                    Text(
                        "Accessory details stay out of model requests. Locks, garage doors and security systems also require Face ID, Touch ID or your passcode."
                    )
                    .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(
                        "Check Home data in Settings, your Apple Account and the HomeKit capability in your signed app. Some sideloaded builds don’t have this permission."
                    )
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { open(url) }
                    }
                }
                Button {
                    bridge.connect()
                } label: {
                    Text(bridge.status == .idle ? "Connect Apple Home" : "Try again")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .accessibilityIdentifier("homeKit.connect")
            }.padding(28).frame(maxWidth: 480).multilineTextAlignment(.center)
        }
    }

    private var list: some View {
        List {
            Section {
                Picker("Type", selection: $category) {
                    Text("All accessories").tag(HomeRequest.Category?.none)
                    ForEach(HomeRequest.Category.allCases, id: \.self) { choice in
                        Text(choice.rawValue).tag(Optional(choice))
                    }
                }
                if category != nil || !query.isEmpty {
                    Button("Clear filters") {
                        query = ""
                        category = nil
                    }
                    .accessibilityIdentifier("homeKit.reset")
                }
            }
            Section {
                ForEach(matches) { item in
                    NavigationLink {
                        AccessoryDetails(
                            bridge: bridge, item: item,
                            suggested: item.matches(request.query, category: request.category)
                                ? request.suggestion : nil,
                            receipt: receipt)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: item.title)
                                Text(verbatim: item.location).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: item.category.symbol)
                        }
                    }
                    .accessibilityIdentifier("homeKit.item." + item.title)
                }
                if matches.isEmpty {
                    ContentUnavailableView(
                        bridge.items.isEmpty ? "No supported accessories" : "No matches",
                        systemImage: "house",
                        description: Text(
                            bridge.items.isEmpty
                                ? "Add an accessory in Apple Home." : "Try another room or clear the filters."))
                }
            } footer: {
                Text("Choose an accessory to check its current status. Pull down to refresh the list.")
            }
        }
        .searchable(text: $query, prompt: "Home, room or accessory")
        .refreshable { bridge.refresh() }
    }
}

private struct AccessoryDetails: View {
    let bridge: HomeKitBridge
    let item: HomeItem
    let suggested: HomeSetting?
    let receipt: ((String) -> Void)?
    @State private var readings: [HomeReading] = []
    @State private var pending: HomeChange?
    @State private var inProgress = false
    @State private var issue: String?
    @State private var result: String?
    @State private var work: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Label(item.location, systemImage: item.category.symbol)
                if readings.isEmpty && inProgress { ProgressView("Checking status") }
                if let result {
                    Label(result, systemImage: "checkmark.circle").foregroundStyle(.green)
                        .accessibilityIdentifier("homeKit.receipt")
                }
                if let issue {
                    Text(issue).foregroundStyle(.secondary).accessibilityIdentifier("homeKit.issue")
                }
            }
            ForEach(readings) { reading in
                HomeControlEditor(
                    reading: reading,
                    suggestion: result == nil && suggested?.property == reading.property
                        ? suggested?.value : nil,
                    propose: { propose($0, for: reading) }
                )
                .id(reading.id.uuidString + reading.text)
            }
            if let receipt, readings.contains(where: { $0.value != nil }) {
                Section {
                    Button("Keep status in chat") {
                        let detail = readings.map { "\($0.property.rawValue) · \($0.text)" }.joined(
                            separator: "\n")
                        receipt("\(item.title) · \(item.location)\n\(detail)")
                        dismiss()
                    }.accessibilityIdentifier("homeKit.status")
                } footer: {
                    Text("This saves a private receipt on your phone. The model won’t receive it.")
                }
            }
        }
        .disabled(inProgress)
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(inProgress)
        .interactiveDismissDisabled(inProgress)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    work = Task { await load() }
                }
                .accessibilityIdentifier("homeKit.refresh")
                .disabled(inProgress)
            }
        }
        .task { await load() }
        .onDisappear {
            work?.cancel()
            bridge.cancel()
        }
        .alert("Change this accessory?", isPresented: .hasValue($pending), presenting: pending) { change in
            Button(change.reading.property.sensitive ? "Authenticate and change" : "Confirm change") {
                work = Task { await apply(change) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(verbatim: change.summary)
        }
    }

    private func propose(_ target: Double, for reading: HomeReading) {
        do {
            issue = nil
            pending = try reading.change(to: target, for: item)
        } catch { issue = error.localizedDescription }
    }

    private func load() async {
        guard !inProgress else { return }
        inProgress = true
        defer { inProgress = false }
        issue = nil
        readings = []
        do {
            let latest = try await bridge.read(item)
            try Task.checkCancellation()
            readings = latest
            if latest.isEmpty { issue = "No readable controls for this accessory." }
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func apply(_ change: HomeChange) async {
        guard !inProgress else { return }
        result = nil
        issue = nil
        inProgress = true
        do {
            try await bridge.apply(change)
            inProgress = false
            if !Task.isCancelled { await load() }
            let message = change.receipt(after: Task.isCancelled ? [] : readings)
            result = message
            receipt?(message)
        } catch {
            inProgress = false
            if !Task.isCancelled {
                issue = error.localizedDescription
                readings = []
            }
        }
    }
}

private struct HomeControlEditor: View {
    let reading: HomeReading
    let suggestion: Double?
    let propose: (Double) -> Void
    @State private var selected: Int?
    private var property: HomeProperty { reading.property }

    var body: some View {
        Section {
            LabeledContent(property.rawValue, value: reading.text)
                .accessibilityIdentifier("homeKit.read." + property.rawValue)
            if let control = reading.control, let value = reading.value {
                if let choices = property.choices {
                    if let current = Int(exactly: value), choices.indices.contains(current) {
                        ForEach(control.values.filter { $0 != value }, id: \.self) { action in
                            Button {
                                propose(action)
                            } label: {
                                HStack {
                                    Text("Set to \(property.display(action))")
                                    Spacer()
                                    if suggestion == action { Image(systemName: "sparkle") }
                                    if property.sensitive { Image(systemName: "lock.shield") }
                                }.contentShape(Rectangle())
                            }.accessibilityIdentifier("homeKit.set." + property.display(action))
                        }
                    } else {
                        Text("Check the accessory in Apple Home before making changes.").foregroundStyle(
                            .secondary)
                    }
                } else {
                    picker(control, current: value)
                }
            }
        } footer: {
            if property.sensitive {
                Text("You’ll confirm and authenticate on this iPhone before anything changes.")
            }
        }
    }

    @ViewBuilder private func picker(_ control: HomeControl, current: Double) -> some View {
        let values = control.values
        let fallback = control.closest(to: suggestion ?? current) ?? current
        let index = min(selected ?? values.firstIndex(of: fallback) ?? 0, values.count - 1)
        let target = values[index]
        if values.count > 1 {
            Stepper(value: Binding(get: { index }, set: { selected = $0 }), in: 0...(values.count - 1)) {
                Text("Set to \(property.display(target))")
            }
            Slider(
                value: Binding(get: { Double(index) }, set: { selected = Int($0.rounded()) }),
                in: 0...Double(values.count - 1), step: 1
            )
            .accessibilityLabel(property.rawValue)
            .accessibilityValue(property.display(target))
        }
        Button("Review \(property.display(target))") { propose(target) }
            .disabled(target == current)
            .accessibilityIdentifier("homeKit.adjust." + property.rawValue)
    }
}
