import Foundation
import MotionModel

/// Every shape kind as a plain bezier path in the layer's own pixel space, so
/// a renderer only ever has to draw paths.
enum ShapePaths {
    /// The handle length that makes a cubic bezier approximate a quarter circle.
    static let kappa = 0.5522847498

    static func rectangle(_ size: Size2, radii: CornerRadii) -> BezierPath {
        let w = max(size.width, 0), h = max(size.height, 0)
        // A radius larger than half the shorter side would fold back on itself.
        let limit = min(w, h) / 2
        let tl = min(max(radii.topLeft, 0), limit), tr = min(max(radii.topRight, 0), limit)
        let br = min(max(radii.bottomRight, 0), limit), bl = min(max(radii.bottomLeft, 0), limit)
        var points: [PathPoint] = []

        let smoothing = min(max(radii.smoothing, 0), 1)

        func corner(_ p: Vec2, radius r: Double, inDir: Vec2, outDir: Vec2) {
            // `inDir` points back along the incoming edge, `outDir` along the outgoing one.
            guard r > 0 else {
                points.append(PathPoint(p))
                return
            }
            if smoothing > 0 {
                smooth(p, radius: r, along: Vec2(-inDir.x, -inDir.y), then: outDir)
                return
            }
            let start = Vec2(p.x + inDir.x * r, p.y + inDir.y * r)
            let end = Vec2(p.x + outDir.x * r, p.y + outDir.y * r)
            let k = r * kappa
            points.append(PathPoint(start, outHandle: Vec2(-inDir.x * k, -inDir.y * k)))
            points.append(PathPoint(end, inHandle: Vec2(-outDir.x * k, -outDir.y * k)))
        }

        /// Figma's smoothed corner (its squircle, as its own write-up and
        /// the figma-squircle library give it): a curve easing out of the
        /// side, a shorter arc of the circle, and a curve easing into the
        /// next side. `u` runs along the side coming in, `v` along the one
        /// going out; the corner takes `reach` of each, never more than
        /// half the shorter side.
        func smooth(_ p: Vec2, radius r: Double, along u: Vec2, then v: Vec2) {
            let amount = min(smoothing, max(limit / r - 1, 0))
            let reach = min((1 + amount) * r, limit)
            let sweep = 90 * (1 - amount) * .pi / 180
            let chord = sin(sweep / 2) * r * 2.0.squareRoot()
            let lead = (.pi / 2 - sweep) / 2
            let run = r * tan(lead / 2)
            let lean = 45 * amount * .pi / 180
            let c = run * cos(lean), d = c * tan(lean)
            let b = (reach - chord - c - d) / 3, a = 2 * b
            // A place `x` along the side coming in from where the corner
            // starts and `y` along the side going out.
            func at(_ x: Double, _ y: Double) -> Vec2 {
                Vec2(p.x + u.x * (x - reach) + v.x * y, p.y + u.y * (x - reach) + v.y * y)
            }
            func offset(_ x: Double, _ y: Double) -> Vec2 { Vec2(u.x * x + v.x * y, u.y * x + v.y * y) }
            let arcStart = (x: a + b + c, y: d), arcEnd = (x: a + b + c + chord, y: d + chord)
            // The circle's centre sits `r` in from both sides.
            let centre = (x: reach - r, y: r)
            let handle = 4.0 / 3 * tan(sweep / 4)
            let leave = offset(-(arcStart.y - centre.y) * handle, (arcStart.x - centre.x) * handle)
            let arrive = offset((arcEnd.y - centre.y) * handle, -(arcEnd.x - centre.x) * handle)
            points.append(PathPoint(at(0, 0), outHandle: offset(a, 0)))
            if chord > 1e-6 {
                points.append(PathPoint(at(arcStart.x, arcStart.y), inHandle: offset(-c, -d), outHandle: leave))
                points.append(PathPoint(at(arcEnd.x, arcEnd.y), inHandle: arrive, outHandle: offset(d, c)))
            } else {
                points.append(PathPoint(at(arcStart.x, arcStart.y), inHandle: offset(-c, -d), outHandle: offset(d, c)))
            }
            points.append(PathPoint(at(reach, reach), inHandle: offset(0, -a)))
        }

        corner(Vec2(0, 0), radius: tl, inDir: Vec2(0, 1), outDir: Vec2(1, 0))
        corner(Vec2(w, 0), radius: tr, inDir: Vec2(-1, 0), outDir: Vec2(0, 1))
        corner(Vec2(w, h), radius: br, inDir: Vec2(0, -1), outDir: Vec2(-1, 0))
        corner(Vec2(0, h), radius: bl, inDir: Vec2(1, 0), outDir: Vec2(0, -1))
        return BezierPath(subpaths: [Subpath(points: points, isClosed: true)])
    }

    /// A box with a corner of its own reach each way (across, down):
    /// top-left, top-right, bottom-right, bottom-left.
    static func box(minX: Double, minY: Double, maxX: Double, maxY: Double, corners: [(x: Double, y: Double)]) -> BezierPath {
        let w = maxX - minX, h = maxY - minY
        func fit(_ c: (x: Double, y: Double)) -> (x: Double, y: Double) {
            c.x > 0 && c.y > 0 ? (min(c.x, w / 2), min(c.y, h / 2)) : (0, 0)
        }
        let tl = fit(corners[0]), tr = fit(corners[1]), br = fit(corners[2]), bl = fit(corners[3])
        var points: [PathPoint] = []
        func corner(_ p: Vec2, _ start: Vec2, _ end: Vec2) {
            if start == p || end == p {
                points.append(PathPoint(p))
                return
            }
            points.append(PathPoint(start, outHandle: Vec2((p.x - start.x) * kappa, (p.y - start.y) * kappa)))
            points.append(PathPoint(end, inHandle: Vec2((p.x - end.x) * kappa, (p.y - end.y) * kappa)))
        }
        corner(Vec2(minX, minY), Vec2(minX, minY + tl.y), Vec2(minX + tl.x, minY))
        corner(Vec2(maxX, minY), Vec2(maxX - tr.x, minY), Vec2(maxX, minY + tr.y))
        corner(Vec2(maxX, maxY), Vec2(maxX, maxY - br.y), Vec2(maxX - br.x, maxY))
        corner(Vec2(minX, maxY), Vec2(minX + bl.x, maxY), Vec2(minX, maxY - bl.y))
        return BezierPath(subpaths: [Subpath(points: points, isClosed: true)])
    }

    /// A border with a width of its own on each side, as the area between
    /// two outlines (fill it even-odd). Inside, the outer one is the
    /// shape's own `outline`; outside, the inner one is; centred, each is
    /// half a width away. A corner's reach grows or shrinks by the widths
    /// of the two sides it joins, as CSS and Figma do, and a square corner
    /// stays square.
    static func border(_ size: Size2, radii: CornerRadii, sides: StrokeSides, alignment: StrokeAlignment,
                       outline: BezierPath) -> BezierPath {
        let w = max(size.width, 0), h = max(size.height, 0)
        let limit = min(w, h) / 2
        let r = [radii.topLeft, radii.topRight, radii.bottomRight, radii.bottomLeft].map { min(max($0, 0), limit) }
        // How far out and how far in each outline is, as a share of the width.
        let (out, into): (Double, Double) = alignment == .inside ? (0, 1) : alignment == .outside ? (1, 0) : (0.5, 0.5)
        func ring(_ share: Double, grows: Bool) -> BezierPath {
            let t = sides.top * share, rt = sides.right * share, b = sides.bottom * share, l = sides.left * share
            let sign = grows ? 1.0 : -1.0
            func corner(_ radius: Double, _ x: Double, _ y: Double) -> (x: Double, y: Double) {
                radius > 0 ? (radius + sign * x, radius + sign * y) : (0, 0)
            }
            return box(minX: -sign * l, minY: -sign * t, maxX: w + sign * rt, maxY: h + sign * b,
                       corners: [corner(r[0], l, t), corner(r[1], rt, t), corner(r[2], rt, b), corner(r[3], l, b)])
        }
        let outer = out > 0 ? ring(out, grows: true) : outline
        let innerFits = w - (sides.left + sides.right) * into > 0 && h - (sides.top + sides.bottom) * into > 0
        guard innerFits else { return outer }
        let inner = into > 0 ? ring(into, grows: false) : outline
        return BezierPath(subpaths: outer.subpaths + inner.subpaths)
    }

    static func ellipse(_ size: Size2) -> BezierPath {
        let rx = size.width / 2, ry = size.height / 2
        let kx = rx * kappa, ky = ry * kappa
        let c = Vec2(rx, ry)
        let points = [
            PathPoint(Vec2(c.x, 0), inHandle: Vec2(-kx, 0), outHandle: Vec2(kx, 0)),
            PathPoint(Vec2(size.width, c.y), inHandle: Vec2(0, -ky), outHandle: Vec2(0, ky)),
            PathPoint(Vec2(c.x, size.height), inHandle: Vec2(kx, 0), outHandle: Vec2(-kx, 0)),
            PathPoint(Vec2(0, c.y), inHandle: Vec2(0, ky), outHandle: Vec2(0, -ky)),
        ]
        return BezierPath(subpaths: [Subpath(points: points, isClosed: true)])
    }

    /// An ellipse, or a slice or ring of one. The slice runs clockwise from
    /// `arc.start` to `arc.end`, in degrees from three o'clock. A hole makes
    /// the inner edge a smaller copy of the outer one; with no hole, a slice
    /// is a pie wedge to the centre.
    static func ellipse(_ size: Size2, arc: EllipseArc) -> BezierPath {
        let inner = min(max(arc.innerRadius, 0), 0.999)
        if arc.isWhole {
            guard inner > 0 else { return ellipse(size) }
            // A ring: the outer ellipse clockwise, the inner one the other way
            // round, so the middle is left empty.
            let outer = ellipse(size).subpaths[0]
            let w = size.width * inner, h = size.height * inner
            let hole = ellipse(Size2(w, h)).subpaths[0]
            let offset = Vec2((size.width - w) / 2, (size.height - h) / 2)
            let reversed = hole.points.reversed().map { p in
                PathPoint(p.position + offset, inHandle: p.outHandle, outHandle: p.inHandle)
            }
            return BezierPath(subpaths: [outer, Subpath(points: Array(reversed), isClosed: true)])
        }
        let rx = size.width / 2, ry = size.height / 2
        let center = Vec2(rx, ry)
        var sweep = (arc.end - arc.start).truncatingRemainder(dividingBy: 360)
        if sweep < 0 { sweep += 360 }
        var points = arcPoints(center: center, rx: rx, ry: ry, from: arc.start, sweep: sweep)
        if inner > 0 {
            let back = arcPoints(center: center, rx: rx * inner, ry: ry * inner, from: arc.start + sweep, sweep: -sweep)
            points += back
        } else {
            points.append(PathPoint(center))
        }
        return BezierPath(subpaths: [Subpath(points: points, isClosed: true)])
    }

    /// Points along an elliptical arc, in cubic pieces of at most 90° each.
    private static func arcPoints(center: Vec2, rx: Double, ry: Double, from start: Double, sweep: Double) -> [PathPoint] {
        let pieces = max(1, Int((abs(sweep) / 90).rounded(.up)))
        let step = sweep / Double(pieces) * .pi / 180
        let k = 4.0 / 3.0 * tan(step / 4)
        var points: [PathPoint] = []
        for i in 0...pieces {
            let a = start * .pi / 180 + Double(i) * step
            let p = Vec2(center.x + cos(a) * rx, center.y + sin(a) * ry)
            // The tangent, scaled to the handle length for this piece.
            let tangent = Vec2(-sin(a) * rx * k, cos(a) * ry * k)
            points.append(PathPoint(p, inHandle: i == 0 ? .zero : Vec2(-tangent.x, -tangent.y),
                                    outHandle: i == pieces ? .zero : tangent))
        }
        return points
    }

    static func line(_ size: Size2) -> BezierPath {
        BezierPath(subpaths: [Subpath(points: [PathPoint(Vec2(0, size.height / 2)),
                                               PathPoint(Vec2(size.width, size.height / 2))],
                                      isClosed: false)])
    }

    /// Corners evenly round the box's inscribed ellipse, the first straight
    /// up, each to be rounded by `cornerRadius`.
    static func polygonPoints(_ size: Size2, sides: Int, cornerRadius: Double = 0) -> BezierPath {
        let n = FileSafety.corners(sides)
        return closed(size, count: n, cornerRadius: cornerRadius) { _ in 1 }
    }

    static func polygon(_ size: Size2, sides: Int, cornerRadius: Double = 0) -> BezierPath {
        polygonPoints(size, sides: sides, cornerRadius: cornerRadius).roundingCorners()
    }

    static func starPoints(_ size: Size2, points: Int, innerRadius: Double, cornerRadius: Double = 0) -> BezierPath {
        let n = FileSafety.corners(points)
        return closed(size, count: n * 2, cornerRadius: cornerRadius) { $0.isMultiple(of: 2) ? 1 : max(innerRadius, 0) }
    }

    static func star(_ size: Size2, points: Int, innerRadius: Double, cornerRadius: Double = 0) -> BezierPath {
        starPoints(size, points: points, innerRadius: innerRadius, cornerRadius: cornerRadius).roundingCorners()
    }

    /// A rectangle's four corners, sharp, each carrying its radius: the
    /// points it is edited by.
    static func rectanglePoints(_ size: Size2, radii: CornerRadii) -> BezierPath {
        let w = max(size.width, 0), h = max(size.height, 0)
        return BezierPath(subpaths: [Subpath(points: [
            PathPoint(Vec2(0, 0), cornerRadius: radii.topLeft),
            PathPoint(Vec2(w, 0), cornerRadius: radii.topRight),
            PathPoint(Vec2(w, h), cornerRadius: radii.bottomRight),
            PathPoint(Vec2(0, h), cornerRadius: radii.bottomLeft),
        ], isClosed: true)])
    }

    private static func closed(_ size: Size2, count: Int, cornerRadius: Double, radius: (Int) -> Double) -> BezierPath {
        let rx = size.width / 2, ry = size.height / 2
        let points = (0..<count).map { i -> PathPoint in
            let angle = -Double.pi / 2 + Double(i) * 2 * .pi / Double(count)
            let r = radius(i)
            return PathPoint(Vec2(rx + cos(angle) * rx * r, ry + sin(angle) * ry * r), cornerRadius: cornerRadius)
        }
        return BezierPath(subpaths: [Subpath(points: points, isClosed: true)])
    }
}
