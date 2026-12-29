import SwiftUI

/// A transfer belongs to the app, so leaving Settings does not abandon
/// a partially downloaded file or start a second download on return.
@MainActor @Observable final class OfflineModelDownload {
    static let shared = OfflineModelDownload()
    private(set) var ready = OfflineWeights.shared.installed
    private(set) var progress: WeightProgress?
    private(set) var removing = false
    var problem: String?
    @ObservationIgnored private var transfer: Task<Void, Never>?
    @ObservationIgnored private var token: UUID?

    var busy: Bool { removing || progress != nil }

    func start(cellular: Bool) {
        guard !busy else { return }
        let key = UUID()
        token = key
        progress = .receiving(0)
        problem = nil
        transfer = Task {
            defer {
                if token == key {
                    progress = nil
                    token = nil
                    transfer = nil
                    ready = OfflineWeights.shared.installed
                }
            }
            do {
                try await OfflineWeights.shared.download(cellular: cellular) { [self] update in
                    Task { @MainActor in
                        guard self.token == key, self.progress != .verifying else { return }
                        self.progress = update
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                problem =
                    (error as? BotError)?.message
                    ?? "Couldn’t download Qwen. Check the connection and available space, then try again."
            }
        }
    }

    func cancel() { transfer?.cancel() }

    func remove(in app: Workshop) {
        guard !busy else { return }
        guard app.active.isEmpty else {
            problem = "Wait for active replies to finish before removing a model."
            return
        }
        removing = true
        Task {
            defer {
                removing = false
                ready = OfflineWeights.shared.installed
            }
            do {
                try app.change { workspace in
                    for index in workspace.rooms.indices where workspace.rooms[index].localModel == .qwen15 {
                        workspace.rooms[index].selection = .local(.qwen)
                    }
                }
                try await OfflineWeights.shared.remove()
            } catch {
                problem = "Couldn’t remove the downloaded model. Check this iPhone’s storage."
            }
        }
    }
}

struct OfflineModelRow: View {
    @State private var download = OfflineModelDownload.shared

    var body: some View {
        NavigationLink {
            OfflineModelDetail()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: download.ready ? "cpu" : "arrow.down.circle")
                    .font(.title2).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Text(LocalModel.qwen15.name).font(.headline)
                    switch download.progress {
                    case .receiving(let bytes):
                        ProgressView(value: Double(bytes), total: Double(WeightManifest.qwen15.bytes))
                    case .verifying:
                        Text("Checking file…").font(.subheadline).foregroundStyle(.secondary)
                    case nil:
                        Text(download.ready ? "Downloaded • Offline" : "Optional download • 1.12 GB")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if download.ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }.padding(.vertical, 2)
        }
        .accessibilityIdentifier("models.offline")
    }
}

private struct OfflineModelDetail: View {
    @Environment(Workshop.self) private var app
    @State private var download = OfflineModelDownload.shared
    @State private var confirming = false
    @State private var removing = false
    @State private var cellular = false
    private let size = WeightManifest.qwen15.bytes

    var body: some View {
        Form {
            Section {
                Label("Qwen 2.5 1.5B Instruct", systemImage: "cpu").font(.headline)
                LabeledContent("Storage", value: "1.12 GB")
                LabeledContent("Quantization", value: "Q4_K_M")
                LabeledContent("Runs on", value: "This iPhone")
            } footer: {
                Text(
                    "A larger offline model for longer tasks. Replies may be slower, especially on older phones. The included 0.5B model stays available."
                )
            }

            if let current = download.progress {
                Section {
                    switch current {
                    case .receiving(let bytes):
                        ProgressView(value: Double(bytes), total: Double(size)) {
                            Text("Downloading Qwen")
                        } currentValueLabel: {
                            Text("\(bytes / 1_000_000) of \(size / 1_000_000) MB")
                                .monospacedDigit()
                        }
                    case .verifying:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Checking the downloaded file…")
                        }
                    }
                    Button("Cancel download", role: .cancel) { download.cancel() }
                } footer: {
                    Text("Keep Open Bot open until the download finishes.")
                }
            } else if download.ready {
                Section("Use with a bot") {
                    ForEach(app.state.bots) { bot in
                        Button {
                            do {
                                guard !app.running(bot.id) else {
                                    throw BotError("Wait for this reply to finish.")
                                }
                                try app.selectModel(.local(.qwen15), for: bot.id)
                            } catch { download.problem = error.localizedDescription }
                        } label: {
                            HStack {
                                Portrait(room: bot, size: 34)
                                Text(bot.name)
                                Spacer()
                                if bot.localModel == .qwen15 {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(download.removing)
                    }
                }
                Section {
                    Button("Remove download", role: .destructive) { removing = true }.disabled(
                        download.removing)
                } footer: {
                    Text(
                        "Removing the file switches affected bots to the included Qwen model. Chats, memories and files stay on this iPhone."
                    )
                }
            } else {
                Section {
                    Toggle("Allow cellular data", isOn: $cellular)
                    Button("Download 1.12 GB", systemImage: "arrow.down.circle") { confirming = true }
                        .accessibilityIdentifier("models.offline.start")
                } footer: {
                    Text(
                        "Open Bot downloads this file from Hugging Face and checks its SHA-256 before loading it. Downloading a model never sends your chats or changes your current bot."
                    )
                }
            }
            Section {
                Link(
                    "Model card",
                    destination: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF")!)
                NavigationLink("Licenses") { ModelLicenses() }
            }
        }
        .navigationTitle("Offline model").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Download Qwen from Hugging Face?", isPresented: $confirming, titleVisibility: .visible
        ) {
            Button(cellular ? "Download using available data" : "Download over Wi-Fi") {
                download.start(cellular: cellular)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow 1.12 GB of storage. The model can run without internet once downloaded.")
        }
        .confirmationDialog("Remove the downloaded model?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove and use included Qwen", role: .destructive) { download.remove(in: app) }
        }
        .problem($download.problem)
    }
}
