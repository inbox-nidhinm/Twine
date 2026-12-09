import Foundation
import AppKit
import CryptoKit
import MotionModel
import MotionEvaluation
import MotionEditing

/// What the Twine plugin for Figma copies: the selected layers, described as
/// Twine can build them, with every picture they use.
///
/// The plugin decides what Twine cannot hold and sends that part already
/// flattened, as a picture Figma drew (`picture`) or as Figma's own SVG of it
/// (`svg`); everything else comes as plain values in Figma's terms. Each
/// layer's transform is its absolute one in Figma, so groups, whose
/// children Figma measures from the frame around them, need no special care.
public struct FigmaPayload: Codable, Sendable {
    /// Always `twine.figma`: how Twine knows the clipboard holds one.
    public var format: String
    public var version: Int
    public var nodes: [Node]
    /// Picture fills' bytes, base64, by Figma's image hash.
    public var images: [String: String]
    /// What the plugin had to leave out, in words, to show.
    public var warnings: [String]?

    public static let formatName = "twine.figma"

    public struct Node: Codable, Sendable {
        public var kind: String
        public var name: String
        public var visible: Bool?
        public var locked: Bool?
        public var opacity: Double?
        public var blend: String?
        /// Figma's absolute transform as `a b c d tx ty`: x' = a·x + c·y + tx.
        public var transform: [Double]
        public var width: Double
        public var height: Double
        public var fills: [Paint]?
        public var strokes: [Paint]?
        public var strokeWeight: Double?
        /// A border's width on each side: top, right, bottom, left.
        public var strokeSides: [Double]?
        /// Figma's caps on an open line's two ends, where they are arrows
        /// or the like; for a vector, `caps` holds each end's by place
        /// instead, as [x, y] with the name in `capNames`.
        public var startCap: String?
        public var endCap: String?
        public var caps: [[Double]]?
        public var capNames: [String]?
        public var strokeAlign: String?
        public var dash: [Double]?
        public var cap: String?
        public var join: String?
        /// Top-left, top-right, bottom-right, bottom-left.
        public var radii: [Double]?
        /// Figma's corner smoothing, 0 to 1.
        public var smoothing: Double?
        public var effects: [Effect]?
        public var clips: Bool?
        public var isMask: Bool?
        public var maskType: String?
        public var children: [Node]?
        /// A boolean shape whose merged outline the copy lacked: Figma's
        /// operation (`UNION`, `SUBTRACT`, `INTERSECT`, `XOR`) on its
        /// children, which Twine works out.
        public var op: String?
        /// Ellipses: Figma's arc, in radians clockwise from three o'clock.
        public var arc: Arc?
        /// Polygons' sides and stars' points; stars' inner radius as a
        /// fraction.
        public var count: Int?
        public var inner: Double?
        /// Vectors: their outlines in their own space.
        public var paths: [PathData]?
        /// Vectors: their rounded points as `x y radius`, in their own
        /// space. Figma keeps these on its vector network; the outlines
        /// are sharp.
        public var corners: [[Double]]?
        public var text: Text?
        /// Pictures: Figma's drawing, and its box in the page.
        public var png: String?
        public var svg: String?
        public var bounds: [Double]?
    }

    public struct Paint: Codable, Sendable {
        public var type: String
        public var visible: Bool?
        public var opacity: Double?
        /// A fill's own blend mode, by Figma's name; nil is Normal.
        public var blend: String?
        public var color: Color?
        public var stops: [Stop]?
        /// Gradients: `a b c d tx ty`, from the layer's box (0 to 1) into
        /// the gradient's own space.
        public var transform: [Double]?
        public var image: String?
        public var scaleMode: String?
        public var imageTransform: [Double]?
        public var scalingFactor: Double?
        public var rotation: Double?
        /// Pictures: Figma's colour adjustments, each -1 to 1, by its name
        /// (`exposure`, `contrast`, `saturation`, `temperature`, `tint`,
        /// `highlights`, `shadows`).
        public var filters: [String: Double]?
    }

    public struct Color: Codable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double
        public var a: Double?
    }

    public struct Stop: Codable, Sendable {
        public var position: Double
        public var color: Color
    }

    public struct Effect: Codable, Sendable {
        public var type: String
        public var visible: Bool?
        public var color: Color?
        public var offset: Offset?
        public var radius: Double?
        public var spread: Double?
        /// Glass only: Figma's own numbers, its frost being `radius`.
        public var lightIntensity: Double?
        public var lightAngle: Double?
        public var refraction: Double?
        public var depth: Double?
        public var dispersion: Double?
        public var splay: Double?
        /// A progressive blur: the radius at `rampStart`, the blur's own at
        /// `rampEnd`, both `x y` in fractions of the layer's box.
        public var startRadius: Double?
        public var rampStart: [Double]?
        public var rampEnd: [Double]?
        /// Noise: MONOTONE, DUOTONE or MULTITONE, its grain size, density,
        /// second colour and (multitone) strength. Texture shares the size.
        public var noiseType: String?
        public var noiseSize: Double?
        public var density: Double?
        public var secondaryColor: Color?
        public var opacity: Double?
        /// Texture: whether the layer keeps its outline (Figma's default).
        public var clipToShape: Bool?
    }

    public struct Offset: Codable, Sendable {
        public var x: Double
        public var y: Double
    }

    public struct Arc: Codable, Sendable {
        public var start: Double
        public var end: Double
        public var inner: Double
    }

    public struct PathData: Codable, Sendable {
        public var rule: String
        public var d: String
    }

    public struct Text: Codable, Sendable {
        public var characters: String
        public var family: String
        public var style: String
        public var size: Double
        public var letterSpacing: Double?
        public var lineHeight: Double?
        public var align: String?
        public var autoResize: String?
        /// OpenType features set by hand, by four-letter tag: 1 on, 0 off.
        public var features: [String: Int]?
        /// UNDERLINE or STRIKETHROUGH; UPPER, LOWER, TITLE or small caps.
        public var decoration: String?
        public var textCase: String?
        public var paragraphSpacing: Double?
        public var paragraphIndent: Double?
        /// TOP, CENTER or BOTTOM, in a box of a fixed height.
        public var alignVertical: String?
        /// Cut with an ellipsis: after `maxLines`, or where its box ends.
        public var truncates: Bool?
        public var maxLines: Int?
        /// Stretches set in their own way, in order, covering the text.
        public var segments: [Segment]?
        /// Each paragraph's place in a list, where the copy gives it so.
        public var lines: [Line]?
    }

    /// A stretch of text, counted in UTF-16 units: whatever it gives
    /// stands in for the text's own there.
    public struct Segment: Codable, Sendable {
        public var start: Int
        public var end: Int
        public var family: String?
        public var style: String?
        public var size: Double?
        public var letterSpacing: Double?
        public var decoration: String?
        public var textCase: String?
        public var color: Color?
        /// ORDERED, UNORDERED or NONE, and how deep.
        public var list: String?
        public var indentation: Int?
    }

    public struct Line: Codable, Sendable {
        public var list: String?
        public var indentation: Int?
    }
}

/// The plugin's copy made into Twine layers.
public enum FigmaImport {
    /// Figma's end caps that are heads; its plain ones are the stroke's cap.
    static func head(_ cap: String?) -> ArrowHead {
        switch cap {
        case "ARROW_LINES": .lines
        case "ARROW_EQUILATERAL", "TRIANGLE_FILLED": .triangle
        case "CIRCLE_FILLED": .circle
        case "DIAMOND_FILLED": .diamond
        default: .none
        }
    }

    /// The most sides or points a pasted polygon or star keeps, as many as
    /// the inspector offers.
    static let maxPoints = 60

    public struct Result: Sendable {
        /// The selected layers, back to front, placed in Figma's page space.
        public var layers: [Layer]
        /// The box around them in that space.
        public var bounds: Box
        public var media: [SVGImport.EmbeddedMedia]
        /// Fonts the text uses that this Mac does not have, shown in a
        /// stand-in until they are installed.
        public var missingFonts: [String]
        /// What the plugin left out, in words.
        public var warnings: [String]
    }

    public enum ReadError: Error, Equatable {
        case notAPayload, newerVersion, empty
        /// Its SVG parts together need more drawing than any paste should.
        case tooComplex
    }

    /// Whether `text` is a copy from the plugin, without reading it all.
    public static func isPayload(_ text: String) -> Bool {
        text.prefix(80).contains("\"\(FigmaPayload.formatName)\"")
    }

    /// `budget` is what the paste's SVG parts may have the system draw,
    /// together.
    public static func read(_ text: String, budget: SVGImport.Budget = SVGImport.Budget()) throws -> Result {
        // Any app can put text on the clipboard, so its numbers are held in
        // range as a project file's are, before and after building.
        guard isPayload(text),
              let payload = try? JSONDecoder().decode(FigmaPayload.self, from: FileSafety.numbersHeld(Data(text.utf8))),
              payload.format == FigmaPayload.formatName else { throw ReadError.notAPayload }
        return try read(payload, budget: budget)
    }

    /// A payload already read: the plugin's, or one made from Figma's own
    /// copy (`FigmaClipboard`), whose downloaded pictures come as
    /// `pictures`, by Figma's hash.
    public static func read(_ payload: FigmaPayload, pictures: [String: Data] = [:],
                            budget: SVGImport.Budget = SVGImport.Budget()) throws -> Result {
        guard payload.version <= 1 else { throw ReadError.newerVersion }
        var builder = FigmaBuilder(images: payload.images, pictures: pictures, budget: budget)
        let layers = FileSafety.held(Finite.layers(builder.layers(payload.nodes, parent: .identity)))
        guard !builder.tooComplex else { throw ReadError.tooComplex }
        let boxes = layers.compactMap(Arrangement.box(of:))
        guard let first = boxes.first else { throw ReadError.empty }
        return Result(layers: layers, bounds: boxes.dropFirst().reduce(first) { $0.union($1) },
                      media: builder.media, missingFonts: builder.missingFonts.sorted(),
                      warnings: (payload.warnings ?? []) + builder.warnings)
    }
}

// MARK: - Building

private struct FigmaBuilder {
    let images: [String: String]
    /// Pictures downloaded for a copy from Figma itself, by hash.
    let pictures: [String: Data]
    var media: [SVGImport.EmbeddedMedia] = []
    /// Figma image hashes already added, by the id Twine gave them.
    private var added: [String: UUID] = [:]
    private(set) var missingFonts: Set<String> = []
    /// What every SVG in the paste may have drawn by the system, together.
    private let budget: SVGImport.Budget
    /// Set when an SVG was past the budget or its own limits.
    private(set) var tooComplex = false
    /// What could not be built as it was, in words.
    private(set) var warnings: [String] = []

    init(images: [String: String], pictures: [String: Data], budget: SVGImport.Budget) {
        self.images = images
        self.pictures = pictures
        self.budget = budget
    }

    /// Siblings, back to front. A mask masks every sibling in front of it
    /// until the next mask, in Figma and Twine alike, so it comes in as it
    /// is. A group or frame Twine cannot draw as a mask comes in as itself.
    mutating func layers(_ nodes: [FigmaPayload.Node], parent: Affine) -> [Layer] {
        var out: [Layer] = []
        for node in nodes {
            guard var layer = self.layer(node, parent: parent) else { continue }
            if node.isMask == true, layer.canMask {
                if node.maskType == "VECTOR", var look = layer.look {
                    // An outline mask ignores how see-through its fill is.
                    look.fills = [Fill(paint: .color(.black))]
                    layer.look = look
                }
                layer.isMask = true
                layer.masksByLuminance = node.maskType == "LUMINANCE"
            }
            out.append(layer)
        }
        return out
    }

    private static func affine(_ v: [Double]) -> Affine {
        guard v.count == 6 else { return .identity }
        return Affine(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    mutating func layer(_ node: FigmaPayload.Node, parent: Affine) -> Layer? {
        let absolute = Self.affine(node.transform)
        let intoParent = parent.inverted ?? .identity
        let size = Size2(max(node.width, 0), max(node.height, 0))
        var layer: Layer
        // Where the layer's box starts in the space Figma measures it in:
        // the origin, except for a vector, whose outline sets its box.
        var origin = Vec2.zero
        switch node.kind {
        case "frame", "group":
            let children = layers(node.children ?? [], parent: absolute)
            if node.kind == "frame" {
                var frame = LayerFactory.frame(in: Box(origin: .zero, size: size), name: node.name)
                if case .group(var g) = frame.content {
                    var look = fills(node)
                    let corners = radii(node)
                    // Children are stored back to front: the picture goes behind them all.
                    g.children = (background(of: &look, size: size, radii: corners).map { [$0] } ?? []) + children
                    g.clipsContent = node.clips ?? false
                    g.frame = FrameStyle(fills: look, strokes: strokes(node, closed: true), cornerRadii: corners)
                    frame.content = .group(g)
                }
                layer = frame
            } else {
                layer = LayerFactory.group(in: Box(origin: .zero, size: size), children: children, name: node.name)
            }
        case "rectangle":
            layer = shape(.rectangle(cornerRadii: radii(node)), node, size: size, closed: true)
        case "ellipse":
            let arc = node.arc.map { EllipseArc(start: $0.start * 180 / .pi, end: $0.end * 180 / .pi, innerRadius: $0.inner) } ?? .full
            layer = shape(.ellipse(arc: arc.isWhole && arc.innerRadius == 0 ? .full : arc), node, size: size, closed: true)
        case "polygon":
            layer = shape(.polygon(sides: min(max(node.count ?? 3, 3), FigmaImport.maxPoints), cornerRadius: max(node.radii?.first ?? 0, 0)),
                          node, size: size, closed: true)
        case "star":
            layer = shape(.star(points: min(max(node.count ?? 5, 3), FigmaImport.maxPoints), innerRadius: node.inner ?? 0.4,
                                cornerRadius: node.radii?.first ?? 0), node, size: size, closed: true)
        case "line":
            layer = shape(.line, node, size: Size2(size.width, 0), closed: false)
        case "vector":
            guard let made = vector(node) else { return nil }
            (layer, origin) = made
        case "text":
            guard let made = text(node, size: size) else { return nil }
            (layer, origin) = made
        case "boolean":
            // Merged here into one outline; as its parts when one of them
            // has no outline to merge (text).
            var merged = node
            merged.children = nil
            if let d = mergedOutline(node, absolute: absolute) {
                merged.kind = "vector"
                merged.paths = [FigmaPayload.PathData(rule: "NONZERO", d: d)]
            } else {
                warnings.append("\(node.name) is a boolean shape, which came in as its separate parts.")
                merged = node
                merged.kind = "group"
                merged.fills = nil
                merged.strokes = nil
            }
            return self.layer(merged, parent: parent)
        case "picture":
            return picture(node, into: intoParent)
        case "svg":
            return svgLayer(node, into: intoParent)
        default:
            return nil
        }

        // Where the layer sits: its box's centre, turned and (for a mirrored
        // layer) flipped as Figma has it, in its parent's space.
        let local = absolute.then(intoParent)
        place(&layer, local: local, box: Box(origin: origin, size: layer.size))
        layer.name = node.name
        layer.isVisible = node.visible ?? true
        layer.isLocked = node.locked ?? false
        layer.opacity = min(max(node.opacity ?? 1, 0), 1)
        layer.blendMode = Self.blend(node.blend)
        // In Figma a fill's blend reaches what is behind a Pass Through
        // layer; in Twine only the layer's own does. A shape that is one
        // fill and nothing else draws the same with the mode on the layer.
        if node.blend == nil || node.blend == "PASS_THROUGH", case .shape(var s) = layer.content,
           !s.strokes.contains(where: \.isEnabled) {
            let shown = s.fills.indices.filter { s.fills[$0].isEnabled }
            if shown.count == 1, s.fills[shown[0]].blendMode != .normal {
                layer.blendMode = s.fills[shown[0]].blendMode
                s.fills[shown[0]].blendMode = .normal
                layer.content = .shape(s)
            }
        }
        layer.effects = (node.effects ?? []).compactMap(Self.effect)
        return layer
    }

    /// A layer placed so its box, in its own space, lands where `local` puts
    /// it: the anchor at the box's centre. Any matrix is a rotation of a
    /// skew of a scale, which is Twine's order, so a skewed layer lands
    /// exactly: what the turn and the two scales leave is a skew across.
    private func place(_ layer: inout Layer, local: Affine, box: Box) {
        let sx = hypot(local.a, local.b)
        let det = local.determinant
        layer.transform.anchor = Vec2(layer.size.width / 2, layer.size.height / 2)
        layer.transform.rotation = atan2(local.b, local.a) * 180 / .pi
        // Figma's layers do not scale; a mirrored one flips on its height.
        let sy = sx > 1e-9 ? det / sx : 1
        layer.transform.scale = Vec2(sx, sy)
        layer.transform.isScaleLinked = abs(sx - abs(sy)) < 1e-9
        // The second column, turned back, is (tan(skew) · sy, sy).
        let slant = abs(det) > 1e-12 ? (local.a * local.c + local.b * local.d) / det : 0
        let skew = atan(slant) * 180 / .pi
        layer.transform.skew = Vec2(abs(skew) < 1e-6 ? 0 : skew, 0)
        layer.transform.position = local.apply(box.center)
    }

    // MARK: Shapes

    private mutating func shape(_ geometry: ShapeGeometry, _ node: FigmaPayload.Node, size: Size2, closed: Bool) -> Layer {
        let content = ShapeContent(geometry: geometry, fills: closed ? fills(node) : [], strokes: strokes(node, closed: closed))
        return Layer(name: node.name, content: .shape(content), size: size, position: .zero)
    }

    /// A vector's outlines, fitted to their own box, which becomes the
    /// layer's, with where that box starts in the vector's own space.
    private mutating func vector(_ node: FigmaPayload.Node) -> (Layer, Vec2)? {
        let parts = node.paths ?? []
        var subpaths: [Subpath] = []
        for part in parts { subpaths += SVGPathData.parse(part.d).subpaths }
        let path = Self.rounding(BezierPath(subpaths: subpaths), at: node.corners ?? [])
        guard let bounds = path.bounds else { return nil }
        let local = path.transformed(by: .translation(Vec2(-bounds.minX, -bounds.minY)))
        let closed = subpaths.allSatisfy(\.isClosed)
        var content = ShapeContent(geometry: .path(local), fills: fills(node), strokes: strokes(node, closed: closed))
        content.fillRule = !parts.isEmpty && parts.allSatisfy({ $0.rule == "EVENODD" }) ? .evenOdd : .nonZero
        // Heads are kept on the vector's points in Figma: each end of the
        // first open stretch takes the one at its place.
        if let caps = node.caps, let names = node.capNames, caps.count == names.count,
           let open = subpaths.first(where: { !$0.isClosed && $0.points.count >= 2 }) {
            func head(at p: Vec2) -> ArrowHead {
                for (i, c) in caps.enumerated() where c.count == 2 && abs(c[0] - p.x) < 0.01 && abs(c[1] - p.y) < 0.01 {
                    return FigmaImport.head(names[i])
                }
                return .none
            }
            let start = head(at: open.points[0].position), end = head(at: open.points[open.points.count - 1].position)
            for i in content.strokes.indices {
                content.strokes[i].startHead = start
                content.strokes[i].endHead = end
            }
        }
        let layer = Layer(name: node.name, content: .shape(content), size: Size2(bounds.width, bounds.height), position: .zero)
        return (layer, Vec2(bounds.minX, bounds.minY))
    }

    /// Each point of `path` at one of `corners`' places takes its radius.
    static func rounding(_ path: BezierPath, at corners: [[Double]]) -> BezierPath {
        let rounded = corners.filter { $0.count == 3 && $0[2] > 0 }
        guard !rounded.isEmpty else { return path }
        var path = path
        for s in path.subpaths.indices {
            for i in path.subpaths[s].points.indices {
                let p = path.subpaths[s].points[i].position
                if let corner = rounded.first(where: { abs($0[0] - p.x) < 0.01 && abs($0[1] - p.y) < 0.01 }) {
                    path.subpaths[s].points[i].cornerRadius = corner[2]
                }
            }
        }
        return path
    }

    // MARK: Boolean shapes

    /// A boolean shape's children merged by its operation into one outline,
    /// as path data in the shape's own space. Nil when a child has none.
    private mutating func mergedOutline(_ node: FigmaPayload.Node, absolute: Affine) -> String? {
        var outlines: [CGPath] = []
        for child in node.children ?? [] where child.visible != false {
            guard let layer = self.layer(child, parent: absolute), let outline = Self.outline(of: layer) else { return nil }
            outlines.append(outline)
        }
        guard var result = outlines.first else { return nil }
        for next in outlines.dropFirst() {
            switch node.op {
            case "SUBTRACT": result = result.subtracting(next)
            case "INTERSECT": result = result.intersection(next)
            case "XOR", "EXCLUDE": result = result.symmetricDifference(next)
            default: result = result.union(next)
            }
        }
        let d = Self.pathData(result)
        return d.isEmpty ? nil : d
    }

    /// What a layer covers, in its parent's space: a shape's outline, or a
    /// group's children's together. Nil for anything else.
    private static func outline(of layer: Layer) -> CGPath? {
        let place = Affine.layer(layer.transform)
        var matrix = CGAffineTransform(a: place.a, b: place.b, c: place.c, d: place.d, tx: place.tx, ty: place.ty)
        switch layer.content {
        case .shape(let shape):
            let path: BezierPath
            if case .path(let p) = shape.geometry { path = p.roundingCorners() } else { path = shape.geometry.bezierPath(size: layer.size) }
            let whole = cgPath(path)
            // One winding for every part, so the operations agree.
            let even = shape.fillRule == .evenOdd
            return whole.normalized(using: even ? .evenOdd : .winding).copy(using: &matrix)
        case .group(let group):
            var all: CGPath?
            for child in group.children {
                guard let part = outline(of: child) else { return nil }
                all = all.map { $0.union(part) } ?? part
            }
            return all?.copy(using: &matrix)
        default:
            return nil
        }
    }

    private static func cgPath(_ path: BezierPath) -> CGPath {
        let out = CGMutablePath()
        func segment(_ a: PathPoint, _ b: PathPoint) {
            if a.outHandle == .zero && b.inHandle == .zero {
                out.addLine(to: CGPoint(x: b.position.x, y: b.position.y))
            } else {
                out.addCurve(to: CGPoint(x: b.position.x, y: b.position.y),
                             control1: CGPoint(x: a.position.x + a.outHandle.x, y: a.position.y + a.outHandle.y),
                             control2: CGPoint(x: b.position.x + b.inHandle.x, y: b.position.y + b.inHandle.y))
            }
        }
        for subpath in path.subpaths {
            guard let first = subpath.points.first else { continue }
            out.move(to: CGPoint(x: first.position.x, y: first.position.y))
            var previous = first
            for point in subpath.points.dropFirst() {
                segment(previous, point)
                previous = point
            }
            // An open part is closed, as a fill closes it.
            segment(previous, first)
            out.closeSubpath()
        }
        return out
    }

    private static func pathData(_ path: CGPath) -> String {
        var d = ""
        func n(_ v: CGFloat) -> String { String(format: "%.4f", Double(v)) }
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: d += "M\(n(p[0].x)) \(n(p[0].y))"
            case .addLineToPoint: d += "L\(n(p[0].x)) \(n(p[0].y))"
            case .addQuadCurveToPoint: d += "Q\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y))"
            case .addCurveToPoint: d += "C\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y)) \(n(p[2].x)) \(n(p[2].y))"
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        return d
    }

    private func radii(_ node: FigmaPayload.Node) -> CornerRadii {
        let smoothing = min(max(node.smoothing ?? 0, 0), 1)
        guard let r = node.radii, r.count == 4 else {
            var all = CornerRadii(all: node.radii?.first ?? 0)
            all.smoothing = smoothing
            return all
        }
        return CornerRadii(topLeft: r[0], topRight: r[1], bottomRight: r[2], bottomLeft: r[3], smoothing: smoothing)
    }

    // MARK: Paints

    /// A layer's fills, bottom first, every picture among them: one under
    /// another shows through where the upper one is see-through, faded or
    /// blended (until 9 December 2026 only the topmost came in).
    private mutating func fills(_ node: FigmaPayload.Node) -> [Fill] {
        let paints = node.fills ?? []
        return paints.compactMap { paint in
            return self.paint(paint, size: Size2(node.width, node.height)).map {
                Fill(isEnabled: paint.visible ?? true, paint: $0, blendMode: Self.blend(paint.blend))
            }
        }
    }

    /// A frame's picture background as a layer of its own, at the bottom of
    /// the frame, the frame's size and corners, so it shows in the layers
    /// panel and can be picked, replaced and animated. Fills Figma drew over
    /// the picture (a tint) go with it; those under it stay the frame's.
    /// Nil, and the fills unchanged, when the frame has no picture.
    private func background(of fills: inout [Fill], size: Size2, radii: CornerRadii) -> Layer? {
        guard let i = fills.firstIndex(where: { $0.paint.isImage }) else { return nil }
        let lifted = Array(fills[i...])
        fills.removeSubrange(i...)
        var layer = Layer(name: "Background", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: radii), fills: lifted)),
                          size: size, position: Vec2(size.width / 2, size.height / 2))
        layer.transform.anchor = Vec2(size.width / 2, size.height / 2)
        return layer
    }

    private mutating func strokes(_ node: FigmaPayload.Node, closed: Bool) -> [Stroke] {
        let weight = max(node.strokeWeight ?? 0, node.strokeSides?.max() ?? 0)
        guard weight > 0 else { return [] }
        return (node.strokes ?? []).compactMap { paint in
            guard let p = self.paint(paint, size: Size2(node.width, node.height)), !p.isImage else { return nil }
            var stroke = Stroke(isEnabled: paint.visible ?? true, paint: p, width: weight)
            if closed { stroke.alignment = node.strokeAlign == "INSIDE" ? .inside : node.strokeAlign == "OUTSIDE" ? .outside : .center }
            stroke.cap = node.cap == "ROUND" ? .round : node.cap == "SQUARE" ? .square : .butt
            stroke.join = node.join == "ROUND" ? .round : node.join == "BEVEL" ? .bevel : .miter
            if let dash = node.dash, dash.contains(where: { $0 > 0 }) { stroke.dashPattern = dash.count % 2 == 1 ? dash + dash : dash }
            if !closed {
                stroke.startHead = FigmaImport.head(node.startCap)
                stroke.endHead = FigmaImport.head(node.endCap)
            }
            if let s = node.strokeSides, s.count == 4, Set(s).count > 1, node.kind == "rectangle" || node.kind == "frame" {
                stroke.sides = StrokeSides(top: max(s[0], 0), right: max(s[1], 0), bottom: max(s[2], 0), left: max(s[3], 0))
                stroke.width = stroke.sides?.widest ?? weight
                stroke.dashPattern = []
            }
            return stroke
        }
    }

    private static func rgba(_ c: FigmaPayload.Color?, opacity: Double = 1) -> RGBA {
        guard let c else { return .black }
        return RGBA(c.r, c.g, c.b, (c.a ?? 1) * opacity)
    }

    /// A Figma paint on a layer of `size`, which an oval's reach across is
    /// measured in.
    private mutating func paint(_ paint: FigmaPayload.Paint, size: Size2) -> Paint? {
        let opacity = paint.opacity ?? 1
        switch paint.type {
        case "SOLID":
            return .solid(Self.rgba(paint.color, opacity: opacity))
        case "GRADIENT_LINEAR", "GRADIENT_RADIAL", "GRADIENT_ANGULAR", "GRADIENT_DIAMOND":
            let stops = (paint.stops ?? []).map { GradientStop(position: $0.position, color: Self.rgba($0.color, opacity: opacity)) }
            guard !stops.isEmpty else { return nil }
            // Figma's transform takes the box into the gradient's space; its
            // ends are fixed there, so they come back through the inverse.
            let t = Self.affine(paint.transform ?? [1, 0, 0, 1, 0, 0]).inverted ?? .identity
            if paint.type == "GRADIENT_LINEAR" {
                return .linearGradient(Gradient(stops: stops, start: t.apply(Vec2(0, 0.5)), end: t.apply(Vec2(1, 0.5))))
            }
            let center = t.apply(Vec2(0.5, 0.5)), edge = t.apply(Vec2(1, 0.5))
            if paint.type == "GRADIENT_ANGULAR" {
                // Clockwise from the edge point, as Twine's are, unless the
                // transform mirrors it: then it goes the other way round,
                // which is the stops turned end for end. An uneven stretch
                // (Figma's oval) is kept only as the angle of its start.
                let mirrored = t.a * t.d - t.b * t.c < 0
                let turned = mirrored ? stops.map { GradientStop(position: 1 - $0.position, color: $0.color) } : stops
                return .angularGradient(Gradient(stops: turned, start: center, end: edge))
            }
            if paint.type == "GRADIENT_DIAMOND" {
                return .diamondGradient(Gradient.radial(stops: stops, center: center, edge: edge,
                                                        edgeAcross: t.apply(Vec2(0.5, 1)), in: size))
            }
            // Figma's circle reaches to both (1, 0.5) and (0.5, 1): an oval
            // once its transform stretches one more than the other.
            return .radialGradient(Gradient.radial(stops: stops, center: center, edge: edge,
                                                   edgeAcross: t.apply(Vec2(0.5, 1)), in: size))
        case "IMAGE":
            guard let hash = paint.image, let id = image(hash) else { return nil }
            var p = ImagePaint(mediaID: id, opacity: opacity)
            switch paint.scaleMode {
            case "FIT": p.mode = .fit
            case "TILE":
                p.mode = .tile
                p.tileScale = paint.scalingFactor ?? 1
            case "CROP":
                p.mode = .crop
                // Figma's transform takes the box into the picture; the
                // picture's corners come back through the inverse.
                if let inverse = Self.affine(paint.imageTransform ?? [1, 0, 0, 1, 0, 0]).inverted {
                    let o = inverse.apply(.zero), x = inverse.apply(Vec2(1, 0)), y = inverse.apply(Vec2(0, 1))
                    // In pixels, where an angle is an angle: the picture's
                    // top edge gives its turn, its sides its size, and the
                    // crop box is the picture level about the same middle.
                    // A slant in the crop is not kept.
                    let w = max(size.width, 1e-9), h = max(size.height, 1e-9)
                    let across = Vec2((x.x - o.x) * w, (x.y - o.y) * h), down = Vec2((y.x - o.x) * w, (y.y - o.y) * h)
                    let angle = atan2(across.y, across.x) * 180 / .pi
                    if abs(angle) < 0.01 {
                        p.crop = ImageCrop(x: o.x, y: o.y, width: x.x - o.x, height: y.y - o.y)
                    } else {
                        let wide = hypot(across.x, across.y), tall = hypot(down.x, down.y)
                        let middle = Vec2(o.x * w + (across.x + down.x) / 2, o.y * h + (across.y + down.y) / 2)
                        p.crop = ImageCrop(x: (middle.x - wide / 2) / w, y: (middle.y - tall / 2) / h, width: wide / w, height: tall / h)
                        p.angle = angle
                    }
                }
            default: p.mode = .fill
            }
            // Only the turn within a full circle counts, so a huge angle
            // cannot overflow a whole number.
            let quarters = ((paint.rotation ?? 0) / 90).rounded().truncatingRemainder(dividingBy: 4)
            if p.mode != .crop, quarters.isFinite { p.quarterTurns = Int(quarters) }
            if let filters = paint.filters {
                var adjust = ImageAdjust()
                for s in ImageAdjust.settings { adjust[keyPath: s.key] = filters[s.name.lowercased()] ?? 0 }
                p.adjust = adjust.held.isNone ? nil : adjust.held
            }
            return .image(p)
        default:
            return nil
        }
    }

    /// A picture fill's bytes as an asset of the project, once each.
    private mutating func image(_ hash: String) -> UUID? {
        if let known = added[hash] { return known }
        guard let data = pictures[hash] ?? images[hash].flatMap({ Data(base64Encoded: $0) }),
              let asset = add(data, name: "Picture") else { return nil }
        added[hash] = asset.id
        return asset.id
    }

    private mutating func add(_ data: Data, name: String) -> MediaAsset? {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let known = media.first(where: { $0.asset.contentHash == hash }) { return known.asset }
        guard let size = SVGPictures.pixelSize(of: data), FileSafety.pictureFits(width: size.width, height: size.height) else { return nil }
        let ext = data.starts(with: [0xFF, 0xD8]) ? "jpg" : data.starts(with: [0x47, 0x49, 0x46]) ? "gif" : "png"
        let id = UUID()
        let asset = MediaAsset(id: id, kind: .image, fileName: "\(id.uuidString).\(ext)", originalName: "\(name).\(ext)",
                               contentHash: hash, pixelWidth: Int(size.width), pixelHeight: Int(size.height))
        media.append(SVGImport.EmbeddedMedia(asset: asset, data: data))
        return asset
    }

    // MARK: Effects and blending

    private static func effect(_ e: FigmaPayload.Effect) -> Effect? {
        let color = rgba(e.color)
        let shadow = DropShadow(color: RGBA(color.r, color.g, color.b), offset: Vec2(e.offset?.x ?? 0, e.offset?.y ?? 0),
                                blur: e.radius ?? 0, opacity: color.a, spread: e.spread ?? 0)
        let kind: EffectKind
        switch e.type {
        case "DROP_SHADOW": kind = .dropShadow(shadow)
        case "INNER_SHADOW": kind = .innerShadow(shadow)
        case "LAYER_BLUR": kind = .layerBlur(LayerBlur(radius: e.radius ?? 0, ramp: ramp(e)))
        case "BACKGROUND_BLUR": kind = .backgroundBlur(BackgroundBlur(radius: e.radius ?? 0, ramp: ramp(e)))
        case "GLASS":
            // Figma's numbers are its panel's (its dial's angle included),
            // fractions where the panel shows a percentage.
            let standard = Glass()
            kind = .glass(Glass(lightAngle: e.lightAngle ?? standard.lightAngle, lightIntensity: e.lightIntensity ?? standard.lightIntensity,
                                refraction: e.refraction ?? standard.refraction, depth: e.depth ?? standard.depth,
                                dispersion: e.dispersion ?? standard.dispersion, frost: e.radius ?? standard.frost,
                                splay: e.splay ?? standard.splay).held)
        case "NOISE":
            var noise = NoiseEffect(size: e.noiseSize ?? 1, density: e.density ?? 0.5)
            switch e.noiseType {
            case "DUOTONE":
                noise.tone = .duo
                noise.color = rgba(e.color)
                noise.second = rgba(e.secondaryColor)
            case "MULTITONE":
                noise.tone = .multi
                noise.color = RGBA(0, 0, 0, e.opacity ?? 1)
            default:
                noise.color = rgba(e.color)
            }
            kind = .noise(noise.held)
        case "TEXTURE":
            kind = .texture(TextureEffect(size: e.noiseSize ?? 4, radius: e.radius ?? 4, clips: e.clipToShape ?? true).held)
        default: return nil
        }
        return Effect(isEnabled: e.visible ?? true, kind: kind)
    }

    private static func ramp(_ e: FigmaPayload.Effect) -> BlurRamp? {
        guard let a = e.rampStart, let b = e.rampEnd, a.count == 2, b.count == 2 else { return nil }
        return BlurRamp(startRadius: max(e.startRadius ?? 0, 0), start: Vec2(a[0], a[1]), end: Vec2(b[0], b[1]))
    }

    private static func blend(_ name: String?) -> BlendMode {
        switch name {
        case "DARKEN": return .darken
        case "MULTIPLY": return .multiply
        case "LINEAR_BURN": return .linearBurn
        case "COLOR_BURN": return .colorBurn
        case "LIGHTEN": return .lighten
        case "SCREEN": return .screen
        case "LINEAR_DODGE": return .linearDodge
        case "COLOR_DODGE": return .colorDodge
        case "OVERLAY": return .overlay
        case "SOFT_LIGHT": return .softLight
        case "HARD_LIGHT": return .hardLight
        case "DIFFERENCE": return .difference
        case "EXCLUSION": return .exclusion
        case "HUE": return .hue
        case "SATURATION": return .saturation
        case "COLOR": return .color
        case "LUMINOSITY": return .luminosity
        default: return .normal
        }
    }

    // MARK: Text

    /// Single-style text as Twine text. A font this Mac lacks is noted and
    /// shown in a stand-in, as Twine does for any missing font.
    /// A text, and where its box starts in Figma's: lower when Figma set
    /// it from the middle or the bottom of a box taller than its words.
    private mutating func text(_ node: FigmaPayload.Node, size: Size2) -> (Layer, Vec2)? {
        guard let t = node.text else { return nil }
        if NSFontManager.shared.availableMembers(ofFontFamily: t.family) == nil { missingFonts.insert(t.family) }
        let segments = (t.segments ?? []).filter { $0.end > $0.start }
        let fill = node.fills?.first(where: { $0.visible ?? true })
        var color = RGBA.black
        if let fill, fill.type == "SOLID" {
            color = Self.rgba(fill.color, opacity: fill.opacity ?? 1)
        } else if fill == nil, let first = segments.first?.color {
            color = Self.rgba(first)
        }
        let alignment: TextAlignment = t.align == "CENTER" ? .center : t.align == "RIGHT" ? .right : t.align == "JUSTIFIED" ? .justified : .left
        let weight = Self.weight(t.style)
        var content = TextContent(text: t.characters, fontFamily: t.family, fontWeight: weight, fontSize: t.size,
                                  color: color, alignment: alignment, letterSpacing: t.letterSpacing ?? 0,
                                  lineHeight: t.lineHeight, sizing: t.autoResize == "WIDTH_AND_HEIGHT" ? .autoWidth : .fixedWidth)
        // A text's stroke is one solid colour in Twine, with no dashes.
        if var stroke = strokes(node, closed: true).first(where: { $0.isEnabled && $0.paint.gradient == nil }) {
            stroke.dashPattern = []
            content.stroke = stroke
        }
        var kept: [String: Int] = [:]
        for (tag, value) in t.features ?? [:] where TextFeatures.isTag(tag) && value != TextFeatures.standard(tag) { kept[tag] = value }

        var more = TextExtras()
        more.italic = Self.isItalic(t.style)
        more.underline = t.decoration == "UNDERLINE"
        more.strikethrough = t.decoration == "STRIKETHROUGH"
        switch t.textCase {
        case "UPPER": more.letterCase = .upper
        case "LOWER": more.letterCase = .lower
        case "TITLE": more.letterCase = .title
        // Small capitals are the font's own feature.
        case "SMALL_CAPS": kept["smcp"] = 1
        case "SMALL_CAPS_FORCED": kept["smcp"] = 1; kept["c2sc"] = 1
        default: break
        }
        content.features = kept.isEmpty ? nil : kept
        more.paragraphSpacing = max(t.paragraphSpacing ?? 0, 0)
        more.paragraphIndent = max(t.paragraphIndent ?? 0, 0)
        if let fill, fill.type != "SOLID", let paint = paint(fill, size: size), let gradient = paint.gradient, let kind = paint.gradientKind {
            more.gradient = TextGradient(kind: kind, gradient: gradient)
        }

        // Each stretch keeps what it sets differently from the text's own.
        var characters = t.characters as NSString
        for s in segments where s.end <= characters.length {
            var run = TextRun(start: s.start, length: s.end - s.start)
            if let family = s.family, family != t.family {
                run.fontFamily = family
                if NSFontManager.shared.availableMembers(ofFontFamily: family) == nil { missingFonts.insert(family) }
            }
            if let style = s.style {
                if Self.weight(style) != weight { run.fontWeight = Self.weight(style) }
                if Self.isItalic(style) != more.italic { run.italic = Self.isItalic(style) }
            }
            if let size = s.size, abs(size - t.size) > 1e-6 { run.fontSize = size }
            if let spacing = s.letterSpacing, abs(spacing - content.letterSpacing) > 1e-6 { run.letterSpacing = spacing }
            if let decoration = s.decoration {
                if (decoration == "UNDERLINE") != more.underline { run.underline = decoration == "UNDERLINE" }
                if (decoration == "STRIKETHROUGH") != more.strikethrough { run.strikethrough = decoration == "STRIKETHROUGH" }
            }
            if let own = s.color, more.gradient == nil, Self.rgba(own) != color { run.color = Self.rgba(own) }
            // A case of its own is written into the words.
            if let wanted = s.textCase, wanted != (t.textCase ?? "ORIGINAL"), more.letterCase == .asTyped {
                let letterCase: LetterCase? = wanted == "UPPER" ? .upper : wanted == "LOWER" ? .lower : wanted == "TITLE" ? .title : nil
                if let letterCase {
                    let range = NSRange(location: s.start, length: s.end - s.start)
                    let changed = TextLayout.cased(characters.substring(with: range), letterCase)
                    if (changed as NSString).length == range.length {
                        characters = characters.replacingCharacters(in: range, with: changed) as NSString
                    }
                }
            }
            if !run.isEmpty { more.runs.append(run) }
        }
        content.text = characters as String

        // Lists, a mark a paragraph.
        var marks: [ParagraphMark] = []
        func mark(_ list: String?, _ indentation: Int?) -> ParagraphMark {
            let kind: ListKind = list == "ORDERED" ? .numbers : list == "UNORDERED" ? .bullets : .none
            return ParagraphMark(kind: kind, level: kind == .none ? 0 : max((indentation ?? 1) - 1, 0))
        }
        if let lines = t.lines {
            marks = lines.map { mark($0.list, $0.indentation) }
        } else if segments.contains(where: { ($0.list ?? "NONE") != "NONE" }) {
            var start = 0
            for paragraph in content.text.components(separatedBy: "\n") {
                let length = (paragraph as NSString).length
                let within = segments.first { $0.start <= start && (start < $0.end || (length == 0 && start <= $0.end)) }
                marks.append(mark(within?.list, within?.indentation))
                start += length + 1
            }
        }
        if marks.contains(where: { $0.kind != .none }) {
            while let last = marks.last, marks.count > 1, marks[marks.count - 2] == last { marks.removeLast() }
            more.marks = marks
        }

        let fixedHeight = t.autoResize == "NONE" || t.autoResize == "TRUNCATE"
        if t.truncates == true, content.sizing == .fixedWidth {
            content.more = more
            let line = t.lineHeight ?? TextLayout.naturalLineHeight(TextStyle(content))
            more.maxLines = t.maxLines.map { max($0, 1) } ?? (fixedHeight && line > 0 ? max(Int((size.height / line).rounded(.down)), 1) : nil)
        }
        content.more = more

        // The box hugs the words here; in a taller box Figma may set them
        // from its middle or its bottom.
        var layer = Layer(name: node.name, content: .text(content), size: size, position: .zero)
        var origin = Vec2.zero
        if fixedHeight, t.alignVertical == "CENTER" || t.alignVertical == "BOTTOM" {
            let fitted = TextLayout.size(of: content.text, style: TextStyle(content), width: content.sizing == .fixedWidth ? size.width : nil)
            origin.y = (size.height - fitted.height) * (t.alignVertical == "CENTER" ? 0.5 : 1)
            layer.size = Size2(size.width, fitted.height)
        }
        return (layer, origin)
    }

    static func isItalic(_ style: String) -> Bool {
        style.range(of: "italic|oblique", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A font style's name as a CSS weight: `Semi Bold` is 600.
    static func weight(_ style: String) -> Int {
        let s = style.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        let table: [(String, Int)] = [("extralight", 200), ("ultralight", 200), ("thin", 100), ("hairline", 100),
                                      ("semibold", 600), ("demibold", 600), ("extrabold", 800), ("ultrabold", 800),
                                      ("heavy", 800), ("black", 900), ("bold", 700), ("medium", 500), ("light", 300)]
        return table.first { s.contains($0.0) }?.1 ?? 400
    }

    // MARK: What Figma flattened

    /// A layer Figma drew as a picture, at its drawn box in the page.
    private mutating func picture(_ node: FigmaPayload.Node, into intoParent: Affine) -> Layer? {
        guard let png = node.png, let data = Data(base64Encoded: png), let b = node.bounds, b.count == 4, b[2] > 0, b[3] > 0,
              let asset = add(data, name: node.name) else { return nil }
        var layer = Layer(name: node.name, content: .shape(LayerFactory.picture(asset.id).cropped), size: Size2(b[2], b[3]),
                          position: .zero)
        place(&layer, local: Affine.translation(Vec2(b[0], b[1])).then(intoParent), box: Box(origin: .zero, size: layer.size))
        layer.isVisible = node.visible ?? true
        layer.isLocked = node.locked ?? false
        return layer
    }

    /// A layer Figma wrote as SVG, read by Twine's SVG reader into a group
    /// at the SVG's box in the page.
    private mutating func svgLayer(_ node: FigmaPayload.Node, into intoParent: Affine) -> Layer? {
        guard let svg = node.svg, let b = node.bounds, b.count == 4 else { return nil }
        let read: SVGImport.Result
        do {
            read = try SVGImport.read(Data(svg.utf8), name: node.name, center: Size2(b[2], b[3]).center, budget: budget)
        } catch SVGImport.ReadError.tooComplex {
            tooComplex = true
            return nil
        } catch {
            return nil
        }
        for item in read.media where !media.contains(where: { $0.asset.contentHash == item.asset.contentHash }) { media.append(item) }
        var layer = LayerFactory.group(in: Box(origin: .zero, size: read.layer.size), children: read.layer.children, name: node.name)
        place(&layer, local: Affine.translation(Vec2(b[0], b[1])).then(intoParent), box: Box(origin: .zero, size: layer.size))
        layer.isVisible = node.visible ?? true
        layer.isLocked = node.locked ?? false
        layer.opacity = min(max(node.opacity ?? 1, 0), 1)
        layer.blendMode = Self.blend(node.blend)
        return layer
    }
}

private extension ShapeContent {
    /// A picture filling its box exactly, as a drawing of a layer does.
    var cropped: ShapeContent {
        var s = self
        if case .image(var p) = s.fills.first?.paint {
            p.mode = .crop
            s.fills[0].paint = .image(p)
        }
        return s
    }
}
