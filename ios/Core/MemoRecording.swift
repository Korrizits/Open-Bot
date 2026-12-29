import AVFoundation
import Foundation

/// A single mono voice note. Keep PCM in memory until the listener
/// explicitly exports a WAV. Neither synthesis nor playback uses the mic.
struct MemoRecording: Sendable {
    let data: Data
    let duration: TimeInterval
    let levels: [Double]

    static let maximumSeconds = 300
    static let unavailable = BotError(
        "This voice couldn’t create audio. Try another voice in iPhone Settings or use Read aloud.")

    @MainActor static func render(_ text: String, language: String? = nil) async throws -> MemoRecording {
        let line = try text.checked("a shorter voice memo", limit: VoiceMemo.characterLimit)
        try Task.checkCancellation()
        let speaker = AVSpeechSynthesizer()
        let message = AVSpeechUtterance(string: line)
        message.voice = AVSpeechSynthesisVoice(
            language: language ?? AVSpeechSynthesisVoice.currentLanguageCode())
        let sink = MemoBuffers()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            sink.fail(unavailable)
        }
        defer {
            timeout.cancel()
            speaker.stopSpeaking(at: .immediate)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { completion in
                sink.start(completion)
                if Task.isCancelled {
                    sink.fail(CancellationError())
                } else {
                    speaker.write(message, toBufferCallback: sink.consume)
                }
            }
        } onCancel: {
            sink.fail(CancellationError())
        }
    }
}

/// AVSpeechSynthesizer supplies buffers on a private queue. Convert samples
/// synchronously while the buffer is valid and signal completion once.
private final class MemoBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: CheckedContinuation<MemoRecording, Error>?
    private var encoder = MemoEncoder()

    func start(_ completion: CheckedContinuation<MemoRecording, Error>) {
        lock.withLock { self.completion = completion }
    }

    func fail(_ error: Error) {
        lock.withLock {
            completion?.resume(throwing: error)
            completion = nil
        }
    }

    func consume(_ buffer: AVAudioBuffer) {
        lock.withLock {
            guard let completion else { return }
            do {
                guard let samples = buffer as? AVAudioPCMBuffer else { throw MemoRecording.unavailable }
                if samples.frameLength > 0 {
                    try encoder.append(samples)
                    return
                }
                completion.resume(returning: try encoder.finish())
            } catch {
                completion.resume(throwing: error)
            }
            self.completion = nil
        }
    }
}

struct MemoEncoder {
    private var pcm = Data()
    private var frequency: Int?
    private var peaks = [UInt16]()
    private var peak: UInt16 = 0
    private var position = 0

    mutating func append(_ buffer: AVAudioPCMBuffer) throws {
        let rate = buffer.format.sampleRate
        let count = Int(buffer.frameLength)
        guard buffer.format.channelCount == 1, (8_000...48_000).contains(rate),
            rate.rounded() == rate, frequency == nil || frequency == Int(rate)
        else { throw MemoRecording.unavailable }
        let hz = Int(rate)
        guard count + pcm.count / 2 <= hz * MemoRecording.maximumSeconds else {
            throw BotError("This recording would be longer than five minutes. Ask for a shorter memo.")
        }
        frequency = hz
        var segment = [Int16](repeating: 0, count: count)
        if let floats = buffer.floatChannelData?[0] {
            for i in segment.indices {
                let sample = floats[i]
                guard sample.isFinite else { throw MemoRecording.unavailable }
                segment[i] = Int16(min(1, max(-1, sample)) * Float(Int16.max))
            }
        } else if let integers = buffer.int16ChannelData?[0] {
            for i in segment.indices { segment[i] = integers[i] }
        } else {
            throw MemoRecording.unavailable
        }
        for i in segment.indices {
            peak = max(peak, segment[i].magnitude)
            position += 1
            if position == hz / 50 {
                peaks.append(peak)
                position = 0
                peak = 0
            }
            segment[i] = segment[i].littleEndian
        }
        segment.withUnsafeBytes { pcm.append(contentsOf: $0) }
    }

    func finish() throws -> MemoRecording {
        guard let frequency, !pcm.isEmpty else { throw MemoRecording.unavailable }
        var samples = peaks
        if position > 0 { samples.append(peak) }
        guard let highest = samples.max(), highest > 0 else { throw MemoRecording.unavailable }
        var levels = [Double]()
        for i in 0..<40 {
            let first = i * samples.count / 40
            let end = max(first + 1, (i + 1) * samples.count / 40)
            let amplitude = samples[first..<end].max() ?? 0
            levels.append((Double(amplitude) / Double(highest)).squareRoot())
        }
        // WAVE PCM, 16-bit mono, little endian. A complete five-minute
        // recording at 48 kHz stays below 29 MB including the header.
        var wave = Data(capacity: pcm.count + 44)
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) }
        }
        wave.append(contentsOf: "RIFF".utf8)
        number(UInt32(36 + pcm.count))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(1))
        number(UInt32(frequency))
        number(UInt32(frequency * 2))
        number(UInt16(2))
        number(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        number(UInt32(pcm.count))
        wave.append(pcm)
        return MemoRecording(data: wave, duration: Double(pcm.count / 2) / Double(frequency), levels: levels)
    }
}
