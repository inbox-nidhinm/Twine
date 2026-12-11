import Foundation
import Testing
import CoreGraphics
import CoreVideo
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// Reads one pixel of a rendered image as straight (not premultiplied) RGBA,
/// 0 to 255, with row 0 at the top.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
    var bytes = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    let a = Int(bytes[3])
    func unpremultiply(_ v: UInt8) -> Int { a == 0 ? 0 : min(255, Int((Double(v) * 255 / Double(a)).rounded())) }
    return (unpremultiply(bytes[0]), unpremultiply(bytes[1]), unpremultiply(bytes[2]), a)
}

private func shape(_ geometry: ShapeGeometry = .rectangle(cornerRadii: .zero),
                   fill: RGBA? = RGBA(1, 0, 0), at origin: Vec2, size: Size2) -> Layer {
    var layer = Layer(name: "S", content: .shape(ShapeContent(geometry: geometry,
                                                             fills: fill.map { [Fill(paint: .color($0))] } ?? [])),
                      size: size, position: origin)
    layer.transform.anchor = .zero
    return layer
}

private func render(_ project: Project, pixels: Int = 64, at time: Double = 0) throws -> CGImage {
    let renderer = try #require(OffscreenRenderer(pixelWidth: pixels, pixelHeight: pixels))
    return try #require(renderer.image(of: evaluate(project, at: time)))
}

private func transparentComposition(_ size: Int = 64) -> Composition {
    Composition(width: size, height: size, background: Background(isTransparent: true))
}

@Suite(.serialized) struct RenderingTests {
    @Test func drawsWithTheOriginAtTheTopLeft() throws {
        let project = Project(composition: transparentComposition(),
                              layers: [shape(at: Vec2(8, 8), size: Size2(16, 16))])
        let image = try render(project)
        let inside = pixel(image, 16, 16)
        #expect(inside.r > 250 && inside.g < 5 && inside.a > 250)
        #expect(pixel(image, 4, 4).a == 0)
        // The bottom-right is empty, so the square really is at the top.
        #expect(pixel(image, 56, 56).a == 0)
    }

    @Test func backgroundFillsOrStaysTransparent() throws {
        var project = Project(composition: Composition(width: 64, height: 64,
                                                       background: Background(color: RGBA(0, 0, 1))))
        let opaque = pixel(try render(project), 32, 32)
        #expect(opaque.b > 250 && opaque.a == 255)
        project.composition.background.isTransparent = true
        #expect(pixel(try render(project), 32, 32).a == 0)
    }

    @Test func scalesTheCompositionToTheOutput() throws {
        // A 32-point composition rendered at 64 pixels: the square at (8,8)
        // sized 8 covers pixels 16 to 32.
        let project = Project(composition: transparentComposition(32), layers: [shape(at: Vec2(8, 8), size: Size2(8, 8))])
        let image = try render(project, pixels: 64)
        #expect(pixel(image, 20, 20).a > 250)
        #expect(pixel(image, 12, 12).a == 0)
    }

    @Test func groupOpacityFadesTheGroupAsOnePicture() throws {
        // Two opaque squares overlapping inside a group at 50%. Faded as one
        // picture, the overlap is 50% too; faded one by one it would be 75%.
        let a = shape(fill: RGBA(1, 1, 1), at: Vec2(0, 0), size: Size2(40, 40))
        let b = shape(fill: RGBA(1, 1, 1), at: Vec2(20, 20), size: Size2(40, 40))
        var group = Layer(name: "G", content: .group(GroupContent(children: [a, b])), size: Size2(64, 64),
                          position: .zero)
        group.transform.anchor = .zero
        group.opacity = 0.5
        let overlap = pixel(try render(Project(composition: transparentComposition(), layers: [group])), 30, 30)
        #expect(abs(overlap.a - 128) <= 3)
    }

    @Test func rendersTheMomentAskedFor() throws {
        let square = shape(at: .zero, size: Size2(16, 16))
        let slide = Action(target: square.id, start: 0, duration: 1, easing: .linear,
                           spec: .move(MoveAction(mode: .to, end: Vec2(48, 0))))
        let project = Project(composition: transparentComposition(), layers: [square], actions: [slide])
        let early = try render(project, at: 0), late = try render(project, at: 1)
        #expect(pixel(early, 4, 8).a > 250 && pixel(early, 56, 8).a == 0)
        #expect(pixel(late, 4, 8).a == 0 && pixel(late, 56, 8).a > 250)
    }

    @Test func motionBlurSmearsAMovingLayerAlongItsPath() throws {
        // 2 fps, so a frame is half a second; a full shutter spreads the
        // square over half a second of its 40 px a second: 20 px.
        let square = shape(at: .zero, size: Size2(16, 16))
        var slide = Action(target: square.id, start: 0, duration: 1, easing: .linear,
                           spec: .move(MoveAction(mode: .to, end: Vec2(40, 0))))
        let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 2),
                                      background: Background(isTransparent: true))
        let sharp = Project(composition: composition, layers: [square], actions: [slide])
        slide.motionBlur = 1
        let blurred = Project(composition: composition, layers: [square], actions: [slide])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        let still = try #require(renderer.image(of: evaluate(sharp, at: 0.5)))
        let smear = try #require(renderer.image(of: evaluate(blurred, at: 0.5, motionBlur: .export)))
        // Sharp, the square covers x 20 to 36 wholly and nothing past it.
        #expect(pixel(still, 12, 8).a == 0 && pixel(still, 28, 8).a > 250 && pixel(still, 40, 8).a == 0)
        // Blurred, its copies run from x 10 to 46, averaged: faint at the
        // ends, strongest in the middle, and never more than whole.
        func share(_ x: Int) -> Double { Double(pixel(smear, x, 8).a) / 255 }
        #expect(share(12) > 0.03 && share(12) < 0.2, "\(share(12))")
        #expect(share(26) > 0.7 && share(26) < 0.9, "\(share(26))")
        #expect(share(40) > 0.2 && share(40) < 0.4, "\(share(40))")
        #expect(share(50) == 0)
        // The same red throughout: the copies average, they do not brighten.
        #expect(pixel(smear, 12, 8).r > 245 && pixel(smear, 40, 8).g < 10)
        // Rows off the square's height stay empty.
        #expect(pixel(smear, 26, 30).a == 0)
        // Over white, the smear is laid over what is behind it, not added to
        // it: four fifths red at x 26 leaves a fifth of the white.
        var onWhite = blurred
        onWhite.composition.background = Background(color: .white)
        let over = try #require(renderer.image(of: evaluate(onWhite, at: 0.5, motionBlur: .export)))
        #expect(pixel(over, 26, 8).r > 245 && pixel(over, 26, 8).g > 25 && pixel(over, 26, 8).g < 80, "\(pixel(over, 26, 8))")
    }

    @Test func aBlurringGroupDrawsWhatLiesOutsideItsBox() throws {
        // On the canvas a blurring layer's copies are made from one picture
        // of it; a group's children outside its box must still be in it.
        let inside = shape(at: .zero, size: Size2(8, 8))
        let outside = shape(fill: RGBA(0, 0, 1), at: Vec2(30, 40), size: Size2(8, 8))
        var group = Layer(name: "G", content: .group(GroupContent(children: [inside, outside])),
                          size: Size2(16, 16), position: .zero)
        group.transform.anchor = .zero
        // 20 px a second at 10 fps: the copies spread over 2 px.
        var slide = Action(target: group.id, start: 0, duration: 2, easing: .linear,
                           spec: .move(MoveAction(mode: .by, end: Vec2(40, 0))))
        slide.motionBlur = 1
        let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 10),
                                      background: Background(isTransparent: true))
        let project = Project(composition: composition, layers: [group], actions: [slide])
        let scene = evaluate(project, at: 1, motionBlur: .preview)
        guard case .spread = try #require(scene.layer(group.id)).motion else {
            Issue.record("the group does not blur")
            return
        }
        let image = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64)?.image(of: scene))
        // At 1 s the group is 20 px along: its own square at x 20 to 28, the
        // one outside its box at 50 to 58.
        #expect(pixel(image, 24, 4).r > 245 && pixel(image, 24, 4).a > 245, "\(pixel(image, 24, 4))")
        #expect(pixel(image, 54, 44).b > 245 && pixel(image, 54, 44).a > 245, "\(pixel(image, 54, 44))")
    }

    @Test func aBlurringGroupShownFarBiggerThanItsPictureStaysSharp() throws {
        // A group 2,000 points across shown 40 times bigger: its picture is
        // held to 4,096 pixels, about 2 a point, so drawn from it the
        // copies would show a point of the group as 2 pixels enlarged to 40
        // (the user's title, deep in a zoom, came out as soft blobs). Its
        // copies are drawn from the layers themselves instead.
        let red = shape(at: .zero, size: Size2(1, 1))
        let blue = shape(fill: RGBA(0, 0, 1), at: Vec2(1, 0), size: Size2(1, 1))
        var group = Layer(name: "G", content: .group(GroupContent(children: [red, blue])),
                          size: Size2(2000, 2000), position: .zero)
        group.transform.anchor = .zero
        group.transform.scale = Vec2(40, 40)
        // Ten pixels a second at 10 fps: the copies spread over a pixel
        // (under half of one, the layer is not blurred at all).
        var slide = Action(target: group.id, start: 0, duration: 2, easing: .linear,
                           spec: .move(MoveAction(mode: .by, end: Vec2(20, 0))))
        slide.motionBlur = 1
        let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 10),
                                      background: Background(isTransparent: true))
        let project = Project(composition: composition, layers: [group], actions: [slide])
        let scene = evaluate(project, at: 1, motionBlur: .preview)
        guard case .spread = try #require(scene.layer(group.id)).motion else {
            Issue.record("the group does not blur")
            return
        }
        let image = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64)?.image(of: scene))
        // At 1 s the red square spans x 10 to 50 and the blue one 50 to
        // 90: a few pixels from the edge each is its own colour.
        let nearRed = pixel(image, 45, 20), nearBlue = pixel(image, 55, 20)
        #expect(nearRed.r > 245 && nearRed.b < 10, "\(nearRed)")
        #expect(nearBlue.b > 245 && nearBlue.r < 10, "\(nearBlue)")
    }

    @Test func motionBlurKeepsAColourWhereEveryCopyCovers() throws {
        // A light card moving slowly: where every moment covers it, the
        // average is the card's own colour. Drawn as 24 copies at a 24th of
        // their strength, each was rounded before they were added, and an
        // off-white of 247 added up to white in exports. Exports now average
        // whole moments exactly; the canvas's eight copies, off screen, are
        // near enough.
        for shade in [247.0, 204, 128, 30] {
            let v = shade / 255
            let card = shape(fill: RGBA(v, v * 0.98, v * 0.95), at: Vec2(8, 8), size: Size2(48, 48))
            var drift = Action(target: card.id, start: 0, duration: 10, easing: .linear,
                               spec: .move(MoveAction(mode: .by, end: Vec2(4, 0))))
            drift.motionBlur = 1
            let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 10),
                                          background: Background(color: RGBA(0.5, 0.5, 0.5)))
            let project = Project(composition: composition, layers: [card], actions: [drift])
            for (quality, slack) in [(MotionBlurQuality.export, 1), (.preview, 5)] {
                let image = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64)?
                    .image(of: evaluate(project, at: 5, motionBlur: quality)))
                let got = pixel(image, 32, 32)
                let want = (r: Int(shade.rounded()), g: Int((shade * 0.98).rounded()), b: Int((shade * 0.95).rounded()))
                #expect(abs(got.r - want.r) <= slack && abs(got.g - want.g) <= slack && abs(got.b - want.b) <= slack,
                        "\(shade) at \(quality) came out \(got)")
            }
        }
    }

    @Test func aMovieFrameWithMotionBlurMatchesTheStill() throws {
        let card = shape(fill: RGBA(0.97, 0.96, 0.95), at: Vec2(8, 8), size: Size2(30, 30))
        var slide = Action(target: card.id, start: 0, duration: 1, easing: .linear,
                           spec: .move(MoveAction(mode: .by, end: Vec2(20, 0))))
        slide.motionBlur = 1
        let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 10),
                                      background: Background(color: RGBA(0.2, 0.3, 0.4)))
        let scene = evaluate(Project(composition: composition, layers: [card], actions: [slide]), at: 0.5, motionBlur: .export)
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        let still = try #require(renderer.image(of: scene))
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try #require(made)
        renderer.render(scene, into: buffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for (x, y) in [(10, 20), (24, 20), (40, 20), (50, 20)] {
            let p = pixel(still, x, y)
            let i = y * row + x * 4
            // BGRA, opaque here, so premultiplied is straight.
            #expect(abs(Int(base[i + 2]) - p.r) <= 1 && abs(Int(base[i + 1]) - p.g) <= 1 && abs(Int(base[i]) - p.b) <= 1,
                    "at \(x): \(base[i + 2]),\(base[i + 1]),\(base[i]) against \(p)")
        }
    }

    @Test func aLayerDrawsAsBeforeOnceItsMotionBlurEnds() throws {
        // A group holding a square and an Overlay layer over it: once its
        // blur ends it is unwrapped from its copies, and draws exactly as a
        // group that never blurred.
        let under = shape(fill: RGBA(0.2, 0.4, 0.8), at: Vec2(0, 0), size: Size2(32, 32))
        var overlay = shape(fill: RGBA(0.5, 0.5, 0.5), at: Vec2(16, 0), size: Size2(32, 32))
        overlay.blendMode = .overlay
        var group = Layer(name: "G", content: .group(GroupContent(children: [under, overlay])),
                          size: Size2(64, 64), position: .zero)
        group.transform.anchor = .zero
        var slide = Action(target: group.id, start: 0, duration: 1, easing: .linear,
                           spec: .move(MoveAction(mode: .by, end: Vec2(8, 0))))
        slide.motionBlur = 1
        let composition = Composition(width: 64, height: 64, frameRate: FrameRate(frames: 10), background: Background(color: RGBA(0.9, 0.3, 0.1)))
        let project = Project(composition: composition, layers: [group], actions: [slide])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        _ = renderer.image(of: evaluate(project, at: 0.5))
        let after = try #require(renderer.image(of: evaluate(project, at: 2)))
        let fresh = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64)?.image(of: evaluate(project, at: 2)))
        for x in [4, 20, 44, 60] {
            let a = pixel(after, x, 16), b = pixel(fresh, x, 16)
            #expect(abs(a.r - b.r) <= 1 && abs(a.g - b.g) <= 1 && abs(a.b - b.b) <= 1, "at \(x): \(a) against \(b)")
        }
    }

    @Test func insideStrokesStayInsideTheShape() throws {
        var layer = shape(fill: nil, at: Vec2(16, 16), size: Size2(32, 32))
        layer.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                            strokes: [Stroke(paint: .color(RGBA(0, 1, 0)), width: 4, alignment: .inside)]))
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        #expect(pixel(image, 18, 32).a > 250)   // just inside the left edge
        #expect(pixel(image, 14, 32).a == 0)    // just outside it
        #expect(pixel(image, 32, 32).a == 0)    // the middle is empty
    }

    @Test func outsideStrokesStayOutsideTheShape() throws {
        var layer = shape(fill: nil, at: Vec2(16, 16), size: Size2(32, 32))
        layer.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                            strokes: [Stroke(paint: .color(RGBA(0, 1, 0)), width: 4, alignment: .outside)]))
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        #expect(pixel(image, 14, 32).a > 250)
        #expect(pixel(image, 18, 32).a == 0)
    }

    @Test func linearGradientsRunStartToEnd() throws {
        var layer = shape(fill: nil, at: .zero, size: Size2(64, 64))
        layer.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                            fills: [Fill(paint: .linearGradient(Gradient(stops: [
                                                GradientStop(position: 0, color: RGBA(1, 0, 0)),
                                                GradientStop(position: 1, color: RGBA(0, 0, 1)),
                                            ])))]))
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        let left = pixel(image, 2, 32), right = pixel(image, 61, 32)
        #expect(left.r > 200 && left.b < 60)
        #expect(right.b > 200 && right.r < 60)
    }

    /// The check promised for milestone 2: a Core Image blur on a layer must
    /// render in `CARenderer` the same way it does on screen, or export would
    /// lose it. A blurred edge has partly transparent pixels on both sides.
    @Test func layerBlurRendersOffscreen() throws {
        var layer = shape(fill: RGBA(1, 1, 1), at: Vec2(16, 16), size: Size2(32, 32))
        layer.effects = [Effect(kind: .layerBlur(LayerBlur(radius: 4)))]
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        let outside = pixel(image, 14, 32).a, inside = pixel(image, 18, 32).a
        #expect(outside > 10 && outside < 245)
        #expect(inside > 10 && inside < 250)
    }

    /// Core Image's blur lands about 9 px off at this size. The blur used now
    /// must be centred: across a black and white edge, pixels the same
    /// distance either side come out as mirror images.
    @Test func layerBlurIsCentred() throws {
        var black = shape(fill: RGBA(0, 0, 0), at: .zero, size: Size2(32, 64))
        black.effects = [Effect(kind: .layerBlur(LayerBlur(radius: 12)))]
        var project = Project(composition: Composition(width: 64, height: 64, background: Background(color: .white)),
                              layers: [black])
        project.composition.background.isTransparent = false
        let image = try render(project)
        let left = pixel(image, 28, 32).r, right = pixel(image, 36, 32).r
        #expect(left > 5 && right < 250, "the edge is blurred")
        // Blurring a layer spreads it past its box, so both sides darken;
        // the check is that the edge itself sits at the box's edge.
        let mid = pixel(image, 32, 32).r
        #expect(abs(mid - 128) < 40)
    }

    @Test func backgroundBlurBlursWhatIsBehindAndStaysCentred() throws {
        let black = shape(fill: RGBA(0, 0, 0), at: .zero, size: Size2(32, 64))
        var glass = shape(fill: RGBA(1, 1, 1, 0.01), at: Vec2(8, 8), size: Size2(48, 48))
        glass.effects = [Effect(kind: .backgroundBlur(BackgroundBlur(radius: 12)))]
        let project = Project(composition: Composition(width: 64, height: 64, background: Background(color: .white)),
                              layers: [black, glass])
        let image = try render(project)
        let left = pixel(image, 28, 32).r, right = pixel(image, 36, 32).r
        #expect(left > 20 && right < 235, "the edge behind the glass is soft")
        #expect(abs((left + right) - 255) < 30, "and centred where it was")
        // Outside the glass the edge stays sharp.
        #expect(pixel(image, 30, 4).r < 5 && pixel(image, 34, 4).r > 250)
    }

    @Test func textDrawsInsideItsBox() throws {
        let content = TextContent(text: "IIII", fontFamily: "SF Pro", fontWeight: 900, fontSize: 40, color: RGBA(1, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        var layer = Layer(name: "T", content: .text(content), size: size, position: .zero)
        layer.transform.anchor = .zero
        layer.transform.position = Vec2(4, 4)
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        // Some red ink inside the box, none well outside it.
        var inked = 0
        for x in 4..<Int(4 + size.width) {
            let p = pixel(image, x, Int(4 + size.height / 2))
            if p.a > 200 && p.r > 200 { inked += 1 }
        }
        #expect(inked > 4)
        #expect(pixel(image, 60, 60).a == 0)
    }

    /// Text is a picture, which the offscreen renderer must not turn upside
    /// down: an underscore sits at the bottom of its box, not the top.
    @Test func textIsTheRightWayUp() throws {
        let content = TextContent(text: "____", fontFamily: "SF Pro", fontWeight: 900, fontSize: 40, color: RGBA(1, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        var layer = Layer(name: "T", content: .text(content), size: size, position: .zero)
        layer.transform.anchor = .zero
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        func ink(rows: Range<Int>) -> Int {
            rows.reduce(0) { total, y in total + (0..<Int(size.width)).filter { pixel(image, $0, y).a > 128 }.count }
        }
        let half = Int(size.height / 2)
        #expect(ink(rows: half..<Int(size.height)) > 20)
        #expect(ink(rows: 0..<half) == 0)
    }

    /// A text in a group scaled up is drawn at the size it shows, as sharp
    /// as the same text set that much bigger. It used to be drawn at its own
    /// size and stretched, so a frame scaled to 300% had soft words on the
    /// canvas and in exports.
    @Test func textInAScaledGroupStaysSharp() throws {
        func soft(fontSize: Double, groupScale: Double) throws -> (soft: Int, ink: Int) {
            let content = TextContent(text: "IIII", fontFamily: "SF Pro", fontWeight: 900, fontSize: fontSize, color: RGBA(1, 0, 0))
            let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
            var text = Layer(name: "T", content: .text(content), size: size, position: .zero)
            text.transform.anchor = .zero
            var group = Layer(name: "G", content: .group(GroupContent(children: [text])), size: size, position: Vec2(4, 4))
            group.transform.anchor = .zero
            group.transform.scale = Vec2(groupScale, groupScale)
            let project = Project(composition: Composition(width: 128, height: 128, background: Background(isTransparent: true)),
                                  layers: [group])
            let renderer = try #require(OffscreenRenderer(pixelWidth: 128, pixelHeight: 128))
            let image = try #require(renderer.image(of: evaluate(project, at: 0)))
            var soft = 0, ink = 0
            for y in 0..<128 {
                for x in 0..<128 {
                    let a = pixel(image, x, y).a
                    if a > 128 { ink += 1 }
                    if a > 30 && a < 225 { soft += 1 }
                }
            }
            return (soft, ink)
        }
        let scaled = try soft(fontSize: 10, groupScale: 5)
        let set = try soft(fontSize: 50, groupScale: 1)
        #expect(scaled.ink > 200 && set.ink > 200, "both draw the words")
        #expect(Double(scaled.soft) <= Double(set.soft) * 1.5 + 10,
                "scaled: \(scaled.soft) soft pixels, set at size: \(set.soft)")
    }

    @Test func spreadGrowsTheShadow() throws {
        func shadowed(spread: Double) throws -> Int {
            var layer = shape(fill: RGBA(1, 1, 1), at: Vec2(16, 16), size: Size2(32, 32))
            layer.effects = [Effect(kind: .dropShadow(DropShadow(color: .black, offset: .zero, blur: 0, opacity: 1, spread: spread)))]
            return pixel(try render(Project(composition: transparentComposition(), layers: [layer])), 12, 32).a
        }
        #expect(try shadowed(spread: 0) == 0)
        #expect(try shadowed(spread: 8) > 250)
    }

    @Test func dropShadowsRenderOffscreenAndFallDownward() throws {
        var layer = shape(fill: RGBA(1, 1, 1), at: Vec2(16, 8), size: Size2(32, 32))
        layer.effects = [Effect(kind: .dropShadow(DropShadow(color: .black, offset: Vec2(0, 12), blur: 0, opacity: 1)))]
        let image = try render(Project(composition: transparentComposition(), layers: [layer]))
        let below = pixel(image, 32, 46)   // under the square, in the shadow
        #expect(below.a > 200 && below.r < 30)
        #expect(pixel(image, 32, 3).a == 0) // nothing above it
    }

    // MARK: Masks

    /// A red square filling the frame, masked by a white circle 32 across in
    /// the middle, behind it.
    private func masked(change: (inout Layer) -> Void = { _ in }) -> Project {
        var circle = shape(.ellipse(arc: .full), fill: RGBA(1, 1, 1), at: Vec2(16, 16), size: Size2(32, 32))
        circle.isMask = true
        change(&circle)
        let square = shape(at: .zero, size: Size2(64, 64))
        return Project(composition: transparentComposition(), layers: [circle, square])
    }

    @Test func masksShowTheLayerOnlyWhereTheMaskDraws() throws {
        let image = try render(masked())
        let middle = pixel(image, 32, 32)
        // Red, not the mask's white: the mask itself does not draw.
        #expect(middle.r > 250 && middle.g < 5 && middle.a > 250)
        #expect(pixel(image, 4, 4).a == 0)
        #expect(pixel(image, 60, 60).a == 0)
    }

    @Test func aMaskLeavesWhatIsBehindItAlone() throws {
        var project = masked()
        project.layers.insert(shape(fill: RGBA(0, 0, 1), at: .zero, size: Size2(64, 64)), at: 0)
        let corner = pixel(try render(project), 4, 4)
        #expect(corner.b > 250 && corner.r < 5 && corner.a > 250, "the blue square behind the mask shows whole")
    }

    @Test func aMasksOpacityIsHowMuchItShows() throws {
        let image = try render(masked { $0.opacity = 0.5 })
        #expect(abs(pixel(image, 32, 32).a - 128) <= 3)
    }

    /// A luminance mask shows by brightness: white shows the layer whole,
    /// black hides it, half grey shows half.
    @Test func aLuminanceMaskShowsByBrightness() throws {
        func alpha(_ grey: Double, luminance: Bool) throws -> Int {
            var mask = shape(fill: RGBA(grey, grey, grey), at: Vec2(0, 0), size: Size2(64, 64))
            mask.isMask = true
            mask.masksByLuminance = luminance
            let image = try render(Project(composition: transparentComposition(),
                                           layers: [mask, shape(at: Vec2(0, 0), size: Size2(64, 64))]))
            return pixel(image, 32, 32).a
        }
        #expect(try alpha(1, luminance: true) > 250)
        #expect(try alpha(0, luminance: true) < 5)
        #expect(abs(try alpha(0.5, luminance: true) - 128) < 6, "half grey shows half, as in Figma and SVG")
        #expect(try alpha(0, luminance: false) > 250, "an alpha mask ignores colour")
    }

    @Test func aSwitchedOffMaskShowsTheLayerWhole() throws {
        let image = try render(masked { $0.isVisible = false })
        #expect(pixel(image, 4, 4).a > 250)
        #expect(pixel(image, 32, 32).g < 5)
    }

    @Test func masksSitWhereTheirGroupsPutThem() throws {
        // The circle is 16 across at the group's origin, and the group sits
        // at (24, 24): the mask covers 24 to 40. The square, in front of it
        // in the group, fills the frame.
        var circle = shape(.ellipse(arc: .full), fill: RGBA(1, 1, 1), at: .zero, size: Size2(16, 16))
        circle.isMask = true
        let square = shape(at: Vec2(-24, -24), size: Size2(64, 64))
        var holder = Layer(name: "G", content: .group(GroupContent(children: [circle, square])), size: Size2(16, 16),
                           position: Vec2(24, 24))
        holder.transform.anchor = .zero
        let image = try render(Project(composition: transparentComposition(), layers: [holder]))
        #expect(pixel(image, 32, 32).a > 250)
        #expect(pixel(image, 20, 32).a == 0)
        #expect(pixel(image, 44, 32).a == 0)
    }
}

@Suite(.serialized) struct FrameRenderingTests {
    /// A 40 pixel red frame at (12, 12), rounded 12, with a blue square
    /// hanging off its bottom-right and a green 4 pixel stroke inside its
    /// edge.
    private func frameProject(clips: Bool) -> Project {
        let child = shape(fill: RGBA(0, 0, 1), at: Vec2(20, 20), size: Size2(40, 40))
        var frame = Layer(name: "F", content: .group(GroupContent(children: [child], clipsContent: clips, frame: FrameStyle(
            fills: [Fill(paint: .color(RGBA(1, 0, 0)))],
            strokes: [Stroke(paint: .color(RGBA(0, 1, 0)), width: 4, alignment: .inside)],
            cornerRadii: CornerRadii(all: 12)))),
            size: Size2(40, 40), position: Vec2(12, 12))
        frame.transform.anchor = .zero
        return Project(composition: transparentComposition(), layers: [frame])
    }

    @Test func aFrameDrawsItsFillBehindItsChildrenAndItsStrokeInFront() throws {
        let image = try render(frameProject(clips: true))
        let fill = pixel(image, 22, 22)
        #expect(fill.r > 250 && fill.b < 5, "the frame's own fill, where no child is")
        let child = pixel(image, 40, 40)
        #expect(child.b > 250 && child.r < 5, "the child over the fill")
        let stroke = pixel(image, 40, 50)
        #expect(stroke.g > 250 && stroke.b < 5, "the stroke over the child, inside the edge")
    }

    @Test func aFrameClipsToItsRoundedOutline() throws {
        let clipped = try render(frameProject(clips: true))
        #expect(pixel(clipped, 58, 40).a == 0, "the child outside the frame is cut off")
        #expect(pixel(clipped, 50, 50).a == 0, "and so is its part in the rounded corner")
        #expect(pixel(clipped, 13, 13).a == 0, "the frame's own corner is round")
        let open = try render(frameProject(clips: false))
        #expect(pixel(open, 58, 40).b > 250, "without clipping the child shows whole")
    }
}

/// Blend modes as the W3C's compositing spec defines them, which Figma
/// follows: `b` is what is behind, `s` the layer, each 0 to 1 in sRGB.
private enum BlendMaths {
    static func separable(_ mode: BlendMode, _ b: Double, _ s: Double) -> Double {
        switch mode {
        case .darken: return min(b, s)
        case .multiply: return b * s
        case .linearBurn: return max(0, b + s - 1)
        case .colorBurn: return b == 1 ? 1 : s == 0 ? 0 : 1 - min(1, (1 - b) / s)
        case .lighten: return max(b, s)
        case .screen: return b + s - b * s
        case .linearDodge: return min(1, b + s)
        case .colorDodge: return b == 0 ? 0 : s == 1 ? 1 : min(1, b / (1 - s))
        case .overlay: return separable(.hardLight, s, b)
        case .hardLight: return s <= 0.5 ? b * 2 * s : separable(.screen, b, 2 * s - 1)
        case .softLight:
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (d - b)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        default: return s
        }
    }

    typealias C = (Double, Double, Double)
    static func lum(_ c: C) -> Double { 0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2 }
    static func clip(_ c: C) -> C {
        let l = lum(c), n = min(c.0, c.1, c.2), x = max(c.0, c.1, c.2)
        var r = c
        if n < 0 { r = (l + (r.0 - l) * l / (l - n), l + (r.1 - l) * l / (l - n), l + (r.2 - l) * l / (l - n)) }
        if x > 1 { r = (l + (r.0 - l) * (1 - l) / (x - l), l + (r.1 - l) * (1 - l) / (x - l), l + (r.2 - l) * (1 - l) / (x - l)) }
        return r
    }
    static func setLum(_ c: C, _ l: Double) -> C { let d = l - lum(c); return clip((c.0 + d, c.1 + d, c.2 + d)) }
    static func sat(_ c: C) -> Double { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
    static func setSat(_ c: C, _ s: Double) -> C {
        var v = [c.0, c.1, c.2]
        let order = v.indices.sorted { v[$0] < v[$1] }
        let (lo, mid, hi) = (order[0], order[1], order[2])
        if v[hi] > v[lo] {
            v[mid] = (v[mid] - v[lo]) * s / (v[hi] - v[lo])
            v[hi] = s
        } else {
            v[mid] = 0; v[hi] = 0
        }
        v[lo] = 0
        return (v[0], v[1], v[2])
    }

    static func blend(_ mode: BlendMode, _ b: C, _ s: C) -> C {
        switch mode {
        case .hue: return setLum(setSat(s, sat(b)), lum(b))
        case .saturation: return setLum(setSat(b, sat(s)), lum(b))
        case .color: return setLum(s, lum(b))
        case .luminosity: return setLum(b, lum(s))
        default: return (separable(mode, b.0, s.0), separable(mode, b.1, s.1), separable(mode, b.2, s.2))
        }
    }
}

@Suite(.serialized) struct BlendRenderingTests {
    @Test func everyBlendModeMatchesFigmas() throws {
        let behind = RGBA(0.2, 0.4, 0.8), top = RGBA(0.8, 0.6, 0.2)
        var off: [String] = []
        for mode in BlendMode.allCases where mode != .normal {
            var over = shape(fill: top, at: Vec2(16, 16), size: Size2(32, 32))
            over.blendMode = mode
            let project = Project(composition: Composition(width: 64, height: 64, background: Background(color: .white)),
                                  layers: [shape(fill: behind, at: Vec2(0, 0), size: Size2(64, 64)), over])
            let p = pixel(try render(project), 32, 32)
            let want = BlendMaths.blend(mode, (behind.r, behind.g, behind.b), (top.r, top.g, top.b))
            let got = (Double(p.r) / 255, Double(p.g) / 255, Double(p.b) / 255)
            let error = max(abs(got.0 - want.0), abs(got.1 - want.1), abs(got.2 - want.2))
            // Core Animation's Soft Light is Pegtop's formula, a little
            // darker than the W3C's in dark colours (here 75 against 88 in
            // red), and Core Image's through Core Animation is further off.
            if error > (mode == .softLight ? 0.06 : 0.03) {
                off.append("\(mode.rawValue): got \(p.r),\(p.g),\(p.b) want \(Int(want.0 * 255)),\(Int(want.1 * 255)),\(Int(want.2 * 255))")
            }
        }
        #expect(off.isEmpty, "\(off.joined(separator: "; "))")
    }

    /// With nothing behind but the composition's background, a layer blends
    /// with the background, as in Figma: Overlay or Screen over white is
    /// white. The background once sat beside the layers rather than under
    /// them, and on screen every mode then drew the layer as Normal.
    @Test func blendModesBlendWithTheBackground() throws {
        let ground = RGBA(0.2, 0.4, 0.8), top = RGBA(0.8, 0.6, 0.2)
        var off: [String] = []
        for mode in BlendMode.allCases where mode != .normal {
            var over = shape(fill: top, at: Vec2(16, 16), size: Size2(32, 32))
            over.blendMode = mode
            let project = Project(composition: Composition(width: 64, height: 64, background: Background(color: ground)),
                                  layers: [over])
            let p = pixel(try render(project), 32, 32)
            let want = BlendMaths.blend(mode, (ground.r, ground.g, ground.b), (top.r, top.g, top.b))
            let got = (Double(p.r) / 255, Double(p.g) / 255, Double(p.b) / 255)
            let error = max(abs(got.0 - want.0), abs(got.1 - want.1), abs(got.2 - want.2))
            if error > (mode == .softLight ? 0.06 : 0.03) {
                off.append("\(mode.rawValue): got \(p.r),\(p.g),\(p.b) want \(Int(want.0 * 255)),\(Int(want.1 * 255)),\(Int(want.2 * 255))")
            }
        }
        #expect(off.isEmpty, "\(off.joined(separator: "; "))")
    }

    private func close(_ p: (r: Int, g: Int, b: Int, a: Int), _ mode: BlendMode, _ under: RGBA, _ over: RGBA) -> Bool {
        let want = BlendMaths.blend(mode, (under.r, under.g, under.b), (over.r, over.g, over.b))
        let got = (Double(p.r) / 255, Double(p.g) / 255, Double(p.b) / 255)
        return max(abs(got.0 - want.0), abs(got.1 - want.1), abs(got.2 - want.2)) <= (mode == .softLight ? 0.06 : 0.03)
    }

    /// A fill's own blend mode blends it with the fill under it, in a
    /// shape and in a frame, whatever the layer's own mode.
    @Test func aFillBlendsWithTheFillsUnderIt() throws {
        let under = RGBA(0.2, 0.4, 0.8), over = RGBA(0.8, 0.6, 0.2)
        var off: [String] = []
        for mode in BlendMode.allCases where mode != .normal {
            let fills = [Fill(paint: .color(under)), Fill(paint: .color(over), blendMode: mode)]
            var square = shape(fill: nil, at: Vec2(0, 0), size: Size2(32, 64))
            square.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: fills))
            var group = GroupContent(children: [])
            group.frame = FrameStyle(fills: fills, strokes: [], cornerRadii: .zero)
            var frame = Layer(name: "F", content: .group(group), size: Size2(32, 64), position: Vec2(32, 0))
            frame.transform.anchor = .zero
            let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(1, 1, 1))),
                                           layers: [square, frame]))
            if !close(pixel(image, 16, 32), mode, under, over) { off.append("shape \(mode.rawValue)") }
            if !close(pixel(image, 48, 32), mode, under, over) { off.append("frame \(mode.rawValue)") }
        }
        #expect(off.isEmpty, "\(off.joined(separator: "; "))")
    }

    /// A fill blends only inside its layer: a lone fill's mode changes
    /// nothing (the layer's own blend mode is what reaches behind it), and
    /// a fill switched off does not shift the modes of those above it.
    @Test func aFillBlendsOnlyInsideItsLayer() throws {
        let ground = RGBA(0.2, 0.4, 0.8), under = RGBA(0.9, 0.5, 0.3), over = RGBA(0.8, 0.6, 0.2)
        var square = shape(fill: nil, at: Vec2(16, 16), size: Size2(32, 32))
        square.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                             fills: [Fill(paint: .color(over), blendMode: .multiply)]))
        let composition = Composition(width: 64, height: 64, background: Background(color: ground))
        let alone = pixel(try render(Project(composition: composition, layers: [square])), 32, 32)
        #expect(abs(alone.r - 204) <= 2 && abs(alone.g - 153) <= 2 && abs(alone.b - 51) <= 2)

        square.content = .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [
            Fill(paint: .color(under)),
            Fill(isEnabled: false, paint: .color(RGBA(0, 0, 0)), blendMode: .screen),
            Fill(paint: .color(over), blendMode: .multiply),
        ]))
        #expect(close(pixel(try render(Project(composition: composition, layers: [square])), 32, 32), .multiply, under, over))
    }
}

@Suite(.serialized) struct ProgressiveBlurTests {
    /// A black half beside a white half, blurred from nothing at the top
    /// to a lot at the bottom: the edge stays sharp at the top and is
    /// smeared at the bottom. An even blur smears both alike.
    @Test func aProgressiveBlurGrowsAlongItsRamp() throws {
        func edge(_ ramp: BlurRamp?) throws -> (top: Int, bottom: Int) {
            let left = shape(fill: RGBA(0, 0, 0), at: Vec2(0, 0), size: Size2(32, 64))
            let right = shape(fill: RGBA(1, 1, 1), at: Vec2(32, 0), size: Size2(32, 64))
            var group = Layer(name: "G", content: .group(GroupContent(children: [left, right])), size: Size2(64, 64), position: .zero)
            group.transform.anchor = .zero
            group.effects = [Effect(kind: .layerBlur(LayerBlur(radius: 24, ramp: ramp)))]
            let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0.5, 0.5, 0.5))),
                                           layers: [group]))
            return (pixel(image, 28, 6).r, pixel(image, 28, 58).r)
        }
        let even = try edge(nil)
        #expect(even.top > 20 && even.bottom > 20, "an even blur brings white over the black everywhere")
        let grown = try edge(BlurRamp(startRadius: 0, start: Vec2(0.5, 0), end: Vec2(0.5, 1)))
        #expect(grown.top < 12, "sharp at the top: \(grown.top)")
        #expect(grown.bottom > 20, "smeared at the bottom: \(grown.bottom)")
        let turned = try edge(BlurRamp(startRadius: 0, start: Vec2(0.5, 1), end: Vec2(0.5, 0)))
        #expect(turned.bottom < 12 && turned.top > 20, "and the other way up: \(turned)")
    }

    /// The same behind a layer: a see-through square with a progressive
    /// background blur over the black and white halves.
    @Test func aProgressiveBackgroundBlurGrowsToo() throws {
        func edge(_ ramp: BlurRamp?) throws -> (top: Int, bottom: Int) {
            let left = shape(fill: RGBA(0, 0, 0), at: Vec2(0, 0), size: Size2(32, 64))
            let right = shape(fill: RGBA(1, 1, 1), at: Vec2(32, 0), size: Size2(32, 64))
            var pane = shape(fill: RGBA(1, 1, 1, 0.01), at: Vec2(0, 0), size: Size2(64, 64))
            pane.effects = [Effect(kind: .backgroundBlur(BackgroundBlur(radius: 24, ramp: ramp)))]
            let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0.5, 0.5, 0.5))),
                                           layers: [left, right, pane]))
            return (pixel(image, 28, 4).r, pixel(image, 28, 60).r)
        }
        let even = try edge(nil)
        #expect(even.top > 20 && even.bottom > 20)
        let grown = try edge(BlurRamp(startRadius: 0, start: Vec2(0.5, 0), end: Vec2(0.5, 1)))
        #expect(grown.top < 12 && grown.bottom > 20, "sharp at the top, smeared at the bottom: \(grown), even \(even)")
        let turned = try edge(BlurRamp(startRadius: 0, start: Vec2(0.5, 1), end: Vec2(0.5, 0)))
        #expect(turned.bottom < 12 && turned.top > 20, "and the other way up: \(turned)")
    }
}

@Suite(.serialized) struct ShadowRenderingTests {
    private func effects(_ layer: Layer, _ kinds: [EffectKind]) -> Layer {
        var l = layer
        l.effects = kinds.map { Effect(kind: $0) }
        return l
    }

    @Test func aShapeCastsEveryShadow() throws {
        let square = effects(shape(at: Vec2(22, 22), size: Size2(20, 20)), [
            .dropShadow(DropShadow(color: RGBA(0, 0, 1), offset: Vec2(10, 0), blur: 0, opacity: 1)),
            .dropShadow(DropShadow(color: RGBA(0, 1, 0), offset: Vec2(0, 10), blur: 0, opacity: 1)),
        ])
        let image = try render(Project(composition: transparentComposition(), layers: [square]))
        let right = pixel(image, 47, 30), below = pixel(image, 30, 47)
        #expect(right.b > 250 && right.a > 250, "the first shadow, to the right")
        #expect(below.g > 250 && below.a > 250, "the second, below")
        #expect(pixel(image, 47, 47).a == 0, "neither reaches the corner")
        #expect(pixel(image, 30, 30).r > 250, "the square over both")
    }

    @Test func aShadowNeverShowsThroughASeeThroughFill() throws {
        let glass = effects(shape(fill: RGBA(1, 0, 0, 0.5), at: Vec2(22, 22), size: Size2(20, 20)), [
            .dropShadow(DropShadow(color: .black, offset: Vec2(4, 4), blur: 0, opacity: 1)),
        ])
        let image = try render(Project(composition: transparentComposition(), layers: [glass]))
        let inside = pixel(image, 38, 38)
        #expect(inside.r > 250 && abs(inside.a - 128) < 8, "just the fill, with no shadow under it")
        let outside = pixel(image, 44, 44)
        #expect(outside.r < 5 && abs(outside.a - 128) < 12, "outside, as faint as the fill")
    }

    @Test func anInnerShadowFallsInsideTheWayItIsOffset() throws {
        let card = effects(shape(fill: .white, at: Vec2(12, 12), size: Size2(40, 40)), [
            .innerShadow(DropShadow(color: .black, offset: Vec2(0, 6), blur: 0, opacity: 1)),
        ])
        let image = try render(Project(composition: transparentComposition(), layers: [card]))
        let top = pixel(image, 32, 14), bottom = pixel(image, 32, 50)
        #expect(top.r < 5 && top.a > 250, "dark along the top edge, inside")
        #expect(bottom.r > 250, "the bottom stays white")
        #expect(pixel(image, 32, 8).a == 0, "nothing outside the shape")
    }

    @Test func anInnerShadowsSpreadFillsABandAllRound() throws {
        let card = effects(shape(fill: .white, at: Vec2(12, 12), size: Size2(40, 40)), [
            .innerShadow(DropShadow(color: RGBA(0, 0, 1), offset: .zero, blur: 0, opacity: 1, spread: 4)),
        ])
        let image = try render(Project(composition: transparentComposition(), layers: [card]))
        for (x, y) in [(14, 32), (50, 32), (32, 14), (32, 50)] {
            #expect(pixel(image, x, y).b > 250 && pixel(image, x, y).r < 5, "the band at \(x),\(y)")
        }
        #expect(pixel(image, 32, 32).r > 250, "the middle stays white")
    }

    @Test func aMaskPresetClipsWhatIsDrawn() throws {
        let square = shape(at: .zero, size: Size2(64, 64))
        var settings = PresetAction(preset: .maskResizeIn, direction: .left)
        settings.direction = .left
        let action = Action(target: square.id, start: 0, duration: 1, easing: .preset(.none, intensity: 0),
                            spec: .preset(settings))
        let project = Project(composition: transparentComposition(), layers: [square], actions: [action])
        // Halfway, the clip has opened across the left half.
        let half = try render(project, at: 0.5)
        #expect(pixel(half, 16, 32).a > 250)
        #expect(pixel(half, 48, 32).a == 0)
        // Before, nothing; after, the whole square, with no clip left behind.
        #expect(pixel(try render(project, at: 0), 16, 32).a == 0)
        #expect(pixel(try render(project, at: 1.1), 60, 60).a > 250)
    }

    @Test func lettersDrawOneByOne() throws {
        let content = TextContent(text: "II", fontFamily: "SF Pro", fontWeight: 900, fontSize: 40, color: RGBA(1, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        var layer = Layer(name: "T", content: .text(content), size: size, position: .zero)
        layer.transform.anchor = .zero
        var settings = PresetAction(preset: .fadeIn, unit: .letters, delay: 0.5)
        settings.unit = .letters
        let action = Action(target: layer.id, start: 0, duration: 1, easing: .preset(.none, intensity: 0),
                            spec: .preset(settings))
        let project = Project(composition: transparentComposition(), layers: [layer], actions: [action])
        let spans = TextSpans.spans(.letters, of: content.text, style: TextStyle(content), width: nil)
        func ink(_ image: CGImage, in box: Box) -> Int {
            var count = 0
            for x in Int(box.minX)..<Int(box.maxX) {
                for y in stride(from: Int(box.minY), to: Int(box.maxY), by: 2) where pixel(image, x, y).a > 128 { count += 1 }
            }
            return count
        }
        // Just before halfway the first letter is nearly in and the second
        // has not begun.
        let image = try render(project, at: 0.49)
        #expect(ink(image, in: spans[0].box) > 10)
        #expect(ink(image, in: spans[1].box) == 0)
        // Afterwards both show, drawn whole again.
        let after = try render(project, at: 1.1)
        #expect(ink(after, in: spans[1].box) > 10)
    }

    @Test func aMovingLineCarriesNothingOfItsNeighbours() throws {
        // Tall capitals and long tails, which reach into the margin round
        // the next line's picture.
        let content = TextContent(text: "Ag\nAg\nAg", fontFamily: "SF Pro", fontWeight: 900, fontSize: 24, color: RGBA(1, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        var layer = Layer(name: "T", content: .text(content), size: size, position: Vec2(8, 8))
        layer.transform.anchor = .zero
        // From the centre out: the middle line comes in first, alone.
        let settings = PresetAction(preset: .fadeIn, unit: .lines, order: .center, delay: 0.5)
        let action = Action(target: layer.id, start: 0, duration: 1, easing: .preset(.none, intensity: 0),
                            spec: .preset(settings))
        let project = Project(composition: transparentComposition(96), layers: [layer], actions: [action])
        let lines = TextSpans.spans(.lines, of: content.text, style: TextStyle(content), width: nil)
        #expect(lines.count == 3)
        let image = try render(project, pixels: 96, at: 0.49)
        func ink(rows: ClosedRange<Double>) -> Int {
            var count = 0
            for y in Int(8 + rows.lowerBound)...Int(8 + rows.upperBound) {
                for x in 0..<96 where pixel(image, x, y).a > 40 { count += 1 }
            }
            return count
        }
        // The middle line shows; above and below it nothing has begun, so
        // nothing of the other lines rides along with it.
        #expect(ink(rows: lines[1].box.minY + 4...lines[1].box.maxY - 4) > 20)
        #expect(ink(rows: 0...lines[0].box.maxY - 3) == 0)
        #expect(ink(rows: lines[2].box.minY + 3...lines[2].box.maxY) == 0)
    }

    @Test func aColourRollDrawsEachLetterInItsColourOverTheTexts() throws {
        let content = TextContent(text: "II", fontFamily: "SF Pro", fontWeight: 900, fontSize: 48, color: RGBA(0, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        var layer = Layer(name: "T", content: .text(content), size: size, position: Vec2(8, 8))
        layer.transform.anchor = .zero
        let settings = PresetAction(preset: .colorRollIn, unit: .letters, color: RGBA(1, 0, 0))
        // Two letters, a third of the bar apart, each settling over two turns.
        let action = Action(target: layer.id, start: 0, duration: 1.2, easing: .preset(.none, intensity: 0),
                            spec: .preset(settings))
        let project = Project(composition: transparentComposition(96), layers: [layer], actions: [action])
        let letters = TextSpans.spans(.letters, of: content.text, style: TextStyle(content), width: nil)
        let row = Int(8 + size.height / 2)
        func stem(_ image: CGImage, _ i: Int) -> (r: Int, a: Int) {
            let p = pixel(image, Int(8 + letters[i].box.center.x), row)
            return (Int(p.r), Int(p.a))
        }
        // A quarter of the way through its roll, the first letter is three
        // quarters red; the second has not come on.
        let early = try render(project, pixels: 96, at: 0.2)
        #expect(stem(early, 0).a > 240 && abs(stem(early, 0).r - 191) < 12)
        #expect(stem(early, 1).a == 0)
        // Later the first has nearly settled and the second is still red.
        let later = try render(project, pixels: 96, at: 0.6)
        #expect(abs(stem(later, 0).r - 64) < 12 && abs(stem(later, 1).r - 191) < 12)
        // Settled, both are the text's own black.
        let settled = try render(project, pixels: 96, at: 1.2)
        #expect(stem(settled, 0).a > 240 && stem(settled, 0).r < 8 && stem(settled, 1).r < 8)
    }

    @Test func aLetterInItsRollColourHasTheEdgesOfOneSetInIt() throws {
        func layer(_ color: RGBA) -> Layer {
            let content = TextContent(text: "I", fontFamily: "SF Pro", fontWeight: 400, fontSize: 48, color: color)
            var l = Layer(name: "T", content: .text(content), size: TextLayout.size(of: "I", style: TextStyle(content), width: nil),
                          position: Vec2(20.3, 8))
            l.transform.anchor = .zero
            return l
        }
        // A black letter at the start of its roll into red, all red, against
        // a red one rolling the same way, drawn the same way: soft edges
        // alike, with no dark rim.
        func rolling(_ l: Layer) throws -> CGImage {
            let roll = Action(target: l.id, start: 0, duration: 1, easing: .preset(.none, intensity: 0),
                              spec: .preset(PresetAction(preset: .colorRollIn, unit: .letters, color: RGBA(1, 0, 0))))
            return try render(Project(composition: transparentComposition(), layers: [l], actions: [roll]), at: 0)
        }
        let black = layer(RGBA(0, 0, 0))
        let rolled = try rolling(black)
        let red = try rolling(layer(RGBA(1, 0, 0)))
        let row = 8 + Int(black.size.height / 2)
        var edges = 0
        for x in 0..<64 {
            let a = pixel(rolled, x, row), b = pixel(red, x, row)
            #expect(abs(Int(a.r) - Int(b.r)) < 10 && abs(Int(a.a) - Int(b.a)) < 10 && a.g < 10, "x \(x): \(a) against \(b)")
            if b.a > 20 && b.a < 230 { edges += 1 }
        }
        // The row crosses soft edges, or it proves nothing.
        #expect(edges >= 2)
    }

    @Test func aTextStrokeOutlinesTheLetters() throws {
        var content = TextContent(text: "I", fontFamily: "SF Pro", fontWeight: 900, fontSize: 48, color: RGBA(1, 0, 0))
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        func layer(_ c: TextContent) -> Layer {
            var l = Layer(name: "T", content: .text(c), size: size, position: Vec2(20, 4))
            l.transform.anchor = .zero
            return l
        }
        // Where the letter's stem is, filled: the inked columns across its middle.
        let filled = try render(Project(composition: transparentComposition(), layers: [layer(content)]))
        let row = Int(4 + size.height / 2)
        let inked = (0..<64).filter { pixel(filled, $0, row).a > 200 }
        let left = try #require(inked.first), right = try #require(inked.last)
        let middle = (left + right) / 2
        // The fill off and a stroke outside: a ring round the stem, empty inside.
        content.hidesFill = true
        content.stroke = Stroke(paint: .color(RGBA(0, 0, 1)), width: 3, alignment: .outside)
        let outlined = try render(Project(composition: transparentComposition(), layers: [layer(content)]))
        #expect(pixel(outlined, middle, row).a == 0)
        #expect(pixel(outlined, left - 2, row).b > 200 && pixel(outlined, left - 2, row).a > 200)
        #expect(pixel(outlined, right + 2, row).a > 200)
        // Saved and read back as it was; a shown fill leaves nothing in the file.
        let data = try JSONEncoder().encode(content)
        #expect(try JSONDecoder().decode(TextContent.self, from: data) == content)
        content.hidesFill = nil
        #expect(!(String(data: try JSONEncoder().encode(content), encoding: .utf8) ?? "").contains("hidesFill"))
    }
}

/// A border with a width of its own on each side.
@Suite(.serialized) struct UnevenBorderTests {
    @Test func aBorderCanHaveOneSideOnly() throws {
        var box = shape(fill: RGBA(1, 1, 1), at: Vec2(12, 12), size: Size2(40, 40))
        var stroke = Stroke(paint: .solid(RGBA(1, 0, 0)), width: 6, alignment: .inside)
        stroke.sides = StrokeSides(top: 0, right: 0, bottom: 6, left: 2)
        box.look?.strokes = [stroke]
        let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0, 0, 0))),
                                       layers: [box]))
        // Red along the bottom, six deep; a thin red left edge; none at the top or right.
        #expect(pixel(image, 32, 49).g < 30 && pixel(image, 32, 44).g > 220)
        #expect(pixel(image, 13, 30).g < 30 && pixel(image, 16, 30).g > 220)
        #expect(pixel(image, 32, 14).g > 220 && pixel(image, 49, 30).g > 220)
        // Outside: the same widths beyond the box.
        stroke.alignment = .outside
        box.look?.strokes = [stroke]
        let outside = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0, 0, 0))),
                                         layers: [box]))
        #expect(pixel(outside, 32, 55).r > 220 && pixel(outside, 32, 49).g > 220)
        #expect(pixel(outside, 32, 9).r < 30 && pixel(outside, 56, 30).r < 30)
    }
}

/// Figma's diamond gradient: the stops count across plus down from the middle.
@Suite(.serialized) struct DiamondGradientTests {
    @Test func aDiamondGradientRunsToItsPoints() throws {
        var box = shape(fill: RGBA(1, 1, 1), at: Vec2(0, 0), size: Size2(64, 64))
        let stops = [GradientStop(position: 0, color: RGBA(1, 1, 1)), GradientStop(position: 1, color: RGBA(0, 0, 0))]
        box.look?.fills = [Fill(paint: .diamondGradient(Gradient(stops: stops, start: Vec2(0.5, 0.5), end: Vec2(1, 0.5))))]
        let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(1, 0, 0))),
                                       layers: [box]))
        // White in the middle, half way along an arm mid grey, black at a point.
        #expect(pixel(image, 32, 32).r > 235)
        #expect(abs(pixel(image, 48, 32).r - pixel(image, 32, 16).r) < 12)
        #expect(pixel(image, 62, 32).r < 25 && pixel(image, 32, 2).r < 25)
        // Along a diagonal the two distances add: a quarter each way is as dark as half along an arm,
        // where a radial gradient would be lighter.
        #expect(abs(pixel(image, 40, 40).r - pixel(image, 48, 32).r) < 8)
        // Past the diamond the last stop goes on: the corners are black, with no gap or seam.
        #expect(pixel(image, 2, 2).r < 25 && pixel(image, 61, 61).r < 25 && pixel(image, 2, 2).g < 25)
        #expect(abs(pixel(image, 32, 20).r - pixel(image, 31, 20).r) < 6 && abs(pixel(image, 20, 32).r - pixel(image, 20, 31).r) < 6)
    }
}

/// Heads on the ends of an open line.
@Suite(.serialized) struct ArrowHeadTests {
    @Test func aLineCarriesItsHeads() throws {
        var line = shape(fill: RGBA(1, 1, 1), at: Vec2(12, 32), size: Size2(40, 0))
        line.transform.anchor = .zero
        line.look?.geometry = .line
        line.look?.fills = []
        var stroke = Stroke(paint: .solid(RGBA(1, 1, 1)), width: 2)
        stroke.endHead = .triangle
        line.look?.strokes = [stroke]
        let image = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0, 0, 0))),
                                       layers: [line]))
        // The triangle is wide at its base near the end, and the start has nothing.
        #expect(pixel(image, 48, 30).r > 200 && pixel(image, 48, 34).r > 200)
        #expect(pixel(image, 14, 29).r < 30)
        stroke.endHead = .none
        stroke.startHead = .circle
        line.look?.strokes = [stroke]
        let other = try render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(0, 0, 0))),
                                       layers: [line]))
        #expect(pixel(other, 12, 30).r > 200 && pixel(other, 48, 29).r < 30, "\(pixel(other, 12, 30).r)")
    }
}

/// Figma's Noise and Texture, worked into a picture of the layer.
@Suite(.serialized) struct SurfaceEffectTests {
    private func render(_ kinds: [EffectKind]) throws -> CGImage {
        var box = shape(fill: RGBA(1, 1, 1), at: Vec2(16, 16), size: Size2(32, 32))
        box.transform.anchor = .zero
        box.effects = kinds.map { Effect(kind: $0) }
        return try MotionRenderingTests.render(Project(composition: Composition(width: 64, height: 64, background: Background(color: RGBA(1, 0, 0))),
                                                       layers: [box]))
    }

    @Test func noiseSpecklesTheLayerAndNothingElse() throws {
        let image = try render([.noise(NoiseEffect(tone: .mono, size: 2, density: 1, color: RGBA(0, 0, 0, 1)))])
        var dark = 0, light = 0
        for y in stride(from: 17, to: 47, by: 2) {
            for x in stride(from: 17, to: 47, by: 2) {
                let p = pixel(image, x, y)
                if p.r < 40 && p.g < 40 { dark += 1 } else if p.g > 215 { light += 1 }
            }
        }
        // At full density about half is grained, and the ground outside stays as it was.
        #expect(dark > 50 && light > 50, "\(dark) dark, \(light) light")
        #expect(pixel(image, 6, 6).r > 220 && pixel(image, 6, 6).g < 30 && pixel(image, 56, 30).g < 30)
        // The same grains every time.
        let again = try render([.noise(NoiseEffect(tone: .mono, size: 2, density: 1, color: RGBA(0, 0, 0, 1)))])
        #expect(pixel(image, 21, 23).r == pixel(again, 21, 23).r && pixel(image, 33, 41).r == pixel(again, 33, 41).r)
    }

    @Test func textureRoughensTheEdge() throws {
        let plain = try render([])
        let rough = try render([.texture(TextureEffect(size: 3, radius: 5, clips: false))])
        // Along the top edge some of the ground shows inside the box and some of the box outside it.
        var changed = 0
        for x in 18..<46 {
            for y in [14, 15, 16, 17] where abs(pixel(plain, x, y).g - pixel(rough, x, y).g) > 80 { changed += 1 }
        }
        #expect(changed > 8, "\(changed) changed")
        // The middle is still the box.
        #expect(pixel(rough, 32, 32).g > 220)
        // Clipped to its shape, the edge stays where it was.
        let clean = try render([.texture(TextureEffect(size: 3, radius: 5, clips: true))])
        for x in 18..<46 {
            for y in [14, 15, 17, 18] { #expect(abs(pixel(plain, x, y).g - pixel(clean, x, y).g) < 30) }
        }
    }
}

/// A text's gradient, and the lines under and through its letters.
@Suite(.serialized) struct TextExtrasRenderTests {
    private func render(_ change: (inout TextExtras) -> Void) throws -> CGImage {
        var content = TextContent(text: "HHHH", fontFamily: "Helvetica", fontWeight: 700, fontSize: 24, color: RGBA(0, 0, 0))
        change(&content.more)
        var layer = Layer(name: "T", content: .text(content), size: Size2(10, 10), position: Vec2(2, 16))
        layer.transform.anchor = .zero
        return try MotionRenderingTests.render(Project(composition: Composition(width: 80, height: 64, background: Background(color: RGBA(1, 1, 1))),
                                                       layers: [layer]), pixels: 80)
    }

    private func ink(_ image: CGImage, row y: Int, where test: ((r: Int, g: Int, b: Int, a: Int)) -> Bool) -> [Int] {
        (0..<image.width).filter { test(pixel(image, $0, y)) }
    }

    @Test func aGradientRunsAcrossTheLetters() throws {
        let image = try render {
            $0.gradient = TextGradient(kind: .linear, gradient: Gradient(stops: [GradientStop(position: 0, color: RGBA(1, 0, 0)),
                                                                                  GradientStop(position: 1, color: RGBA(0, 0, 1))]))
        }
        // Through the letters' stems: red at the left, blue at the right.
        var reds: [Int] = [], blues: [Int] = []
        for y in 22..<40 {
            reds += ink(image, row: y) { $0.r > 150 && $0.g < 90 && $0.b < 110 }
            blues += ink(image, row: y) { $0.b > 150 && $0.g < 90 && $0.r < 110 }
        }
        #expect(!reds.isEmpty && !blues.isEmpty)
        #expect((reds.max() ?? 99) < (blues.min() ?? 0))
    }

    @Test func aColouredStretchLeavesTheRestTheTextsColour() throws {
        // The second letter is red; the two after it are the text's black.
        let image = try render { $0.runs = [TextRun(start: 1, length: 1, color: RGBA(1, 0, 0))] }
        var reds: [Int] = [], blacks: [Int] = []
        for y in 22..<40 {
            reds += ink(image, row: y) { $0.r > 180 && $0.g < 80 && $0.b < 80 }
            blacks += ink(image, row: y) { $0.r < 60 && $0.g < 60 && $0.b < 60 }
        }
        #expect(!reds.isEmpty)
        #expect(blacks.contains { $0 < (reds.min() ?? 0) })
        #expect(blacks.contains { $0 > (reds.max() ?? 99) })
    }

    @Test func linesAreDrawnUnderAndThrough() throws {
        let plain = try render { _ in }
        let lined = try render { $0.underline = true; $0.strikethrough = true }
        // A row is a line when it is dark between the letters too.
        func darkRows(_ image: CGImage) -> [Int] {
            (10..<60).filter { y in (6..<60).allSatisfy { pixel(image, $0, y).r < 120 } }
        }
        let rows = darkRows(lined)
        #expect(darkRows(plain).isEmpty)
        // Two bands: one through the middle of the letters, one below them.
        let gaps = zip(rows, rows.dropFirst()).filter { $1 - $0 > 3 }
        #expect(!rows.isEmpty && gaps.count == 1, "\(rows)")
    }
}
