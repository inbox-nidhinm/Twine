import Foundation
import Testing
import CoreGraphics
import ImageIO
import IOSurface
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// The canvas's way into the media library (11 December 2026): pictures
/// are read on a background queue and held as surfaces, and nothing waits
/// for them.
@Suite struct PictureReadingTests {
    /// A PNG with a red top half and a blue bottom half.
    private func png(_ width: Int = 40, _ height: Int = 20) throws -> URL {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Core Graphics counts up from the bottom: the bottom half first.
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        context.setFillColor(CGColor(colorSpace: sRGB, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        context.setFillColor(CGColor(colorSpace: sRGB, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("twine-reading-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// The blue, green, red and alpha of a surface's pixel.
    private func pixel(_ surface: IOSurface, x: Int, y: Int) -> [UInt8] {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self) + y * surface.bytesPerRow + x * 4
        return [bytes[0], bytes[1], bytes[2], bytes[3]]
    }

    @Test func aSurfaceHoldsThePictureTopRowFirst() throws {
        let url = try png()
        defer { try? FileManager.default.removeItem(at: url) }
        let surface = try #require(MediaLibrary.loadSurface(url))
        #expect(surface.width == 40 && surface.height == 20)
        #expect(pixel(surface, x: 5, y: 2) == [0, 0, 255, 255])
        #expect(pixel(surface, x: 5, y: 17) == [255, 0, 0, 255])
        // And comes back out as the same picture.
        let image = try #require(MediaLibrary.image(of: surface))
        #expect(image.width == 40 && image.height == 20)
    }

    @MainActor @Test func theCanvasGetsNothingAtFirstAndThePictureWhenRead() async throws {
        let url = try png()
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID(), missing = UUID()
        let library = MediaLibrary { $0 == id ? url : nil }
        let canvas = library.whenRead
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            library.arrived = { done.resume() }
            #expect(canvas.contents(id) == nil)
            #expect(canvas.isBeingRead(id))
            // Asked again while it is read, it is read once.
            #expect(canvas.contents(id) == nil)
            #expect(library.pictureCounts.reading == 1)
        }
        library.arrived = nil
        #expect(canvas.contents(id) is IOSurface)
        #expect(!canvas.isBeingRead(id))
        #expect(library.pictureCounts.read == 1)
        // The pixels themselves, for what needs them, come from the surface.
        #expect(canvas.image(id)?.width == 40)
        // A file that is not there is neither read nor waited for.
        #expect(canvas.contents(missing) == nil)
        #expect(!canvas.isBeingRead(missing))
    }

    @MainActor @Test func askedDirectlyItReadsThereAndThen() throws {
        let url = try png()
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        // A library nothing draws a canvas from hands pictures over as they are.
        let plain = MediaLibrary { _ in url }
        #expect(plain.contents(id).map { CFGetTypeID($0) } == CGImage.typeID)
        // One the canvas uses holds surfaces, and reads one now when asked directly.
        let library = MediaLibrary { _ in url }
        _ = library.whenRead
        #expect(library.contents(id) is IOSurface)
        #expect(library.image(id)?.height == 20)
        library.letGo()
        #expect(library.pictureCounts.read == 0)
    }

    @MainActor @Test func aPictureLetGoWhileItIsReadIsNotKept() async throws {
        let url = try png()
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        let library = MediaLibrary { _ in url }
        var arrivals = 0
        library.arrived = { arrivals += 1 }
        #expect(library.whenRead.contents(id) == nil)
        library.letGo()
        try await Task.sleep(for: .milliseconds(300))
        #expect(arrivals == 0)
        #expect(library.pictureCounts.read == 0 && library.pictureCounts.reading == 0)
    }

    /// A surface shows the same way up, and in the same colours, as the
    /// picture itself does: drawn off screen, red is at the top.
    @MainActor @Test func aSurfaceDrawsAsThePictureDoes() throws {
        let url = try png(64, 64)
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        var layer = Layer(name: "Picture", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                       fills: [Fill(paint: .image(ImagePaint(mediaID: id)))])),
                          size: Size2(64, 64), position: .zero)
        layer.transform.anchor = .zero
        var project = Project(composition: Composition(width: 64, height: 64, background: Background(isTransparent: true)),
                              layers: [layer])
        project.media = [MediaAsset(id: id, kind: .image, fileName: "p.png", originalName: "p.png", contentHash: "p",
                                    pixelWidth: 64, pixelHeight: 64)]
        func colours(_ library: MediaLibrary) throws -> (top: [UInt8], bottom: [UInt8]) {
            let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
            renderer.media = library
            let image = try #require(renderer.image(of: evaluate(project, at: 0)))
            // Drawn into a bitmap whose first row is the top.
            var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
            let context = try #require(CGContext(data: &bytes, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            func at(_ y: Int) -> [UInt8] { Array(bytes[(y * 64 + 32) * 4..<(y * 64 + 32) * 4 + 4]) }
            return (at(8), at(56))
        }
        let plain = try colours(MediaLibrary { _ in url })
        let surfaced = MediaLibrary { _ in url }
        _ = surfaced.whenRead
        let asSurface = try colours(surfaced)
        #expect(plain.top == [255, 0, 0, 255])
        #expect(plain.bottom == [0, 0, 255, 255])
        #expect(asSurface.top == plain.top)
        #expect(asSurface.bottom == plain.bottom)
    }
}
