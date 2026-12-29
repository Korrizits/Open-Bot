import AVFoundation
import Foundation
import Testing

@testable import OpenBotCore

private func memoBuffer(frequency: Double = 16_000, frames: UInt32 = 8_000, integer: Bool = false) throws
    -> AVAudioPCMBuffer
{
    let format = try #require(
        AVAudioFormat(
            commonFormat: integer ? .pcmFormatInt16 : .pcmFormatFloat32,
            sampleRate: frequency, channels: 1, interleaved: false))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    for index in 0..<Int(frames) {
        if integer { buffer.int16ChannelData?[0][index] = 0 } else { buffer.floatChannelData?[0][index] = 0 }
    }
    return buffer
}

@Test @MainActor func memoRecordingHasAccurateAudioLengthAndPeakTiming() throws {
    var writer = MemoEncoder()
    let first = try memoBuffer()
    first.floatChannelData?[0][0] = 1.5
    try writer.append(first)
    let second = try memoBuffer(integer: true)
    second.int16ChannelData?[0][7_999] = .min
    try writer.append(second)
    let note = try writer.finish()
    #expect(note.data.count == 32_044)
    #expect(note.duration == 1)
    #expect(note.levels.count == 40)
    #expect(note.levels[0] > 0.99)
    #expect(note.levels[39] == 1)
    #expect(note.levels[20] == 0)
    let player = try AVAudioPlayer(data: note.data)
    #expect(player.duration == 1)
    #expect(player.numberOfChannels == 1)
}

@Test func memoRecordingRejectsSilenceCorruptionAndMidstreamFormatChanges() throws {
    var writer = MemoEncoder()
    #expect(throws: BotError.self) { try writer.finish() }
    try writer.append(memoBuffer())
    #expect(throws: BotError.self) { try writer.finish() }
    #expect(throws: BotError.self) { try writer.append(memoBuffer(frequency: 22_050)) }
    let bad = try memoBuffer()
    bad.floatChannelData?[0][3] = .nan
    #expect(throws: BotError.self) { try writer.append(bad) }
    #expect(throws: BotError.self) { try writer.append(memoBuffer(frequency: 96_000)) }
}

@Test @MainActor func memoRecordingHonorsCancellationAndLengthBeforeStartingSpeech() async {
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await MemoRecording.render("A local memo.")
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    await #expect(throws: BotError.self) {
        try await MemoRecording.render(String(repeating: "x", count: VoiceMemo.characterLimit + 1))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["OPENBOT_IOS_SPEECH"] == "1"))
@MainActor func memoRecordingUsesRealLocalSpeechAndProducesAPlayableWave() async throws {
    let task = Task { try await MemoRecording.render("A short note. The bridge is open this morning.") }
    let result = try await task.value
    let player = try AVAudioPlayer(data: result.data)
    #expect(result.duration > 0.4)
    #expect(result.duration < 15)
    #expect(abs(player.duration - result.duration) < 0.01)
    #expect(result.levels.filter { $0 > 0.05 }.count > 5)
    player.enableRate = true
    player.rate = 1.5
    player.currentTime = player.duration * 0.5
    #expect(abs(player.currentTime - player.duration * 0.5) < 0.02)
    #expect(player.rate == 1.5)
}
