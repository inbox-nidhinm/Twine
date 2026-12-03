import Foundation
import Testing
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// The Charcoal Hatching effect drawn off screen, as exports are: dark parts
/// of the layer become lines of ink on paper and light parts plain paper,
/// the picture the right way up, lines of one size whatever the export's
/// size or the layer's, and a group hatched with its children. `TWINE_HATCH_OUT=folder`
/// writes each picture there to look at.
@Suite struct HatchingRenderingTests {
    private struct Pixel: Equatable { var r: Int, g: Int, b: Int, a: Int }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return Pixel(r: Int(bytes[0]), g: Int(bytes[1]), b: Int(bytes[2]), a: Int(bytes[3]))
    }

    private func isInk(_ p: Pixel) -> Bool { p.r + p.g + p.b < 3 * 90 }
    private func isPaper(_ p: Pixel) -> Bool { p.r > 200 && p.g > 190 && p.b > 170 && p.r > p.b + 10 }

    /// A 400 by 300 card (`size` times that), black over its top half and
    /// white below, hatched with `hatching` (none when nil), drawn `scale`
    /// times over.
    private func card(_ hatching: Hatching?, scale: Int = 1, size: Double = 1, turn: Double = 0, grouped: Bool = false,
                      name: String) throws -> CGImage {
        let stops = [GradientStop(position: 0, color: .black), GradientStop(position: 0.5, color: .black),
                     GradientStop(position: 0.5, color: .white), GradientStop(position: 1, color: .white)]
        let fill = Fill(paint: .linearGradient(Gradient(stops: stops, start: Vec2(0.5, 0), end: Vec2(0.5, 1))))
        var card = Layer(name: "Card", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [fill])),
                         size: Size2(400 * size, 300 * size), position: Vec2(200 * size, 150 * size))
        card.transform.rotation = turn
        var top = card
        if grouped {
            card.transform.position = Vec2(200, 150)
            top = Layer(name: "Group", content: .group(GroupContent(children: [card])), size: Size2(400, 300),
                        position: Vec2(200, 150))
        }
        if let hatching { top.effects = [Effect(kind: .hatching(hatching))] }
        let k = Int(size)
        let project = Project(composition: Composition(width: 400 * k, height: 300 * k, background: Background(color: .white)),
                              layers: [top])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 400 * k * scale, pixelHeight: 300 * k * scale))
        let image = try #require(renderer.image(of: evaluate(project, at: 0)))
        if let folder = ProcessInfo.processInfo.environment["TWINE_HATCH_OUT"],
           let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder).appendingPathComponent(name + ".png") as CFURL,
                                                             UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return image
    }

    /// How many lines of ink a run of pixels crosses: each change from
    /// paper to ink.
    private func lines(_ image: CGImage, row y: Int, from x0: Int, to x1: Int, step: Int = 1) -> Int {
        var count = 0, wasInk = false
        for x in stride(from: x0, to: x1, by: step) {
            let ink = isInk(pixel(image, x, y))
            if ink && !wasInk { count += 1 }
            wasInk = ink
        }
        return count
    }

    @Test func darkBecomesLinesAndLightBecomesPaper() throws {
        guard HatchingPass.isAvailable else { return }
        let image = try card(Hatching(), name: "card")
        // Below, the white half is paper, crossed only by Figma's faint
        // hairlines where the lines would be.
        let light = (20..<380).map { pixel(image, $0, 250) }
        #expect(light.filter(isPaper).count > light.count * 3 / 4)
        #expect(light.filter(isInk).isEmpty)
        // Above, the black half is crossed with lines of ink, paper between.
        let row = (20..<380).map { pixel(image, $0, 70) }
        #expect(row.filter(isInk).count > 60)
        #expect(row.filter(isPaper).count + row.filter { !isInk($0) }.count > 20)
        #expect(lines(image, row: 70, from: 20, to: 380) > 10)
    }

    @Test func plainWithoutHatchingOrWithNone() throws {
        guard HatchingPass.isAvailable else { return }
        for h in [nil, Hatching(amount: 0)] {
            let image = try card(h, name: "plain")
            #expect(pixel(image, 200, 70) == Pixel(r: 0, g: 0, b: 0, a: 255))
            #expect(pixel(image, 200, 250) == Pixel(r: 255, g: 255, b: 255, a: 255))
        }
    }

    /// An export twice the size has twice the pixels, not twice the lines.
    @Test func theSameLinesAtAnySize() throws {
        guard HatchingPass.isAvailable else { return }
        // One set of lines, uncrossed: crossed, the black is a grid of paper
        // holes, which a larger picture shows apart and a smaller blurs.
        let small = try card(Hatching(crossFrom: 1), name: "small")
        let large = try card(Hatching(crossFrom: 1), scale: 2, name: "large")
        let a = lines(small, row: 70, from: 20, to: 380)
        let b = lines(large, row: 140, from: 40, to: 760)
        #expect(a > 10)
        #expect(abs(a - b) <= max(2, a / 8), "\(a) lines at 1x, \(b) at 2x")
        // And the large one is sharp: its lines are solid ink in the middle.
        let row = (40..<760).map { pixel(large, $0, 140) }
        #expect(row.filter { $0.r + $0.g + $0.b < 3 * 40 }.count > 40)
    }

    /// The average brightness of a box of pixels, 0 to 255.
    private func tone(_ image: CGImage, _ box: CGRect) -> Double {
        let c = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image.cropping(to: box)!, in: CGRect(origin: .zero, size: box.size))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0
        for y in 0..<Int(box.height) {
            for x in 0..<Int(box.width) {
                let i = y * c.bytesPerRow + x * 4
                sum += 0.299 * Double(p[i]) + 0.587 * Double(p[i + 1]) + 0.114 * Double(p[i + 2])
            }
        }
        return sum / Double(box.width * box.height)
    }

    /// The lines are a fixed size, not a count across the layer as Figma's
    /// are: a layer twice as large shows lines as far apart as a small one,
    /// so twice as many (the user's choice, 3 December 2026).
    @Test func theSameLinesOnAnyLayer() throws {
        guard HatchingPass.isAvailable else { return }
        let small = try card(Hatching(crossFrom: 1), name: "small-layer")
        let large = try card(Hatching(crossFrom: 1), size: 2, name: "large-layer")
        let a = lines(small, row: 70, from: 20, to: 380)
        let b = lines(large, row: 70, from: 20, to: 380)
        #expect(a > 10)
        #expect(abs(a - b) <= max(2, a / 8), "\(a) lines on the small layer, \(b) over as many pixels of the large")
        // A wider gap draws fewer lines.
        let wide = try card(Hatching(gap: 8, crossFrom: 1), name: "wide-gap")
        #expect(lines(wide, row: 70, from: 20, to: 380) < a / 2)
    }

    /// Lines are sharper in a larger picture but carry the same ink, so the
    /// tone is Figma's at any zoom: the faint lines over white do not thin
    /// away, and the crossed shadows do not darken (3 December 2026, after
    /// comparing with Figma's own render).
    @Test func theSameToneAtAnySize() throws {
        guard HatchingPass.isAvailable else { return }
        let small = try card(Hatching(), name: "small")
        let large = try card(Hatching(), scale: 2, name: "large")
        for box in [CGRect(x: 20, y: 20, width: 360, height: 110), CGRect(x: 20, y: 170, width: 360, height: 110)] {
            let a = tone(small, box)
            let b = tone(large, CGRect(x: box.minX * 2, y: box.minY * 2, width: box.width * 2, height: box.height * 2))
            #expect(abs(a - b) < 2.5, "\(a) at 1x, \(b) at 2x")
        }
    }

    /// The hatching turns with the layer: turned half round, the black half
    /// is at the bottom, and is the one hatched.
    @Test func turnsWithTheLayer() throws {
        guard HatchingPass.isAvailable else { return }
        let image = try card(Hatching(), turn: 180, name: "turned")
        #expect((20..<380).map { pixel(image, $0, 70) }.filter(isInk).isEmpty)
        #expect(lines(image, row: 230, from: 20, to: 380) > 10)
    }

    /// A group is hatched with everything in it, as one picture.
    @Test func hatchesAGroupWithItsChildren() throws {
        guard HatchingPass.isAvailable else { return }
        let image = try card(Hatching(), grouped: true, name: "group")
        #expect((20..<380).map { pixel(image, $0, 250) }.filter(isInk).isEmpty)
        #expect(lines(image, row: 70, from: 20, to: 380) > 10)
    }
    /// A hatched layer faded right out draws nothing and keeps no pictures,
    /// and is hatched again when it fades back in: a clip waiting off stage
    /// costs nothing (4 December 2026).
    @Test func fadedOutIsNotHatchedAndComesBack() throws {
        guard HatchingPass.isAvailable else { return }
        let fill = Fill(paint: .solid(.black))
        var card = Layer(name: "Card", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [fill])),
                         size: Size2(400, 300), position: Vec2(200, 150))
        card.effects = [Effect(kind: .hatching(Hatching()))]
        card.opacity = 0
        let fade = Action(target: card.id, start: 1, duration: 1, easing: .linear, spec: .opacity(OpacityAction(end: 1)))
        let project = Project(composition: Composition(width: 400, height: 300, duration: 3, background: Background(color: .white)),
                              layers: [card], actions: [fade])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 400, pixelHeight: 300))
        let out = try #require(renderer.image(of: evaluate(project, at: 0)))
        #expect(pixel(out, 200, 150) == Pixel(r: 255, g: 255, b: 255, a: 255))
        #expect(renderer.renderer.hatchedLayers == 0)
        let back = try #require(renderer.image(of: evaluate(project, at: 2.5)))
        #expect(lines(back, row: 150, from: 20, to: 380) > 10)
        #expect(renderer.renderer.hatchedLayers == 1)
        let gone = try #require(renderer.image(of: evaluate(project, at: 0)))
        #expect(pixel(gone, 200, 150) == Pixel(r: 255, g: 255, b: 255, a: 255))
        #expect(renderer.renderer.hatchedLayers == 0)
    }
}
