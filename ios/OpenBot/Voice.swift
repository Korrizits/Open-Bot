import AVFoundation
import Observation
import Speech
import SwiftUI

struct VoiceRequest: Identifiable {
    let id: UUID
    let conversation: Bool
    var thread: UUID?
    let session = UUID()
}

// The audio tap runs off the main actor. This bridge bounds access to the
// speech request and closes the handoff before the audio engine is torn down.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    let request = SFSpeechAudioBufferRecognitionRequest()
    private var open = true

    init() {
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
    }

    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            lock.withLock { if open { request.append(buffer) } }
        }
    }

    func finish() {
        lock.withLock {
            guard open else { return }
            open = false
            request.endAudio()
        }
    }
}

@MainActor @Observable final class SpeechPlayer: NSObject, AVSpeechSynthesizerDelegate {
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var current: ObjectIdentifier?
    @ObservationIgnored private var finished: (() -> Void)?
    private(set) var speaking: UUID?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ post: Post, language: String? = nil, then completion: (() -> Void)? = nil) {
        let previous = speaking
        stop()
        if previous == post.id && completion == nil { return }
        let line = AVSpeechUtterance(string: String(post.text.prefix(18_000)))
        let setting = UserDefaults.standard.float(forKey: "readSpeed")
        line.rate = setting == 0 ? AVSpeechUtteranceDefaultSpeechRate : min(0.62, max(0.36, setting))
        line.voice = AVSpeechSynthesisVoice(language: language ?? AVSpeechSynthesisVoice.currentLanguageCode())
        current = ObjectIdentifier(line)
        speaking = post.id
        finished = completion
        synthesizer.speak(line)
    }

    func stop() {
        current = nil
        speaking = nil
        finished = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.current == identifier else { return }
            let action = self.finished
            self.current = nil
            self.finished = nil
            self.speaking = nil
            action?()
        }
    }
}

@MainActor @Observable private final class ConversationAudio {
    enum Phase: String {
        case requesting = "Getting ready"
        case listening = "Listening"
        case ready = "Review"
        case thinking = "Thinking"
        case speaking = "Speaking"
        case paused = "Paused"
    }

    var phase: Phase = .requesting
    var words = ""
    var issue: String?
    var closed = false
    @ObservationIgnored private var sessionKey: String?
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var listeningTimeout: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var input: AudioFeed?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var player = SpeechPlayer()
    @ObservationIgnored private var request: VoiceRequest?
    @ObservationIgnored private weak var app: Workshop?
    @ObservationIgnored private var ownsGeneration = false

    var canSendNow: Bool {
        guard let request, let app, let room = app.conversation(request.id, at: request.thread),
            room.modelID == nil, !room.isGroup,
            !room.draft.ready, room.draft.quote == nil, !app.running(request.id)
        else { return false }
        return !words.trimmed.isEmpty && (phase == .ready || phase == .listening)
    }

    func start(_ request: VoiceRequest, in app: Workshop) async {
        guard !closed, UIApplication.shared.applicationState != .background else { return }
        phase = .requesting
        self.request = request
        self.app = app
        guard let room = app.conversation(request.id, at: request.thread) else {
            closed = true
            return
        }
        if request.conversation {
            guard !room.isGroup, room.modelID == nil else {
                pause(
                    "Voice chat uses an on-device bot. Select On device, or use dictation and review the message."
                )
                return
            }
            guard !room.draft.ready && room.draft.quote == nil && !app.running(request.id) else {
                pause("Send or clear your draft and finish the current reply before starting voice chat.")
                return
            }
            if room.localModel == .apple, let unavailable = OnDeviceStatus.reason {
                pause(unavailable)
                return
            }
        }
        #if DEBUG && targetEnvironment(simulator)
            if CommandLine.arguments.contains("--ui-test") {
                // UI checks never open the host microphone.
                pause()
                return
            }
        #endif
        guard await AVAudioApplication.requestRecordPermission(), !closed, phase == .requesting else {
            if !closed { pause("Allow microphone access in Settings to use voice.") }
            return
        }
        let authorization = await withCheckedContinuation { next in
            SFSpeechRecognizer.requestAuthorization { next.resume(returning: $0) }
        }
        guard !closed, phase == .requesting else { return }
        guard authorization == .authorized else {
            pause("Allow Speech Recognition in Settings to dictate on this device.")
            return
        }
        issue = nil
        listen()
    }

    func listen() {
        guard let request, !closed else { return }
        guard UIApplication.shared.applicationState != .background else {
            pause("Return to Open Bot and tap to resume.")
            return
        }
        endCapture()
        player.stop()
        let next = UUID()
        token = next
        words = ""
        issue = nil
        guard let recognizer = SFSpeechRecognizer(locale: app?.state.region.locale ?? .autoupdatingCurrent),
            recognizer.supportsOnDeviceRecognition,
            recognizer.isAvailable
        else {
            pause(
                "On-device speech recognition isn’t ready for this language. Check your language in Settings or type a message."
            )
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let feed = AudioFeed()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw BotError("No microphone is available.")
            }
            node.installTap(onBus: 0, bufferSize: 1024, format: format, block: feed.tap())
            self.engine = engine
            self.input = feed
            self.recognizer = recognizer
            task = recognizer.recognitionTask(with: feed.request, resultHandler: Self.callback(self, key: next))
            engine.prepare()
            try engine.start()
            phase = .listening
            if sessionKey == nil {
                sessionKey = ActivityHub.shared.begin(
                    request.conversation ? .voice : .dictation, room: request.id, phase: .listening
                ) {
                    [weak self] send in
                    if send { self?.send() } else { self?.end() }
                }
            }
            ActivityHub.shared.update(sessionKey, phase: .listening)
            listeningTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(56)) } catch { return }
                guard let self, self.token == next else { return }
                self.review()
            }
        } catch {
            pause("The microphone is unavailable. End other recordings and try again.")
        }
    }

    private nonisolated static func callback(_ owner: ConversationAudio, key: UUID)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void
    {
        { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let owner, owner.token == key, owner.phase == .listening else { return }
                if let text { owner.words = text }
                ActivityHub.shared.update(owner.sessionKey, phase: .listening, canSend: owner.canSendNow)
                if failed || isFinal {
                    if !failed, owner.request?.conversation == true, owner.canSendNow,
                        UIApplication.shared.applicationState == .active
                    {
                        owner.send()
                    } else {
                        owner.review()
                    }
                    return
                }
                if owner.request?.conversation == true && !owner.words.trimmed.isEmpty {
                    owner.silence?.cancel()
                    owner.silence = Task { [weak owner] in
                        do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
                        guard let owner, owner.token == key,
                            UIApplication.shared.applicationState == .active
                        else { return }
                        owner.send()
                    }
                }
            }
        }
    }

    func review() {
        endCapture()
        deactivate()
        phase = .ready
        if words.trimmed.isEmpty {
            pause("No speech detected. Tap to try again.")
            return
        }
        ActivityHub.shared.update(sessionKey, phase: .ready, canSend: canSendNow)
    }

    func updateReview() {
        if phase == .ready {
            ActivityHub.shared.update(sessionKey, phase: .ready, canSend: canSendNow)
        }
    }

    func leavingApp() {
        guard !closed else { return }
        if phase == .listening && request?.conversation == false {
            // Background capture is explicit, bounded by the original timer,
            // and allowed only while a real dictation activity is visible.
            if UserDefaults.standard.bool(forKey: "allowBackgroundDictation"),
                ActivityHub.shared.showsDictation(sessionKey)
            {
                return
            }
            review()
        } else if phase != .ready && phase != .paused {
            pause("Return to Open Bot and tap to resume.")
        }
    }

    func send() {
        guard canSendNow, let app, let request else {
            review()
            return
        }
        let id = request.id
        endCapture()
        let current = UUID()
        token = current
        let transcript = words.trimmed
        app.editDraft(id, thread: request.thread) { $0.text = transcript }
        do {
            // Voice cannot approve a network request or send an existing draft.
            let turn = try app.prepare(id, thread: request.thread)
            guard turn.remote.isEmpty else { throw BotError("Review this message in chat.") }
            try app.send(turn)
        } catch {
            pause(error.localizedDescription)
            return
        }
        guard request.conversation else {
            end()
            ActivityHub.shared.followReply(app, room: id)
            return
        }
        phase = .thinking
        ActivityHub.shared.update(sessionKey, phase: .thinking)
        let generation = app.operation(id)
        ownsGeneration = generation != nil
        Task { [weak self] in
            await generation?.value
            guard let self, !self.closed, self.token == current else { return }
            self.ownsGeneration = false
            guard let post = app.conversation(id, at: request.thread)?.posts.last, post.status == .done,
                post.role != .user
            else {
                self.pause("The reply stopped. Check the conversation for details.")
                return
            }
            self.words = post.text
            self.phase = .speaking
            ActivityHub.shared.update(self.sessionKey, phase: .speaking)
            self.player.speak(post, language: app.state.region.language) { [weak self] in self?.listen() }
        }
    }

    func insert() {
        guard let request else { return }
        let transcript = words.trimmed
        app?.editDraft(request.id, thread: request.thread) {
            $0.text += ($0.text.isEmpty ? "" : " ") + transcript
        }
        end()
    }

    func pause(_ explanation: String? = nil) {
        endCapture()
        player.stop()
        if ownsGeneration, let request { app?.stop(request.id) }
        ownsGeneration = false
        phase = .paused
        issue = explanation
        ActivityHub.shared.update(sessionKey, phase: .paused)
        deactivate()
    }

    func end() {
        guard !closed else { return }
        pause()
        closed = true
        ActivityHub.shared.finish(sessionKey)
        sessionKey = nil
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func endCapture() {
        token = UUID()
        silence?.cancel()
        listeningTimeout?.cancel()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        input?.finish()
        task?.cancel()
        engine = nil
        input = nil
        task = nil
        recognizer = nil
    }
}

/// The call belongs to its conversation. Expanding and minimizing the sheet
/// never starts a second listener or tears down a live microphone.
struct VoiceControls: View {
    let request: VoiceRequest
    let close: () -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var audio = ConversationAudio()
    @State private var expanded = false

    var body: some View {
        Group {
            if request.conversation {
                strip
                    .sheet(isPresented: $expanded) {
                        VoicePanel(request: request, audio: audio)
                    }
            } else {
                VoicePanel(request: request, audio: audio)
            }
        }
        .task { await audio.start(request, in: app) }
        .onChange(of: phase) { _, next in if next == .background { audio.leavingApp() } }
        .onChange(of: audio.words) { _, _ in audio.updateReview() }
        .onChange(of: audio.closed) { _, closed in if closed { close() } }
        .onDisappear {
            audio.end()
            close()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            if audio.phase == .listening || audio.phase == .speaking {
                audio.pause("Audio interrupted. Tap to resume.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) {
            update in
            if let reason = update.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                audio.phase == .speaking || audio.phase == .listening || audio.phase == .thinking
            {
                audio.pause("Headphones disconnected. Tap to resume.")
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 6) {
            Button {
                expanded = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "waveform").font(.title3)
                        .symbolEffect(
                            .variableColor.iterative,
                            isActive: audio.phase == .listening || audio.phase == .speaking)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice chat").font(.subheadline.weight(.semibold))
                        Text(verbatim: audio.issue ?? audio.phase.rawValue)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityIdentifier("voice.expand")
            if audio.phase == .requesting {
                ProgressView().frame(width: 42, height: 42)
            } else if audio.phase != .ready {
                let paused = audio.phase == .paused
                Button {
                    if paused { Task { await audio.start(request, in: app) } } else { audio.pause() }
                } label: {
                    Image(systemName: paused ? "mic.fill" : "pause.fill")
                        .frame(width: 44, height: 44).contentShape(Circle())
                }.accessibilityLabel(paused ? "Resume voice chat" : "Pause voice chat")
                    .accessibilityIdentifier("voice.pause")
            }
            Button(role: .destructive) {
                audio.end()
            } label: {
                Image(systemName: "phone.down.fill").font(.subheadline.bold()).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(.red, in: .circle)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("End voice chat").accessibilityIdentifier("voice.end")
        }
        .buttonStyle(.plain).padding(.leading, 15).padding(.trailing, 6).padding(.vertical, 6)
        .glassEffect(.regular, in: .rect(cornerRadius: 24)).padding(.horizontal, 14).padding(.vertical, 6)
    }
}

private struct VoicePanel: View {
    let request: VoiceRequest
    @Bindable var audio: ConversationAudio
    @Environment(Workshop.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 21) {
            Text(request.conversation ? "Voice chat" : "Dictation").font(.headline)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    if request.conversation {
                        Button("Minimize", systemImage: "chevron.down") { dismiss() }
                            .labelStyle(.iconOnly).buttonStyle(.bordered)
                            .accessibilityIdentifier("voice.minimize")
                    }
                }
            Spacer()
            if let room = app.conversation(request.id, at: request.thread) {
                Portrait(room: room, size: 114)
                    .symbolEffect(.pulse, isActive: !reduced && audio.phase == .listening)
                Text(room.name).font(.title2.weight(.semibold))
            }
            Label(audio.phase.rawValue, systemImage: audio.phase == .listening ? "waveform" : "lock.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            if let issue = audio.issue {
                Text(issue).multilineTextAlignment(.center).foregroundStyle(.secondary)
            } else if audio.phase == .ready {
                TextField("Your words", text: $audio.words, axis: .vertical).lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
            } else {
                ScrollView {
                    Text(audio.words.isEmpty ? "Audio and transcription stay on this iPhone." : audio.words)
                        .multilineTextAlignment(.center)
                }
                .frame(maxHeight: 145)
            }
            Spacer()
            if audio.phase == .ready {
                if !request.conversation {
                    Button("Add to chat") { audio.insert() }.buttonStyle(.borderedProminent).disabled(
                        audio.words.trimmed.isEmpty)
                }
                if audio.canSendNow { Button("Send on device") { audio.send() }.buttonStyle(.bordered) }
            }
            HStack(spacing: 30) {
                switch audio.phase {
                case .listening:
                    Button {
                        request.conversation ? audio.pause() : audio.review()
                    } label: {
                        Label(
                            request.conversation ? "Pause" : "Review",
                            systemImage: request.conversation ? "pause" : "stop.fill")
                    }
                case .ready, .paused:
                    Button {
                        Task { await audio.start(request, in: app) }
                    } label: {
                        Label("Try again", systemImage: "mic")
                    }
                case .speaking, .thinking:
                    Button {
                        audio.pause()
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }
                case .requesting: ProgressView()
                }
                Button(role: .destructive) {
                    audio.end()
                } label: {
                    Label(
                        request.conversation ? "End" : "Cancel",
                        systemImage: request.conversation ? "phone.down.fill" : "xmark")
                }
            }
            .buttonBorderShape(.capsule).buttonStyle(.bordered).controlSize(.large)
        }
        .padding(22)
    }
}
