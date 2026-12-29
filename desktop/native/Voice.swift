// One recognition or synthesis turn per process. Never write microphone data to disk.
import AVFoundation
import Foundation
import Speech

struct Event: Encodable {
    var state: String
    var text: String = ""
}

func send(_ state: String, _ text: String = "") {
    if var data = try? JSONEncoder().encode(Event(state: state, text: text)) {
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}

func finish(_ state: String, _ message: String = "") -> Never {
    send(state, message)
    exit(EXIT_SUCCESS)
}

final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    struct Request: Decodable {
        let text: String
        let voice: String?
    }

    static var choices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isPersonalVoice) && $0.identifier.hasPrefix("com.apple.")
        }
    }

    func utterance(_ request: Request) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: request.text)
        if let key = request.voice, !key.isEmpty {
            utterance.voice = Speaker.choices.first { $0.identifier == key }
        }
        return utterance
    }

    func read(_ request: Request, using synthesizer: AVSpeechSynthesizer) {
        synthesizer.delegate = self
        synthesizer.speak(utterance(request))
        send("speaking")
    }

    // The chat player manages pause, speed and seeking. Return one bounded
    // mono WAV clip over stdout without opening an audio device or a file.
    func render(_ request: Request, using synthesizer: AVSpeechSynthesizer) {
        let clip = SpeechClip()
        synthesizer.write(utterance(request)) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { exit(EXIT_FAILURE) }
            clip.append(pcm)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish("finished")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish("finished")
    }
}

final class SpeechClip {
    private var samples = [Int16]()
    private var rate: UInt32 = 0

    func append(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength)
        if count == 0 { finishClip() }
        let sampleRate = UInt32(buffer.format.sampleRate)
        guard sampleRate > 0, rate == 0 || rate == sampleRate,
              samples.count + count <= 7_500_000 else { exit(EXIT_FAILURE) }
        rate = sampleRate
        let stride = buffer.stride
        if let channel = buffer.int16ChannelData?[0] {
            for i in 0..<count { samples.append(channel[i * stride]) }
        } else if let channel = buffer.floatChannelData?[0] {
            for i in 0..<count {
                let value = max(-1, min(1, channel[i * stride]))
                samples.append(Int16((value * 32767).rounded()))
            }
        } else {
            exit(EXIT_FAILURE)
        }
    }

    private func finishClip() -> Never {
        guard !samples.isEmpty else { exit(EXIT_FAILURE) }
        var wav = Data("RIFF".utf8)
        func put(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        put(bytes + 36)
        wav.append(Data("WAVEfmt ".utf8))
        put(16)
        wav.append(contentsOf: [1, 0, 1, 0]) // Linear PCM, one channel
        put(rate)
        put(rate * 2)
        wav.append(contentsOf: [2, 0, 16, 0]) // Two bytes per frame
        wav.append(Data("data".utf8))
        put(bytes)
        samples.withUnsafeBytes { wav.append(contentsOf: $0) }
        FileHandle.standardOutput.write(wav)
        exit(EXIT_SUCCESS)
    }
}

final class Dictation {
    private let engine = AVAudioEngine()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var transcript = ""
    private var silence: DispatchWorkItem?

    func requestAccess() {
        guard let service = SFSpeechRecognizer(locale: .current), service.supportsOnDeviceRecognition else {
            finish("error", "On-device recognition is unavailable for this language. Type your message or change your Mac’s dictation language.")
        }
        recognizer = service
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                finish("error", "Allow Speech Recognition in System Settings under Privacy & Security.")
            }
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                guard allowed else {
                    finish("error", "Allow microphone access for Open Bot in System Settings.")
                }
                DispatchQueue.main.async { self.begin(service) }
            }
        }
    }

    private func begin(_ service: SFSpeechRecognizer) {
        guard service.isAvailable else {
            finish("error", "On-device recognition is unavailable right now.")
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            finish("error", "Connect a microphone and select it in Sound settings.")
        }
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let bufferRequest = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            bufferRequest.append(buffer)
        }
        service.queue = .main
        task = service.recognitionTask(with: request) { result, error in
            if let result {
                self.transcript = result.bestTranscription.formattedString
                send("partial", self.transcript)
                if result.isFinal { self.complete() }
                self.silence?.cancel()
                let close = DispatchWorkItem { self.complete() }
                self.silence = close
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: close)
            }
            if error != nil {
                if !self.transcript.isEmpty { self.complete() }
                finish("error", "Couldn’t hear speech. Check your microphone and on-device dictation settings.")
            }
        }
        do {
            engine.prepare()
            try engine.start()
            send("listening")
            DispatchQueue.main.asyncAfter(deadline: .now() + 55) { self.complete() }
        } catch {
            finish("error", "The microphone could not start. Select a different input device.")
        }
    }

    private func complete() -> Never {
        engine.stop()
        request.endAudio()
        finish("result", transcript)
    }
}

@main
struct Voice {
    static func main() {
        let speaker = Speaker()
        var speech: AVSpeechSynthesizer?
        let dictation = Dictation()
        switch CommandLine.arguments.dropFirst().first {
        case "--check":
            // This path does not prompt for permission or start audio.
            let ready = SFSpeechRecognizer(locale: .current)?.supportsOnDeviceRecognition == true
            finish("available", ready ? "on-device" : "text-only")
        case "--listen":
            dictation.requestAccess()
        case "--voices":
            let values = Speaker.choices.map {
                ["id": $0.identifier, "name": $0.name, "language": $0.language]
            }
            if let data = try? JSONEncoder().encode(values) {
                FileHandle.standardOutput.write(data)
            }
            return
        case "--speak", "--render":
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let request = try? JSONDecoder().decode(Speaker.Request.self, from: data), !request.text.isEmpty else { finish("finished") }
            let synth = AVSpeechSynthesizer()
            speech = synth
            if CommandLine.arguments[1] == "--render" {
                speaker.render(request, using: synth)
            } else {
                speaker.read(request, using: synth)
            }
        default:
            finish("error", "Unknown speech action.")
        }
        withExtendedLifetime((speaker, speech, dictation)) { RunLoop.main.run() }
    }
}
