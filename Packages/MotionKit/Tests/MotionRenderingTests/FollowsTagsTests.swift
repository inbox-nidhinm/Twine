import AVFoundation
import CoreGraphics
import Foundation
import MotionModel
import Testing
@testable import MotionRendering

/// Footage from Thread is shown as its tags ask, and every other video by
/// its stored values.
struct FollowsTagsTests {
    private func movie(_ width: Int, _ height: Int, frames: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            // 60 of 16 to 235: 51 of 255.
            memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, 60, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * height)
            memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * height / 2)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(n), timescale: 60))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return url
    }

    private func grey(_ image: CGImage) -> Int {
        var bytes = [UInt8](repeating: 0, count: 4)
        CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(bytes[1])
    }

    @Test func onlyMarkedFootageIsConverted() throws {
        let url = try movie(64, 64, frames: 2), marked = UUID(), plain = UUID()
        let library = MediaLibrary(locate: { _ in url }, followsTags: { $0 == marked })
        let asIs = grey(try #require(library.videoFrame(plain, at: 0))), converted = grey(try #require(library.videoFrame(marked, at: 0)))
        #expect(abs(asIs - 51) <= 1)
        // 0.2 on Rec. 709's curve as the Mac reads it is 58 in sRGB.
        #expect(abs(converted - 58) <= 1)
    }

    @Test func theMarkIsWrittenOnlyWhenSet() throws {
        var asset = MediaAsset(kind: .video, fileName: "a.mov", originalName: "a.mov", contentHash: "a")
        #expect(!String(decoding: try JSONEncoder().encode(asset), as: UTF8.self).contains("followsTags"))
        asset.followsTags = true
        #expect(try JSONDecoder().decode(MediaAsset.self, from: JSONEncoder().encode(asset)) == asset)
    }
}
