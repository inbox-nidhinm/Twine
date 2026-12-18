import Foundation
import Testing
import AVFoundation
import MotionModel
import MotionEvaluation
@testable import MotionExport

/// A mono WAV at 48 kHz of a 440 Hz tone at `level`.
private func tone(seconds: Double, level: Float) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Twine-limited-\(UUID().uuidString).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(seconds * 48000)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    let data = buffer.floatChannelData![0]
    for i in 0..<Int(frames) { data[i] = Float(sin(Double(i) * 2 * .pi * 440 / 48000)) * level }
    try file.write(from: buffer)
    return url
}

/// Everything a mix hands over: the first piece's time and every sample.
private func drain(_ mix: LimitedMix) -> (first: Double?, samples: [Float]) {
    var first: Double?
    var out: [Float] = []
    while let piece = mix.next() {
        if first == nil { first = CMSampleBufferGetPresentationTimeStamp(piece).seconds }
        out += AudioMixdown.floats(in: piece)
    }
    return (first, out)
}

/// One at a time: each of these waits on AVFoundation while holding one of
/// the few threads a test run has, and with the export tests doing the same
/// beside them, two more here made ten on a ten-core Mac and the whole run
/// stood still (18 December 2026).
@Suite(.serialized) struct LimitedMixTests {
    @Test func loudOverlapsStayUnderTheCeilingFromWhereReadingStarts() throws {
        // Three clips of a tone at 0.8, all at once: 2.4 at its peak unlimited.
        let file = try tone(seconds: 2, level: 0.8)
        let id = UUID()
        let clips = (0..<3).map { _ in AudioClip(mediaID: id, start: 0, sourceStart: 0, duration: 2, volume: 1) }
        let mix = AudioComposition(clips: clips, media: [id: file])
        let read = try #require(LimitedMix(mix, from: 0.5))
        let (first, samples) = drain(read)
        #expect(abs((first ?? -1) - 0.5) < 1e-6, "stamped with its place in the composition")
        let peak = samples.map { abs($0) }.max() ?? 0
        #expect(peak <= PeakLimiter.defaultCeiling + 1e-4)
        #expect(peak > 0.8, "still loud, only held under the ceiling")
        // A second and a half, both channels.
        #expect(abs(samples.count - 72_000 * 2) < 2_048)
    }

    @Test func aQuietClipPassesUntouched() throws {
        let file = try tone(seconds: 1, level: 0.3)
        let id = UUID()
        let mix = AudioComposition(clips: [AudioClip(mediaID: id, start: 0, sourceStart: 0, duration: 1, volume: 1)],
                                   media: [id: file])
        let (_, samples) = drain(try #require(LimitedMix(mix, from: 0)))
        let peak = samples.map { abs($0) }.max() ?? 0
        #expect(abs(peak - 0.3) < 0.01)
    }

    @Test func clipsOfOneFileKeepTheirOwnLevels() throws {
        // The same file three times, one after another, each at its own level.
        let file = try tone(seconds: 1, level: 0.5)
        let id = UUID()
        let levels = [1.0, 0.25, 0.6]
        let clips = levels.enumerated().map { i, level in
            AudioClip(mediaID: id, start: Double(i), sourceStart: 0, duration: 1, volume: level)
        }
        let mix = AudioComposition(clips: clips, media: [id: file])
        let (_, samples) = drain(try #require(LimitedMix(mix, from: 0)))
        for (i, level) in levels.enumerated() {
            // The middle of each second, both channels.
            let part = samples[(i * 96_000 + 24_000)..<(i * 96_000 + 72_000)]
            let peak = part.map { abs($0) }.max() ?? 0
            #expect(abs(Double(peak) - 0.5 * level) < 0.01, "clip \(i) at \(level) peaked at \(peak)")
        }
    }

    @Test func aFadeOnOneClipLeavesAnotherOfItsFileAlone() throws {
        // Two of one file at once: one fades to nothing, one stays at a fifth.
        let file = try tone(seconds: 2, level: 0.5)
        let id = UUID()
        let fade = [VolumePoint(time: 0, volume: 1), VolumePoint(time: 1, volume: 0)]
        let clips = [AudioClip(mediaID: id, start: 0, sourceStart: 0, duration: 2, volume: 1, envelope: fade),
                     AudioClip(mediaID: id, start: 0, sourceStart: 0, duration: 2, volume: 0.2)]
        let mix = AudioComposition(clips: clips, media: [id: file])
        let (_, samples) = drain(try #require(LimitedMix(mix, from: 0)))
        let start = samples[0..<4_800].map { abs($0) }.max() ?? 0
        let end = samples[(96_000 + 48_000)...].map { abs($0) }.max() ?? 0
        #expect(abs(Double(start) - 0.6) < 0.03, "both at first: \(start)")
        #expect(abs(Double(end) - 0.1) < 0.01, "only the quiet one once the other has faded: \(end)")
    }

    @Test func thereIsNothingToReadPastTheEnd() throws {
        let file = try tone(seconds: 1, level: 0.3)
        let id = UUID()
        let mix = AudioComposition(clips: [AudioClip(mediaID: id, start: 0, sourceStart: 0, duration: 1, volume: 1)],
                                   media: [id: file])
        #expect(LimitedMix(mix, from: 1.5) == nil)
        #expect(LimitedMix(AudioComposition(clips: [], media: [:]), from: 0) == nil)
    }
}
