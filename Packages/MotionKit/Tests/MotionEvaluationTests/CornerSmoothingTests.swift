import Foundation
import Testing
@testable import MotionEvaluation
import MotionModel

/// Figma's corner smoothing on a rounded rectangle.
@Suite struct CornerSmoothingTests {
    /// A cubic's point at `t`, from two path points with handles.
    private func point(_ a: PathPoint, _ b: PathPoint, _ t: Double) -> Vec2 {
        let p0 = a.position, p3 = b.position
        let p1 = Vec2(p0.x + a.outHandle.x, p0.y + a.outHandle.y), p2 = Vec2(p3.x + b.inHandle.x, p3.y + b.inHandle.y)
        let m = 1 - t
        func mix(_ k: KeyPath<Vec2, Double>) -> Double {
            m * m * m * p0[keyPath: k] + 3 * m * m * t * p1[keyPath: k] + 3 * m * t * t * p2[keyPath: k] + t * t * t * p3[keyPath: k]
        }
        return Vec2(mix(\.x), mix(\.y))
    }

    @Test func aSmoothedCornerReachesFurtherAndKeepsItsCircle() {
        let plain = ShapePaths.rectangle(Size2(400, 400), radii: CornerRadii(all: 50)).subpaths[0].points
        #expect(plain.count == 8)
        let smooth = ShapePaths.rectangle(Size2(400, 400), radii: CornerRadii(topLeft: 50, topRight: 50, bottomRight: 50, bottomLeft: 50,
                                                                             smoothing: 0.6)).subpaths[0].points
        #expect(smooth.count == 16)
        // The top-left corner starts 1.6 radii down the left side and ends
        // as far along the top.
        #expect(abs(smooth[0].position.x) < 1e-9 && abs(smooth[0].position.y - 80) < 1e-9)
        #expect(abs(smooth[3].position.x - 80) < 1e-9 && abs(smooth[3].position.y) < 1e-9)
        // Its middle stretch is the circle's own arc.
        let middle = point(smooth[1], smooth[2], 0.5)
        #expect(abs(hypot(middle.x - 50, middle.y - 50) - 50) < 0.01)
        #expect(abs(middle.x - middle.y) < 1e-9)
        // Every point of the corner stays inside the box and outside the
        // circle's own corner cut (it only ever adds to a plain corner).
        for i in 0..<3 {
            for step in 0...10 {
                let p = point(smooth[i], smooth[i + 1], Double(step) / 10)
                #expect(p.x >= -1e-9 && p.y >= -1e-9)
                if p.x < 50, p.y < 50 { #expect(hypot(p.x - 50, p.y - 50) <= 50 + 0.2, "\(i) \(step) \(p)") }
            }
        }
    }

    @Test func smoothingGivesWayWhereThereIsNoRoom() {
        // A pill: the radius takes the whole half side, so nothing is left to smooth with.
        let pill = ShapePaths.rectangle(Size2(200, 100), radii: CornerRadii(topLeft: 50, topRight: 50, bottomRight: 50, bottomLeft: 50,
                                                                           smoothing: 1)).subpaths[0].points
        let first = pill[0].position
        #expect(abs(first.y - 50) < 1e-9)
        for p in pill { #expect(p.position.x.isFinite && p.position.y.isFinite) }
    }

    @Test func smoothingIsLeftOutOfFilesAtNone() throws {
        let plain = try JSONEncoder().encode(CornerRadii(all: 8))
        #expect(!String(decoding: plain, as: UTF8.self).contains("smoothing"))
        var smooth = CornerRadii(all: 8)
        smooth.smoothing = 0.6
        #expect(try JSONDecoder().decode(CornerRadii.self, from: JSONEncoder().encode(smooth)) == smooth)
        #expect(try JSONDecoder().decode(CornerRadii.self, from: plain).smoothing == 0)
    }
}
