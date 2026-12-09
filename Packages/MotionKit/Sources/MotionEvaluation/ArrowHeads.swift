import Foundation
import MotionModel

/// The heads on the ends of an open line: Figma's arrow, triangle, circle
/// and diamond ends. Sized from the stroke's width, by eye against Figma.
enum ArrowHeads {
    /// The heads for every open stretch of `path`: `lines` to be stroked at
    /// the stroke's width, `fills` to be filled.
    static func heads(on path: BezierPath, start: ArrowHead, end: ArrowHead, width: Double) -> (lines: BezierPath?, fills: BezierPath?) {
        guard start != .none || end != .none, width > 0 else { return (nil, nil) }
        var lines: [Subpath] = [], fills: [Subpath] = []
        for subpath in path.subpaths where !subpath.isClosed && subpath.points.count >= 2 {
            let points = subpath.points
            if start != .none, let first = points.first {
                let next = points[1]
                let toward = first.outHandle != .zero ? Vec2(first.position.x + first.outHandle.x, first.position.y + first.outHandle.y)
                    : next.inHandle != .zero ? Vec2(next.position.x + next.inHandle.x, next.position.y + next.inHandle.y) : next.position
                add(start, at: first.position, from: toward, width: width, lines: &lines, fills: &fills)
            }
            if end != .none, let last = points.last {
                let before = points[points.count - 2]
                let from = last.inHandle != .zero ? Vec2(last.position.x + last.inHandle.x, last.position.y + last.inHandle.y)
                    : before.outHandle != .zero ? Vec2(before.position.x + before.outHandle.x, before.position.y + before.outHandle.y)
                    : before.position
                add(end, at: last.position, from: from, width: width, lines: &lines, fills: &fills)
            }
        }
        return (lines.isEmpty ? nil : BezierPath(subpaths: lines), fills.isEmpty ? nil : BezierPath(subpaths: fills))
    }

    /// One head at `p`, pointing away from `from`.
    private static func add(_ head: ArrowHead, at p: Vec2, from: Vec2, width w: Double, lines: inout [Subpath], fills: inout [Subpath]) {
        let length = hypot(p.x - from.x, p.y - from.y)
        guard length > 1e-9 else { return }
        let d = Vec2((p.x - from.x) / length, (p.y - from.y) / length), n = Vec2(-d.y, d.x)
        func at(_ along: Double, _ across: Double) -> PathPoint {
            PathPoint(Vec2(p.x + d.x * along + n.x * across, p.y + d.y * along + n.y * across))
        }
        switch head {
        case .none:
            break
        case .lines:
            let arm = w * 2.5
            lines.append(Subpath(points: [at(-arm, arm), at(0, 0), at(-arm, -arm)], isClosed: false))
        case .triangle:
            // Its tip a little past the line's end, where the triangle is
            // as wide as the line, so the line's square end stays inside.
            let tip = w * 0.866, side = w * 4, height = side * 0.866
            fills.append(Subpath(points: [at(tip, 0), at(tip - height, side / 2), at(tip - height, -side / 2)], isClosed: true))
        case .diamond:
            let r = w * 2.2
            fills.append(Subpath(points: [at(r, 0), at(0, r), at(-r, 0), at(0, -r)], isClosed: true))
        case .circle:
            let r = w * 1.75, k = r * ShapePaths.kappa
            func point(_ along: Double, _ across: Double, _ ha: Double, _ hc: Double) -> PathPoint {
                var q = at(along, across)
                q.inHandle = Vec2(-(d.x * ha + n.x * hc), -(d.y * ha + n.y * hc))
                q.outHandle = Vec2(d.x * ha + n.x * hc, d.y * ha + n.y * hc)
                return q
            }
            fills.append(Subpath(points: [point(r, 0, 0, k), point(0, r, -k, 0), point(-r, 0, 0, -k), point(0, -r, k, 0)], isClosed: true))
        }
    }
}
