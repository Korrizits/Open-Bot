import SwiftUI
import UniformTypeIdentifiers

struct ModelFiles: View {
    @Environment(Workshop.self) private var app
    @State private var selecting = false
    @State private var picked: URL?
    @State private var name = ""
    @State private var checksum = ""
    @State private var problem: String?
    @State private var progress: ModelFileStore.Progress?
    @State private var work: Task<Void, Never>?
    @State private var importID: UUID?
    @FocusState private var typing: Bool

    var body: some View {
        Form {
            if !app.state.importedModels.isEmpty {
                Section {
                    ForEach(app.state.importedModels) { file in
                        NavigationLink {
                            ModelFileDetail(file: file)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: file.name).font(.headline)
                                Text(verbatim: "\(file.architecture) · \(file.sizeLabel)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.padding(.vertical, 3)
                        }.accessibilityIdentifier("model.file.row")
                    }
                } header: {
                    Text("On this iPhone")
                } footer: {
                    Text("Tap a model to try it or choose which bots use it.")
                }
            }
            if let source = picked {
                importForm(source)
            } else {
                Section {
                    Button {
                        #if DEBUG && targetEnvironment(simulator)
                            if CommandLine.arguments.contains("--ui-test"),
                                CommandLine.arguments.contains("--model-file-source"),
                                let source = Bundle.main.url(forResource: "qwen", withExtension: "gguf")
                            {
                                choose(source)
                                return
                            }
                        #endif
                        selecting = true
                    } label: {
                        Label("Choose a GGUF file", systemImage: "folder.badge.plus")
                    }.accessibilityIdentifier("model.file.choose")
                } footer: {
                    Text(
                        "Import a private copy of a model you trust. The original stays in Files. Your file provider may need to download it."
                    )
                }
            }
            Section("Compatible files") {
                Label(
                    "Single GGUF v3 instruct model with a supported chat template.", systemImage: "text.bubble")
                Label(
                    "Up to 1.7 GB and 2.1 billion parameters. Try a small Q4_K_M model first.",
                    systemImage: "memorychip")
                Label(
                    "Qwen 2 or 3, Llama, Gemma 2 or 3, or Phi 3. Some variants require more memory or unsupported formats.",
                    systemImage: "cpu")
            }.font(.subheadline)
        }
        .navigationTitle("Local model files").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            if typing { ToolbarItem(placement: .confirmationAction) { Button("Done") { typing = false } } }
        }
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.data]) { result in
            do { choose(try result.get()) } catch {
                problem = "Couldn’t open this file. Check the file provider and try again."
            }
        }
        .onDisappear { work?.cancel() }
        .problem($problem)
    }

    private func choose(_ source: URL) {
        guard source.isFileURL, source.pathExtension.lowercased() == "gguf" else {
            problem = "Choose a model file with the .gguf extension."
            return
        }
        picked = source
        name = String(source.deletingPathExtension().lastPathComponent.prefix(64))
        checksum = ""
    }

    @ViewBuilder
    private func importForm(_ source: URL) -> some View {
        Section {
            Label {
                Text(verbatim: source.lastPathComponent).lineLimit(2)
            } icon: {
                Image(systemName: "doc")
            }
            TextField("Model name", text: $name).focused($typing).accessibilityIdentifier("model.file.name")
            TextField("Publisher SHA-256 (optional)", text: $checksum, axis: .vertical)
                .font(.system(.footnote, design: .monospaced)).lineLimit(1...5)
                .autocorrectionDisabled().textInputAutocapitalization(.never).focused($typing)
                .accessibilityIdentifier("model.file.checksum")
        } header: {
            Text("New local model")
        } footer: {
            Text(
                "Only import models from a trusted source. Open Bot checks file structure and can compare a checksum. These checks cannot guarantee that an unknown file is safe."
            )
        }.disabled(work != nil)
        Section {
            if let progress {
                switch progress {
                case .copying(let bytes, let total):
                    ProgressView("Copying model", value: Double(bytes), total: Double(total))
                case .checking:
                    ProgressView("Checking model…")
                }
                Button("Cancel import", role: .cancel) { work?.cancel() }
                    .accessibilityIdentifier("model.file.cancel")
            } else {
                Button("Import on this iPhone") { start(source) }
                    .disabled(name.trimmed.isEmpty)
                    .accessibilityIdentifier("model.file.import")
                Button("Cancel", role: .cancel) { picked = nil }
            }
        } footer: {
            Text(
                "Keep Open Bot open until the copy finishes. Importing leaves your current bot and provider unchanged."
            )
        }
    }

    private func start(_ source: URL) {
        guard work == nil else { return }
        typing = false
        let id = UUID()
        importID = id
        progress = .copying(0, total: 1)
        work = Task {
            defer {
                importID = nil
                work = nil
                progress = nil
            }
            do {
                try await app.importModel(source, name: name, expectedChecksum: checksum) { state in
                    Task { @MainActor in
                        if importID == id { progress = state }
                    }
                }
                picked = nil
                name = ""
                checksum = ""
            } catch is CancellationError {
                picked = nil
            } catch {
                problem =
                    (error as? BotError)?.message
                    ?? "Couldn’t copy this model. Check Files and available storage."
            }
        }
    }
}
