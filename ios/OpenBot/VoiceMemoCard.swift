import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct MemoFile: FileDocument {
    static let readableContentTypes: [UTType] = [.wav]
    let data: Data
    init(_ audio: MemoRecording) { data = audio.data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw MemoRecording.unavailable }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Only one voice memo is buffered at a time. A new selection cancels
/// pending synthesis as well as playback. No recording permission is used.
@MainActor @Observable final class MemoPlayer {
    private(set) var id: UUID?
    private(set) var audio: MemoRecording?
    private var language: String?
    private(set) var playing = false
    private(set) var position: TimeInterval = 0
    private(set) var rate: Float = 1
    var export: MemoFile?
    var issue: String?
    @ObservationIgnored private var output: AVAudioPlayer?
    @ObservationIgnored private var synthesis: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var hasSession = false
    enum Intent { case play, save, prepare }

    func start(_ post: Post, intent: Intent, language: String? = nil) {
        guard post.showsMemo else { return }
        if post.id == id && self.language == language {
            if audio != nil { perform(intent) } else { clear() }
            return
        }
        clear()
        id = post.id
        self.language = language
        synthesis = Task { [weak self] in
            do {
                let prepared = try await MemoRecording.render(post.text, language: language)
                try Task.checkCancellation()
                guard let self, self.id == post.id else { return }
                self.output = try AVAudioPlayer(data: prepared.data)
                self.output?.enableRate = true
                self.audio = prepared
                self.synthesis = nil
                self.perform(intent)
            } catch {
                guard let self, !Task.isCancelled, self.id == post.id else { return }
                self.clear()
                self.issue = (error as? BotError)?.message ?? MemoRecording.unavailable.message
            }
        }
    }

    private func perform(_ intent: Intent) {
        guard let audio, let output else { return }
        switch intent {
        case .save:
            pause()
            export = MemoFile(audio)
        case .prepare: break
        case .play:
            if playing {
                pause()
                return
            }
            guard UIApplication.shared.applicationState == .active else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio)
                try session.setActive(true)
                hasSession = true
                if position >= audio.duration - 0.03 { seek(to: 0) }
                output.rate = rate
                guard output.play() else { throw MemoRecording.unavailable }
                playing = true
                clock = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(90)) } catch { break }
                        guard let self, self.playing else { return }
                        self.position = output.currentTime
                        if !output.isPlaying {
                            self.pause()
                            self.seek(to: 0)
                            break
                        }
                    }
                }
            } catch {
                pause()
                issue = "Couldn’t play this memo. Check the audio output or try again."
            }
        }
    }

    func changeRate() {
        rate = rate == 1 ? 1.5 : rate == 1.5 ? 2 : rate == 2 ? 0.75 : 1
        output?.rate = rate
    }

    func seek(to seconds: TimeInterval) {
        guard let audio, seconds.isFinite else { return }
        position = min(max(0, seconds), audio.duration)
        output?.currentTime = position
    }

    func pause() {
        clock?.cancel()
        clock = nil
        if playing { output?.pause() }
        playing = false
        if hasSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            hasSession = false
        }
    }

    func clear() {
        synthesis?.cancel()
        synthesis = nil
        pause()
        id = nil
        output = nil
        audio = nil
        position = 0
    }

    func interrupt() {
        if synthesis != nil { clear() } else { pause() }
    }
}

struct MemoPresentation: ViewModifier {
    @Bindable var player: MemoPlayer
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: .hasValue($player.export), document: player.export,
                contentType: .wav, defaultFilename: "Voice memo"
            ) { result in
                if case .failure = result {
                    player.issue = "Couldn’t save this audio. Choose another location."
                }
            }
            .problem($player.issue)
            .onChange(of: phase) { _, state in if state != .active { player.interrupt() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) {
                _ in
                player.interrupt()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) {
                event in
                let reason = event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    player.interrupt()
                }
            }
            .onDisappear { player.clear() }
    }
}

struct VoiceMemoCard: View {
    let post: Post
    let player: MemoPlayer
    let stopReading: () -> Void
    @Environment(Workshop.self) private var app
    @State private var transcript = false
    private var selected: Bool { player.id == post.id }
    private var audio: MemoRecording? { selected ? player.audio : nil }
    private var waiting: Bool { selected && audio == nil }
    private var playing: Bool { selected && player.playing }

    private func time(_ seconds: TimeInterval) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    private func request(_ action: MemoPlayer.Intent) {
        stopReading()
        player.start(post, intent: action, language: app.state.region.language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Button {
                    request(.play)
                } label: {
                    ZStack {
                        Circle().fill(.primary).frame(width: 37, height: 37)
                        Image(systemName: waiting ? "xmark" : playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(uiColor: .systemBackground))
                    }.frame(width: 44, height: 44)
                }.buttonStyle(.plain)
                    .accessibilityLabel(
                        waiting ? "Cancel voice memo" : playing ? "Pause voice memo" : "Play voice memo"
                    )
                    .accessibilityIdentifier("memo.play")
                if let audio {
                    waveform(audio)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(waiting ? "Making audio…" : "Voice memo", systemImage: "waveform")
                            .font(.subheadline.weight(.medium))
                        if waiting {
                            ProgressView().progressViewStyle(.linear)
                        } else {
                            Text("Spoken on this iPhone").font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Menu {
                    if audio == nil {
                        Button("Prepare audio", systemImage: "waveform") { request(.prepare) }
                            .accessibilityIdentifier("memo.prepare")
                    }
                    Button("Save Audio", systemImage: "square.and.arrow.down") { request(.save) }
                        .accessibilityIdentifier("memo.save")
                } label: {
                    Image(systemName: "ellipsis").frame(width: 32, height: 44).contentShape(Rectangle())
                }.disabled(waiting).accessibilityLabel("Voice memo actions")
                    .accessibilityIdentifier("memo.actions")
            }
            HStack {
                Button {
                    transcript.toggle()
                } label: {
                    Label(transcript ? "Hide transcript" : "Transcript", systemImage: "text.alignleft")
                }.accessibilityIdentifier("memo.transcript")
                Spacer()
                if let audio {
                    Text(time(player.position) + " / " + time(audio.duration)).monospacedDigit()
                        .foregroundStyle(.secondary).accessibilityIdentifier("memo.duration")
                    Button {
                        player.changeRate()
                    } label: {
                        Text(player.rate.formatted() + "×").monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 5).background(.quaternary, in: .capsule)
                    }.accessibilityLabel("Playback speed").accessibilityValue(player.rate.formatted())
                        .accessibilityIdentifier("memo.speed")
                }
            }
            .font(.caption.weight(.medium)).buttonStyle(.plain).padding(.horizontal, 6)
            if transcript {
                Divider()
                Text(verbatim: post.text).textSelection(.enabled).padding(.horizontal, 6)
            }
        }
        .padding(10)
        .frame(maxWidth: 322, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 20))
    }

    private func waveform(_ audio: MemoRecording) -> some View {
        GeometryReader { proxy in
            let elapsed = player.position / audio.duration
            let count = CGFloat(audio.levels.count)
            HStack(spacing: 0) {
                ForEach(audio.levels.indices, id: \.self) { index in
                    Capsule().fill(.primary)
                        .frame(
                            width: max(1, proxy.size.width / count - 1.6), height: 3 + audio.levels[index] * 30
                        )
                        .frame(width: proxy.size.width / count)
                        .opacity(Double(index) / Double(audio.levels.count) < elapsed ? 1 : 0.32)
                }
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { touch in
                    player.seek(to: Double(touch.location.x / max(1, proxy.size.width)) * audio.duration)
                })
        }
        .frame(height: 44).accessibilityElement()
        .accessibilityIdentifier("memo.waveform").accessibilityLabel("Playback position")
        .accessibilityValue(time(player.position) + " of " + time(audio.duration))
        .accessibilityAdjustableAction { direction in
            player.seek(to: player.position + (direction == .increment ? 5 : -5))
        }
    }
}
