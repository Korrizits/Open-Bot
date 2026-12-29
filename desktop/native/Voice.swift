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

    func read(_ request: Request, using synthesizer: AVSpeechSynthesizer) {
        synthesizer.delegate = self
        let utterance = AVSpeechUtterance(string: request.text)
        if let key = request.voice, !key.isEmpty {
            utterance.voice = Speaker.choices.first { $0.identifier == key }
        }
        synthesizer.speak(utterance)
        send("speaking")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish("finished")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish("finished")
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
        case "--speak":
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let request = try? JSONDecoder().decode(Speaker.Request.self, from: data), !request.text.isEmpty else { finish("finished") }
            let synth = AVSpeechSynthesizer()
            speech = synth
            speaker.read(request, using: synth)
        default:
            finish("error", "Unknown speech action.")
        }
        withExtendedLifetime((speaker, speech, dictation)) { RunLoop.main.run() }
    }
}
