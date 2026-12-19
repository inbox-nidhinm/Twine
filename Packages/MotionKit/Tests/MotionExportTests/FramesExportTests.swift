import Foundation
import Testing
import AVFoundation
import CoreGraphics
import ImageIO
import MotionModel
@testable import MotionExport

/// Frames drawn by someone other than Twine (`ExportFrames`), written by
/// Twine's exporter: what Braid exports through.

/// Fills a buffer with one premultiplied colour, 0 to 255 a part.
private func fill(_ buffer: CVPixelBuffer, r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        for x in 0..<width {
            let p = base.advanced(by: y * stride + x * 4)
            p[0] = b; p[1] = g; p[2] = r; p[3] = a
        }
    }
}

private func temporaryURL(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("Twine-frames-\(UUID().uuidString).\(ext)")
}

private func decoded(_ url: URL) async throws -> [(time: CMTime, pixel: (r: Int, g: Int, b: Int, a: Int))] {
    let asset = AVURLAsset(url: url)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    #expect(reader.startReading())
    var out: [(CMTime, (Int, Int, Int, Int))] = []
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let p = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: 8 * CVPixelBufferGetBytesPerRow(buffer) + 8 * 4).assumingMemoryBound(to: UInt8.self)
        out.append((CMSampleBufferGetPresentationTimeStamp(sample), (Int(p[2]), Int(p[1]), Int(p[0]), Int(p[3]))))
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
    }
    return out
}

@Suite(.serialized) struct FramesExportTests {
    private func composition(transparent: Bool) -> Composition {
        Composition(width: 64, height: 48, frameRate: .fps30, duration: 0.5, background: Background(color: RGBA(0, 0, 1), isTransparent: transparent))
    }

    @Test func aMovieHoldsEveryFrameAskedForAtItsOwnTime() async throws {
        let url = temporaryURL("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var asked: [Double] = []
        // Each frame brighter than the last, so the order they were drawn in shows in the file.
        let frames = ExportFrames(composition: composition(transparent: false)) { time, seeThrough, buffer in
            asked.append(time)
            #expect(!seeThrough)
            fill(buffer, r: UInt8(40 + asked.count * 12), g: 0, b: 0, a: 255)
        }
        try Exporter.export(frames, settings: ExportSettings(format: .proRes422), to: url)
        #expect(asked.count == 15)
        #expect(abs((asked.last ?? 0) - 14.0 / 30) < 1e-9)
        let read = try await decoded(url)
        #expect(read.count == 15)
        #expect(read.first.map { abs($0.pixel.r - 52) <= 3 } == true)
        #expect(read.last.map { abs($0.pixel.r - 220) <= 3 } == true)
        #expect(read.last.map { abs($0.time.seconds - 14.0 / 30) < 1e-6 } == true)
    }

    @Test func aSeeThroughMovieIsToldSoAndKeepsItsAlpha() async throws {
        let url = temporaryURL("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var told: [Bool] = []
        // Half-opaque red, premultiplied: straight colour comes out as full red at half opacity.
        let frames = ExportFrames(composition: composition(transparent: true)) { _, seeThrough, buffer in
            told.append(seeThrough)
            fill(buffer, r: 128, g: 0, b: 0, a: 128)
        }
        try Exporter.export(frames, settings: ExportSettings(format: .proRes4444), frames: 0..<3, to: url)
        #expect(told == [true, true, true])
        let read = try await decoded(url)
        #expect(read.count == 3)
        #expect(read.first.map { abs($0.pixel.a - 128) <= 3 } == true)
    }

    @Test func aFormatThatCannotKeepItIsNotSeeThrough() throws {
        let url = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        var told: [Bool] = []
        let frames = ExportFrames(composition: composition(transparent: true)) { _, seeThrough, buffer in
            told.append(seeThrough)
            fill(buffer, r: 0, g: 0, b: 255, a: 255)
        }
        try Exporter.export(frames, settings: ExportSettings(format: .h264), frames: 0..<2, to: url)
        #expect(told == [false, false])
    }

    @Test func aStillIsThePictureDrawn() throws {
        let url = temporaryURL("png")
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = ExportFrames(composition: composition(transparent: true)) { time, seeThrough, buffer in
            #expect(seeThrough)
            #expect(abs(time - 0.2) < 1e-9)
            fill(buffer, r: 0, g: 200, b: 0, a: 255)
        }
        try Exporter.export(frames, settings: ExportSettings(format: .png, scale: 2), at: 0.2, to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 128 && image.height == 96)
    }

    @Test func aGIFIsWrittenFromFrames() throws {
        let url = temporaryURL("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        var count = 0
        let frames = ExportFrames(composition: composition(transparent: false)) { _, _, buffer in
            count += 1
            fill(buffer, r: 255, g: UInt8(count * 10), b: 0, a: 255)
        }
        try Exporter.export(frames, settings: ExportSettings(format: .gif), to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 15)
    }

    @Test func aLottieIsRefused() {
        let frames = ExportFrames(composition: composition(transparent: false)) { _, _, _ in }
        #expect(throws: ExportError.self) {
            try Exporter.export(frames, settings: ExportSettings(format: .lottie), to: temporaryURL("json"))
        }
    }

    @Test func cancellingStopsAndLeavesNoFile() {
        let url = temporaryURL("mov")
        let job = ExportJob()
        var count = 0
        let frames = ExportFrames(composition: composition(transparent: false)) { _, _, buffer in
            count += 1
            if count == 4 { job.cancel() }
            fill(buffer, r: 0, g: 0, b: 0, a: 255)
        }
        #expect(throws: ExportError.cancelled) {
            try Exporter.export(frames, settings: ExportSettings(format: .proRes422), to: url, job: job)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(count == 4)
    }
}
