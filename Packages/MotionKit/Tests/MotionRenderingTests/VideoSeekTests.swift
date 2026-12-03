import Foundation
import Testing
import AVFoundation
import CoreGraphics
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// A 16 by 16 movie of plain colours, one a frame, each starting at its own
/// time: for files whose frames are not evenly spaced.
private func movie(_ frames: [(time: Double, color: (UInt8, UInt8, UInt8))], end: Double) async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: 16, AVVideoHeightKey: 16,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 16,
        kCVPixelBufferHeightKey as String: 16,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in frames {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<16 { for x in 0..<16 {
            let p = base + y * row + x * 4
            p[0] = frame.color.2; p[1] = frame.color.1; p[2] = frame.color.0; p[3] = 255
        } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: frame.time, preferredTimescale: 600))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 600))
    await writer.finishWriting()
    return url
}

/// The strongest of red, green and blue in the middle of a picture.
private func colour(_ image: CGImage?) -> String {
    guard let image else { return "none" }
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let p = context.data!.assumingMemoryBound(to: UInt8.self) + (image.height / 2) * image.width * 4 + (image.width / 2) * 4
    return p[0] > 128 ? "red" : p[1] > 128 ? "green" : p[2] > 128 ? "blue" : "black"
}

private let red: (UInt8, UInt8, UInt8) = (255, 0, 0), green: (UInt8, UInt8, UInt8) = (0, 255, 0), blue: (UInt8, UInt8, UInt8) = (0, 0, 255)

@Suite struct VideoSeekTests {
    /// A file whose picture begins after its start is not read again from
    /// the start on every draw while the playhead rests before it, and its
    /// frames come when they are due.
    @Test func aLatePictureIsNotReadAgainOnEveryDraw() async throws {
        let url = try await movie([(1.0, red), (1.5, green)], end: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = try #require(VideoFrames(url))
        _ = frames.frame(at: 0)
        let started = frames.restarts
        for _ in 0..<5 { _ = frames.frame(at: 0) }
        #expect(frames.restarts == started)
        #expect(colour(frames.frame(at: 1.2)) == "red")
        #expect(colour(frames.frame(at: 1.6)) == "green")
    }

    /// Jumping into a long gap between frames shows the frame that is
    /// showing then, not the next one, and settles.
    @Test func aJumpIntoALongGapShowsTheFrameBeforeIt() async throws {
        let url = try await movie([(0, red), (3.0, green), (3.1, blue)], end: 3.2)
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = try #require(VideoFrames(url))
        #expect(colour(frames.frame(at: 2.0)) == "red")
        let started = frames.restarts
        for _ in 0..<5 { #expect(colour(frames.frame(at: 2.0)) == "red") }
        #expect(frames.restarts == started)
        #expect(colour(frames.frame(at: 3.05)) == "green")
        #expect(colour(frames.frame(at: 3.15)) == "blue")
        // And back again.
        #expect(colour(frames.frame(at: 1.0)) == "red")
    }
    /// One file shown at two moments at once (a clip used by two layers, or
    /// one playing while another waits on its first frame) is read by two
    /// readers, each going on from where it is: with one, each draw sent it
    /// back and forth, a new decoder and a seek every time (4 December 2026:
    /// 200 to 900 ms a frame in the launch benchmark's export).
    @Test func oneFileAtTwoMomentsIsNotReadAgainOnEveryDraw() async throws {
        let frames = (0..<40).map { (time: Double($0) * 0.1, color: $0 < 20 ? red : green) }
        let url = try await movie(frames, end: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        let library = MediaLibrary { $0 == id ? url : nil }
        #expect(colour(library.videoFrame(id, at: 0.05)) == "red")
        #expect(colour(library.videoFrame(id, at: 2.55)) == "green")
        let started = library.restarts(of: id)
        for k in 1..<10 {
            #expect(colour(library.videoFrame(id, at: 0.05 + Double(k) * 0.1)) == "red")
            #expect(colour(library.videoFrame(id, at: 2.55 + Double(k) * 0.1)) == "green")
        }
        #expect(library.readers(of: id) == 2)
        #expect(library.restarts(of: id) == started)
        // Two layers at the same moment share one.
        #expect(colour(library.videoFrame(id, at: 0.95)) == "red")
        #expect(library.readers(of: id) == 2)
    }

    /// More moments than there are readers, asked for backwards so none can
    /// read on to the next, still shows the right frames, with no more than
    /// the most readers open.
    @Test func moreMomentsThanReadersStillShowsTheRightFrames() async throws {
        let frames = (0..<40).map { (time: Double($0) * 0.1, color: [red, green, blue][$0 / 5 % 3]) }
        let url = try await movie(frames, end: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        let library = MediaLibrary { $0 == id ? url : nil }
        for _ in 0..<3 {
            for k in (0..<7).reversed() {
                let want = ["red", "green", "blue"][k % 3]
                #expect(colour(library.videoFrame(id, at: Double(k) * 0.5 + 0.25)) == want)
            }
        }
        #expect(library.readers(of: id) == MediaLibrary.mostReaders)
    }
    /// A clip faded right out is not read: one waiting off stage for its
    /// turn costs no decoding, and is read again once it shows.
    @Test func aClipAtNoOpacityIsNotRead() throws {
        final class Counting: MediaProvider {
            var asked: [Double] = []
            func image(_ mediaID: UUID) -> CGImage? { nil }
            func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? { asked.append(time); return nil }
        }
        var clip = Layer(name: "Clip", content: .video(VideoContent(mediaID: UUID())), size: Size2(64, 64), position: Vec2(32, 32))
        clip.opacity = 0
        let fade = Action(target: clip.id, start: 1, duration: 0, easing: .linear, spec: .opacity(OpacityAction(end: 1)))
        let project = Project(composition: Composition(width: 64, height: 64, duration: 3), layers: [clip], actions: [fade])
        let media = Counting()
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        renderer.media = media
        _ = renderer.image(of: evaluate(project, at: 0.5))
        #expect(media.asked.isEmpty)
        _ = renderer.image(of: evaluate(project, at: 2))
        #expect(media.asked.count == 1)
        _ = renderer.image(of: evaluate(project, at: 0.5))
        #expect(media.asked.count == 1)
    }
}
