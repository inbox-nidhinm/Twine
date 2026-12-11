import Foundation
import Testing
import CoreGraphics
import ImageIO
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// An export's motion blur draws only its first moment whole
/// (11 December 2026): each one after it is drawn where the scene changed,
/// and only that is read back and averaged. These hold that way against
/// the plain one, every moment drawn whole.
@Suite struct MotionBlurDrawingTests {
    private func square(_ fill: RGBA, at origin: Vec2, size: Size2 = Size2(12, 12)) -> Layer {
        var layer = Layer(name: "S", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                  fills: [Fill(paint: .color(fill))])),
                          size: size, position: origin)
        layer.transform.anchor = .zero
        return layer
    }

    /// A Move with the shutter open a whole frame.
    private func slide(_ layer: Layer, by way: Vec2) -> Action {
        var action = Action(target: layer.id, start: 0, duration: 1, easing: .linear,
                            spec: .move(MoveAction(mode: .by, end: way)))
        action.motionBlur = 1
        return action
    }

    /// Ten frames a second, so a frame's smear is a tenth of the way.
    private func composition(transparent: Bool) -> Composition {
        Composition(width: 96, height: 64, frameRate: FrameRate(frames: 10),
                    background: transparent ? Background(isTransparent: true) : Background(color: RGBA(0.2, 0.3, 0.4)))
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        [UInt8]((image.dataProvider?.data ?? Data() as CFData) as Data)
    }

    /// The frame both ways, and the most any value differs between them.
    private func bothWays(_ project: Project, at time: Double, media: MediaProvider? = nil) throws -> (quick: [UInt8], apart: Int) {
        let c = project.composition
        let quick = try #require(OffscreenRenderer(pixelWidth: Int(c.width), pixelHeight: Int(c.height)))
        let plain = try #require(OffscreenRenderer(pixelWidth: Int(c.width), pixelHeight: Int(c.height)))
        quick.media = media
        plain.media = media
        plain.drawsEveryMoment = true
        var result: (quick: [UInt8], apart: Int) = ([], 0)
        // Twice, so the second frame starts from what the first left.
        for t in [time - 0.1, time] {
            let scene = evaluate(project, at: t, motionBlur: .export)
            #expect(scene.shutterScenes != nil)
            let a = pixels(try #require(quick.image(of: scene))), b = pixels(try #require(plain.image(of: scene)))
            #expect(a.count == b.count && !a.isEmpty)
            result = (a, zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0)
        }
        return result
    }

    private func value(_ bytes: [UInt8], _ x: Int, _ y: Int, width: Int = 96) -> [Int] {
        (0..<4).map { Int(bytes[(y * width + x) * 4 + $0]) }
    }

    @Test func aSmearOverABackgroundIsTheSameBothWays() throws {
        let still = square(RGBA(0, 0, 1), at: Vec2(70, 40))
        let moving = square(RGBA(1, 0, 0), at: Vec2(4, 8))
        let project = Project(composition: composition(transparent: false), layers: [still, moving],
                              actions: [slide(moving, by: Vec2(60, 0))])
        let frame = try bothWays(project, at: 0.5)
        #expect(frame.apart <= 1, "\(frame.apart)")
        // The smear is there: at 0.5 s the square spans x 31 to 49, less at its ends.
        let middle = value(frame.quick, 40, 14), edge = value(frame.quick, 32, 14)
        #expect(middle[2] > 240 && edge[2] > 60 && edge[2] < 200, "\(middle) \(edge)")
        // And the still square is as it was.
        #expect(value(frame.quick, 76, 46) == [255, 0, 0, 255])
    }

    @Test func aSmearOverNothingLeavesNothingBehindIt() throws {
        // On a transparent page a moment drawn only where it changed must
        // clear where the square was, not draw over it.
        let moving = square(RGBA(1, 0, 0), at: Vec2(4, 8))
        let project = Project(composition: composition(transparent: true), layers: [moving],
                              actions: [slide(moving, by: Vec2(60, 0))])
        let frame = try bothWays(project, at: 0.5)
        #expect(frame.apart <= 1, "\(frame.apart)")
        #expect(value(frame.quick, 40, 14)[3] > 240)
        let edge = value(frame.quick, 32, 14)[3]
        #expect(edge > 60 && edge < 200, "\(edge)")
        #expect(value(frame.quick, 10, 14) == [0, 0, 0, 0])
        #expect(value(frame.quick, 80, 50) == [0, 0, 0, 0])
    }

    @Test func twoSmearsFarApartAreTheSameBothWays() throws {
        // The box that changes takes in more as the moments go on, here
        // sideways and downwards at once.
        let across = square(RGBA(1, 0, 0), at: Vec2(4, 4))
        let down = square(RGBA(0, 1, 0), at: Vec2(80, 2), size: Size2(8, 8))
        let slow = square(RGBA(1, 1, 0), at: Vec2(40, 50), size: Size2(6, 6))
        let project = Project(composition: composition(transparent: true), layers: [across, down, slow],
                              actions: [slide(across, by: Vec2(50, 0)), slide(down, by: Vec2(0, 45)), slide(slow, by: Vec2(-12, 3))])
        #expect(try bothWays(project, at: 0.5).apart <= 1)
    }

    @Test func aPictureThatHasComeIsLeftAlone() throws {
        // A picture fill was set afresh on every frame, which Core
        // Animation took as a change to the whole of it: with one across
        // the page, nothing could be drawn only where it changed. Both
        // ways still agree, and the picture shows.
        let context = try #require(CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0, 1, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 64))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("twine-blur-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        let id = UUID()
        var picture = Layer(name: "Picture", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                         fills: [Fill(paint: .image(ImagePaint(mediaID: id)))])),
                            size: Size2(96, 64), position: .zero)
        picture.transform.anchor = .zero
        let moving = square(RGBA(1, 0, 0), at: Vec2(4, 8))
        var project = Project(composition: composition(transparent: false), layers: [picture, moving],
                              actions: [slide(moving, by: Vec2(60, 0))])
        project.media = [MediaAsset(id: id, kind: .image, fileName: "p.png", originalName: "p.png", contentHash: "p",
                                    pixelWidth: 96, pixelHeight: 64)]
        let frame = try bothWays(project, at: 0.5, media: MediaLibrary { _ in url })
        #expect(frame.apart <= 1, "\(frame.apart)")
        #expect(value(frame.quick, 80, 50) == [0, 255, 0, 255])
        #expect(value(frame.quick, 40, 14)[2] > 240)
    }
}
