import Foundation
import Testing
import CoreGraphics
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// Skewed and tilted layers drawn off screen, as exports are, checked
/// against where the transform says their edges fall.
@Suite struct WarpRenderingTests {
    private func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return Int(bytes[3])
    }

    /// A 32 by 32 square turning about its middle, in a 64 by 64 scene.
    private func square(_ change: (inout Transform) -> Void) throws -> CGImage {
        var layer = Layer(name: "S", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                 fills: [Fill(paint: .color(RGBA(1, 0, 0)))])),
                          size: Size2(32, 32), position: Vec2(32, 32))
        change(&layer.transform)
        let project = Project(composition: Composition(width: 64, height: 64, background: Background(isTransparent: true)),
                              layers: [layer])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        return try #require(renderer.image(of: evaluate(project, at: 0)))
    }

    @Test func aSkewSlantsTheSides() throws {
        // 30° across: the bottom moves right by tan 30° of its height (9 px
        // each side of the middle), the top left.
        let image = try square { $0.skew = Vec2(30, 0) }
        #expect(alpha(image, 54, 46) > 200, "the bottom reaches past the square's right side")
        #expect(alpha(image, 22, 46) == 0, "and leaves its bottom-left corner")
        #expect(alpha(image, 9, 18) > 200, "the top reaches past its left side")
        #expect(alpha(image, 54, 18) == 0)
    }

    @Test func aPageCurlLiftsItsCornerAndStaysInItsBox() throws {
        // A 100 point square in a 200 point scene, curled halfway from its
        // top right corner.
        let layer = Layer(name: "S", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                 fills: [Fill(paint: .color(RGBA(1, 0, 0)))])),
                          size: Size2(100, 100), position: Vec2(100, 100))
        var curl = Action(target: layer.id, start: 0, duration: 1, easing: .linear,
                          spec: .preset(PresetAction(preset: .pageCurlOut, corner: .topRight)))
        func image(at time: Double) throws -> CGImage {
            let project = Project(composition: Composition(width: 200, height: 200, background: Background(isTransparent: true)),
                                  layers: [layer], actions: [curl])
            let renderer = try #require(OffscreenRenderer(pixelWidth: 200, pixelHeight: 200))
            return try #require(renderer.image(of: evaluate(project, at: time)))
        }
        let half = try image(at: 0.5)
        #expect(alpha(half, 145, 55) == 0, "the top right corner has lifted away")
        #expect(alpha(half, 55, 145) > 200, "the bottom left is still down")
        #expect(alpha(half, 45, 100) == 0 && alpha(half, 100, 155) == 0, "the leaf never leaves the box")
        // The other way up from the bottom left.
        curl.spec = .preset(PresetAction(preset: .pageCurlOut, corner: .bottomLeft))
        let other = try image(at: 0.5)
        #expect(alpha(other, 55, 145) == 0 && alpha(other, 145, 55) > 200)
        // Curled off, nothing at all.
        #expect(alpha(try image(at: 1), 100, 100) == 0)
    }

    /// On the canvas a curl that has only moved on goes to the screen as
    /// its progress alone, the filter left as it was (12 December 2026):
    /// the picture must be the one a filter set afresh gives, at every step,
    /// and anything else changing must set the filter again.
    @Test func aCurlSentAsItsProgressLooksAsOneSetAfresh() throws {
        var layer = Layer(name: "S", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: CornerRadii(all: 12)),
                                                                 fills: [Fill(paint: .color(RGBA(0.9, 0.2, 0.1)))])),
                          size: Size2(120, 80), position: Vec2(100, 100))
        let curl = Action(target: layer.id, start: 0, duration: 1, easing: .linear,
                          spec: .preset(PresetAction(preset: .pageCurlOut, corner: .topRight)))
        func project() -> Project {
            Project(composition: Composition(width: 200, height: 200, background: Background(color: RGBA(0.1, 0.1, 0.1))),
                    layers: [layer], actions: [curl])
        }
        func afresh(at time: Double) throws -> [UInt8] {
            let renderer = try #require(OffscreenRenderer(pixelWidth: 200, pixelHeight: 200))
            return pixels(try #require(renderer.image(of: evaluate(project(), at: time))))
        }
        func apart(_ a: [UInt8], _ b: [UInt8]) -> Int {
            a.count == b.count ? zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } : 255
        }
        let stepped = try #require(OffscreenRenderer(pixelWidth: 200, pixelHeight: 200))
        stepped.renderer.sendsCurlProgressAlone = true
        var filter: AnyObject?
        for time in [0.2, 0.35, 0.5, 0.3, 0.8] {
            let drawn = pixels(try #require(stepped.image(of: evaluate(project(), at: time))))
            let plain = try afresh(at: time)
            let far = apart(drawn, plain)
            #expect(far <= 2, "at \(time)")
            let node = try #require(stepped.renderer.node(for: layer.id))
            let now = node.container.filters?.first as AnyObject?
            // The filter is the one first set: only its time has been moved.
            if let filter {
                let same = filter === now
                #expect(same)
            }
            filter = now
        }
        // A new size is a new filter, and the picture follows.
        layer.size = Size2(140, 80)
        let wider = pixels(try #require(stepped.image(of: evaluate(project(), at: 0.5))))
        let plainWider = try afresh(at: 0.5)
        let farWider = apart(wider, plainWider)
        #expect(farWider <= 2)
        let after = stepped.renderer.node(for: layer.id)?.container.filters?.first as AnyObject?
        let renewed = after !== filter
        #expect(renewed)
        // Flat again, the filter and what held its time are gone.
        _ = stepped.image(of: evaluate(project(), at: 0))
        let node = try #require(stepped.renderer.node(for: layer.id))
        let bare = node.container.filters == nil && node.container.animationKeys() == nil
        #expect(bare)
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        [UInt8]((image.dataProvider?.data ?? Data() as CFData) as Data)
    }

    /// A 44 pixel level line across the middle of a 64 by 64 scene, x 10
    /// to 54, with `stroke`.
    private func line(_ stroke: Stroke) throws -> CGImage {
        let path = BezierPath(subpaths: [Subpath(points: [PathPoint(Vec2(0, 0)), PathPoint(Vec2(44, 0))], isClosed: false)])
        let layer = Layer(name: "L", content: .shape(ShapeContent(geometry: .path(path), fills: [], strokes: [stroke])),
                          size: Size2(44, 0), position: Vec2(32, 32))
        let project = Project(composition: Composition(width: 64, height: 64, background: Background(isTransparent: true)),
                              layers: [layer])
        let renderer = try #require(OffscreenRenderer(pixelWidth: 64, pixelHeight: 64))
        return try #require(renderer.image(of: evaluate(project, at: 0)))
    }

    @Test func aTrimFromBothEndsLeavesTheMiddleOpen() throws {
        var stroke = Stroke(paint: .solid(RGBA(1, 0, 0)), width: 4)
        stroke.trim = TrimRange(direction: .toMiddle, amount: 0.5)
        // A quarter of the line from each end: x 10 to 21 and 43 to 54.
        let image = try line(stroke)
        #expect(alpha(image, 13, 32) > 200 && alpha(image, 51, 32) > 200)
        #expect(alpha(image, 32, 32) == 0 && alpha(image, 25, 32) == 0 && alpha(image, 39, 32) == 0)
    }

    @Test func dotsAreRoundAndSpacedByTheirGap() throws {
        var stroke = Stroke(paint: .solid(RGBA(1, 0, 0)), width: 4, dashPattern: [0, 4])
        stroke.dotted = true
        // Dots 4 across, 8 apart from the line's start: centres at 10, 18, 26...
        let image = try line(stroke)
        #expect(alpha(image, 18, 32) > 200 && alpha(image, 26, 32) > 200)
        #expect(alpha(image, 22, 32) == 0)
        // Round: nothing at a dot's corner.
        #expect(alpha(image, 20, 34) < 60)
    }

    @Test func aTiltDrawsInPerspective() throws {
        // Turned 60° side to side, seen from 100 px: the right side, gone
        // away, is shorter (y 18 to 46 at x 39); the near left side longer
        // (y 13 to 51 at x 23).
        let image = try square { $0.tilt = Tilt(x: 0, y: 60, depth: 100) }
        #expect(alpha(image, 24, 15) > 200, "the near side stands taller")
        #expect(alpha(image, 37, 16) == 0, "the far side is shorter")
        #expect(alpha(image, 37, 20) > 200)
        #expect(alpha(image, 24, 32) > 200)
        #expect(alpha(image, 20, 32) == 0, "and it is narrower than it was")
        #expect(alpha(image, 42, 32) == 0)
    }
}
