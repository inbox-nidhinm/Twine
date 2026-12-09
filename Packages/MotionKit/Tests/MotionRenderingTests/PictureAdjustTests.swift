import Testing
import CoreGraphics
import Foundation
import MotionModel
import MotionEvaluation
@testable import MotionRendering

private final class OnePicture: MediaProvider {
    let picture: CGImage
    init(_ color: RGBA) {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        picture = context.makeImage()!
    }
    func image(_ mediaID: UUID) -> CGImage? { picture }
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? { nil }
}

@Suite(.serialized) struct PictureAdjustTests {
    private func pixel(_ adjust: ImageAdjust?) throws -> (r: Int, g: Int, b: Int) {
        let id = UUID()
        var paint = ImagePaint(mediaID: id)
        paint.adjust = adjust
        var layer = Layer(name: "P", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                 fills: [Fill(paint: .image(paint))])),
                          size: Size2(16, 16), position: .zero)
        layer.transform.anchor = .zero
        var project = Project(composition: Composition(width: 16, height: 16, background: Background(isTransparent: true)),
                              layers: [layer])
        project.media = [MediaAsset(id: id, kind: .image, fileName: "p.png", originalName: "p.png", contentHash: "x",
                                    pixelWidth: 8, pixelHeight: 8)]
        let renderer = try #require(OffscreenRenderer(pixelWidth: 16, pixelHeight: 16))
        let media = OnePicture(RGBA(0.8, 0.4, 0.2))
        renderer.media = media
        let image = try #require(renderer.image(of: evaluate(project, at: 0)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -8, y: -8, width: 16, height: 16))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    /// No adjustment leaves the picture as it is; saturation at its least
    /// is grey; exposure brightens and darkens; each warms, cools or tints
    /// the way its name says.
    @Test func adjustmentsChangeThePicture() throws {
        let plain = try pixel(nil)
        #expect(abs(plain.r - 204) <= 2 && abs(plain.g - 102) <= 2 && abs(plain.b - 51) <= 2)
        var none = ImageAdjust()
        #expect(try pixel(none) == plain)
        none.saturation = -1
        let grey = try pixel(none)
        #expect(abs(grey.r - grey.g) <= 2 && abs(grey.g - grey.b) <= 2)
        var a = ImageAdjust()
        a.exposure = 0.5
        #expect(try pixel(a).g > plain.g + 10)
        a.exposure = -0.5
        #expect(try pixel(a).g < plain.g - 10)
        a = ImageAdjust()
        a.temperature = 0.5
        let warm = try pixel(a)
        a.temperature = -0.5
        let cool = try pixel(a)
        #expect(warm.b < plain.b && cool.b > plain.b, "warmer has less blue, cooler more")
        a = ImageAdjust()
        a.tint = 0.5
        let magenta = try pixel(a)
        a.tint = -0.5
        let green = try pixel(a)
        #expect(magenta.g < plain.g && green.g > plain.g, "towards magenta has less green")
        a = ImageAdjust()
        a.contrast = 0.5
        let strong = try pixel(a)
        #expect(strong.r > plain.r && strong.b < plain.b, "light gets lighter and dark darker")
    }

    @Test func aFileKeepsOnlyWhatIsSet() throws {
        var a = ImageAdjust()
        a.contrast = 0.25
        let data = try JSONEncoder().encode(a)
        #expect(String(decoding: data, as: UTF8.self) == #"{"contrast":0.25}"#)
        #expect(try JSONDecoder().decode(ImageAdjust.self, from: data) == a)
        var wild = ImageAdjust()
        wild.exposure = 7
        wild.tint = .nan
        #expect(wild.held.exposure == 1 && wild.held.tint == 0)
    }
}

/// Two pictures on one layer: the lower shows through the faded upper one.
private final class TwoPictures: MediaProvider {
    let red: CGImage, blue: CGImage
    let redID = UUID(), blueID = UUID()
    init() {
        func flat(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            return context.makeImage()!
        }
        red = flat(1, 0, 0)
        blue = flat(0, 0, 1)
    }
    func image(_ mediaID: UUID) -> CGImage? { mediaID == redID ? red : blue }
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? { nil }
}

@Suite(.serialized) struct StackedPictureTests {
    @Test func aLowerPictureShowsThroughAFadedUpperOne() throws {
        let media = TwoPictures()
        var layer = Layer(name: "P", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [
            Fill(paint: .image(ImagePaint(mediaID: media.redID))),
            Fill(paint: .image(ImagePaint(mediaID: media.blueID, opacity: 0.5))),
        ])), size: Size2(16, 16), position: .zero)
        layer.transform.anchor = .zero
        var project = Project(composition: Composition(width: 16, height: 16, background: Background(isTransparent: true)),
                              layers: [layer])
        project.media = [media.redID, media.blueID].map {
            MediaAsset(id: $0, kind: .image, fileName: "\($0).png", originalName: "p.png", contentHash: "\($0)", pixelWidth: 8, pixelHeight: 8)
        }
        let renderer = try #require(OffscreenRenderer(pixelWidth: 16, pixelHeight: 16))
        renderer.media = media
        let image = try #require(renderer.image(of: evaluate(project, at: 0)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -8, y: -8, width: 16, height: 16))
        #expect(bytes[0] > 90 && bytes[0] < 165 && bytes[2] > 90 && bytes[2] < 165 && bytes[1] < 20, "\(bytes)")
    }
}
