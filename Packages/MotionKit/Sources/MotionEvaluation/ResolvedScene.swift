import Foundation
import MotionModel

/// Everything a renderer needs to draw one moment of a composition, with every
/// property already worked out. Renderers read this and nothing else, which is
/// what lets a Metal renderer or a motion-blur pass (several subframe scenes
/// averaged) slot in later without touching the model.
///
/// `layers` is flat and in drawing order, back to front, with each group
/// before its children. A group is a layer too, so a renderer can give it a
/// container of its own and apply the group's opacity, transform and clipping
/// to its children as one picture.
public struct ResolvedScene: Sendable, Equatable {
    public var time: Double
    public var size: Size2
    /// Nil when the composition's background is transparent.
    public var background: RGBA?
    public let layers: [ResolvedLayer]
    /// Layers used as masks, which draw only through the layers they mask.
    /// Kept apart from `layers` so nothing draws them by accident, but found
    /// by `layer(_:)`, so a selected mask still shows its box and handles.
    public let masks: [ResolvedLayer]

    /// Where each layer is in `layers` or `masks`, so finding one by id,
    /// which hit testing, snapping and every world transform do for every
    /// layer, never searches the whole list.
    private let index: [UUID: Slot]

    private struct Slot: Sendable, Equatable {
        var isMask: Bool
        var position: Int
    }

    public init(time: Double, size: Size2, background: RGBA?, layers: [ResolvedLayer], masks: [ResolvedLayer] = []) {
        self.time = time
        self.size = size
        self.background = background
        self.layers = layers
        self.masks = masks
        var made: [UUID: Slot] = [:]
        made.reserveCapacity(layers.count + masks.count)
        for (i, layer) in masks.enumerated() { made[layer.id] = Slot(isMask: true, position: i) }
        for (i, layer) in layers.enumerated() { made[layer.id] = Slot(isMask: false, position: i) }
        index = made
    }

    public func layer(_ id: UUID) -> ResolvedLayer? {
        guard let slot = index[id] else { return nil }
        return slot.isMask ? masks[slot.position] : layers[slot.position]
    }

    public func mask(_ id: UUID) -> ResolvedLayer? {
        guard let slot = index[id], slot.isMask else { return nil }
        return masks[slot.position]
    }

    /// From a layer's own space into composition space, through every group
    /// it sits inside.
    public func worldTransform(of id: UUID) -> Affine? {
        guard var slot = index[id] else { return nil }
        // Read in place: copying each layer out to read its transform cost
        // more than the sums, for every layer a click or a drag looks at.
        var transform = slot.isMask ? masks[slot.position].transform : layers[slot.position].transform
        while let pid = parentID(at: slot), let up = index[pid] {
            slot = up
            transform = transform.then(slot.isMask ? masks[slot.position].transform : layers[slot.position].transform)
        }
        return transform
    }

    /// The group or frame a layer sits in, read without copying the layer.
    public func parentID(of id: UUID) -> UUID? {
        index[id].flatMap(parentID(at:))
    }

    private func parentID(at slot: Slot) -> UUID? {
        slot.isMask ? masks[slot.position].parentID : layers[slot.position].parentID
    }

    /// From a layer's own space into composition space as it is drawn,
    /// through every group, tilts and all. Clicks and outlines follow this;
    /// editing works in `worldTransform`, which is flat.
    public func worldProjection(of id: UUID) -> Projective? {
        guard var slot = index[id] else { return nil }
        var transform = slot.isMask ? masks[slot.position].projection : layers[slot.position].projection
        while let pid = parentID(at: slot), let up = index[pid] {
            slot = up
            transform = transform.then(slot.isMask ? masks[slot.position].projection : layers[slot.position].projection)
        }
        return transform
    }

    /// The layer's box in composition space: its four corners, in order from
    /// the top-left, after rotation, scale, skew and tilt. Nil when a corner
    /// is turned past the viewer.
    public func worldCorners(of id: UUID) -> [Vec2]? {
        guard let slot = index[id], let world = worldProjection(of: id) else { return nil }
        let size = slot.isMask ? masks[slot.position].size : layers[slot.position].size
        let corners = Box(origin: .zero, size: size).corners.compactMap(world.apply)
        return corners.count == 4 ? corners : nil
    }

    /// What the layer covers on screen, as an upright box in composition
    /// space: a turned layer's box is the one around its corners. A group's
    /// is the box around what is drawn inside it (clipped to its own box
    /// when it clips), since a group's own size is only where it was made.
    /// A frame's is its own box.
    public func bounds(of id: UUID) -> Box? {
        guard let layer = layer(id) else { return nil }
        // A frame's box is its own, as in Figma, whatever is inside it.
        guard layer.content == .group, layer.frame == nil else { return worldCorners(of: id).flatMap { Box(around: $0) } }
        // By place, so no layer is copied out to be looked at.
        let inside = layers.indices.filter { layers[$0].parentID == id }.compactMap { bounds(of: layers[$0].id) }
        guard let first = inside.first else { return nil }
        let all = inside.dropFirst().reduce(first) { $0.union($1) }
        guard layer.clipsContent, let own = worldCorners(of: id).flatMap({ Box(around: $0) }) else { return all }
        let clipped = Box(minX: max(all.minX, own.minX), minY: max(all.minY, own.minY),
                          maxX: min(all.maxX, own.maxX), maxY: min(all.maxY, own.maxY))
        return clipped.width >= 0 && clipped.height >= 0 ? clipped : nil
    }
}

public struct ResolvedLayer: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var parentID: UUID?
    public var size: Size2
    public var position: Vec2
    public var anchor: Vec2
    public var scale: Vec2
    /// Degrees, clockwise.
    public var rotation: Double
    public var opacity: Double
    public var content: ResolvedContent
    /// Drop shadows, bottom first. The first is the one the Shadow action
    /// drives.
    public var shadows: [ResolvedShadow]
    /// Shapes and frames only: shadows inside the outline, over the fills.
    public var innerShadows: [ResolvedShadow]
    public var blendMode: BlendMode
    /// Pixels, as Figma measures blur (twice the Gaussian's standard
    /// deviation); 0 is none.
    public var blur: Double
    /// The layer blur's ramp when it is progressive; `.even` otherwise.
    public var blurRamp = BlurRampState.even
    /// Shapes only: blurs what is behind the layer, inside its outline.
    public var backgroundBlur: BackgroundBlur?
    /// Groups only. A frame clips to its own outline, rounded corners and
    /// all.
    public var clipsContent: Bool
    /// A frame's own fills, strokes and outline, drawn behind its children
    /// (the fills) and in front of them (the strokes). Nil for everything
    /// else, plain groups included.
    public var frame: ResolvedShape?
    /// Another layer whose alpha shows or hides this one. Nil when the layer
    /// has no mask, or its mask is switched off or hidden, which (as in
    /// Figma) shows the layer whole.
    public var mask: ResolvedMask?
    /// Skew and tilt, boxed when there are any (see `Warp`).
    public var warp: Warp = .none
    /// A clip of the layer's own box from a Mask preset, or `.none`.
    public var reveal: Reveal = .none
    /// Shapes and frames only: the glass that bends what is behind the
    /// layer, held to its ranges, or `.none`.
    public var glass: GlassState = .none
    /// The Charcoal Hatching shader over all the layer draws, held to its
    /// ranges, or `.none`.
    public var hatching: HatchingState = .none
    /// Figma's Noise and Texture, worked into a picture of the layer.
    public var surface: SurfaceState = .plain
    /// A page curl, or `.none`; never curled right off, which `resolve`
    /// makes a fade to nothing.
    public var curl: Curl = .none
    /// Motion blur: the layer drawn several times across the shutter and
    /// averaged, or `.none`.
    public var motion: MotionSpread = .none
    /// Its place in a shared 3D space, worked out through the space's
    /// camera, or `.none` for a layer drawn flat in its parent (tilted or
    /// not), as every layer is today.
    public var placed: Placed3D = .none
    /// Where it is drawn among its siblings, from a Z-Index action: higher
    /// in front, and the same number in the list's order. Always 0 in a
    /// frame in 3D, where depth decides.
    public var zIndex: Int = 0
    /// Degrees each way (see `Transform.skew`).
    public var skew: Vec2 { warp.skew }
    /// A turn in depth (see `Tilt`), which `transform` leaves out and
    /// `projection` has.
    public var tilt: Tilt { warp.tilt }

    /// What orders it among its siblings, lowest drawn first: its depth in
    /// a frame in 3D, or its Z-Index anywhere else (each is 0 where the
    /// other counts). The renderer's `zPosition`.
    public var drawingKey: Double { placed.depth + Double(zIndex) }

    /// A shape's fills, strokes and outline, or a frame's.
    public var look: ResolvedShape? {
        if case .shape(let s) = content { return s }
        return frame
    }

    /// The first drop shadow, the one the Shadow action drives.
    public var shadow: ResolvedShadow? { shadows.first }

    /// From the layer's own space into its parent's, flat: everything but a
    /// tilt. What editing works in.
    public var transform: Affine {
        .layer(position: position, anchor: anchor, scale: scale, rotation: rotation, skew: skew)
    }

    /// From the layer's own space into its parent's as drawn, tilt and all.
    public var projection: Projective {
        if let projection = placed.projection { return projection }
        return .layer(position: position, anchor: anchor, scale: scale, rotation: rotation, skew: skew, tilt: tilt, size: size)
    }
}

public enum ResolvedContent: Sendable, Equatable {
    case shape(ResolvedShape)
    case text(ResolvedText)
    /// `sourceTime` is the moment in the clip to show.
    case video(mediaID: UUID, sourceTime: Double, fit: VideoFit)
    /// A 3D object, its turn the one at this moment. Kept out of line: few
    /// layers are one.
    indirect case model(ResolvedObject)
    case group
}

/// A 3D object as it is seen at one moment: its settings, with the turn of
/// the moment in them.
@dynamicMemberLookup
public struct ResolvedObject: Sendable, Equatable {
    public var model: ModelContent
    /// Motion blur: its turns across the shutter, in order, each drawn and
    /// all averaged into the one picture its layer shows, on the canvas and
    /// in exports alike. A turn cannot be `MotionSpread`'s copies of one flat
    /// picture, as every angle is a picture of its own. Empty when it is
    /// still, or sharp.
    public var shutter: [Turn3D] = []
    /// Seconds into the movement stored in its file, if it has any, as a
    /// video's `sourceTime`.
    public var time = 0.0
    /// How the 3D frame it stands in sees it; nil outside one.
    public var view: ObjectView?

    public init(_ model: ModelContent) { self.model = model }

    public subscript<T>(dynamicMember path: WritableKeyPath<ModelContent, T>) -> T {
        get { model[keyPath: path] }
        set { model[keyPath: path] = newValue }
    }
}

/// How a 3D frame's camera sees a 3D object standing in it. The object is
/// drawn into a flat picture facing the viewer (`SpaceContext.facing`), so
/// this is all that tells that picture from the same object outside a frame.
public struct ObjectView: Sendable, Hashable {
    /// The object's own axes in the frame's space, once turned by its own
    /// turn: the layer's scale, rotation and tilt, and the space's orbit,
    /// over the size its picture is drawn at.
    public var u, v, w: Vec3
    /// How far across and down a pixel towards the viewer shifts, seen from
    /// where the object stands: to the right of the camera its left side
    /// comes into sight.
    public var lean: Vec2
    /// How much nearer to the eye a pixel towards it is; 0 when isometric.
    public var near: Double
}

public struct ResolvedShape: Sendable, Equatable {
    /// In the layer's own pixel space.
    public var path: BezierPath
    public var isClosed: Bool
    public var fillRule: FillRule
    /// Only the fills that are switched on, bottom first.
    public var fills: [ResolvedPaint]
    /// Each fill's blend mode, in step with `fills`; empty when every one
    /// is Normal, as nearly all are.
    public var fillBlends: [BlendMode] = []
    public var strokes: [ResolvedStroke]
    /// The corner radius when the outline is the whole box with every
    /// corner rounded alike (a rectangle, or a circle filling a square),
    /// which glass draws without tracing the outline; nil otherwise.
    public var roundedBox: Double? = nil
}

public enum ResolvedPaint: Sendable, Equatable {
    case solid(RGBA)
    /// `start` and `end` in the layer's pixel space.
    case linear(stops: [GradientStop], start: Vec2, end: Vec2)
    /// `center` and `edge` in pixels: the last stop lies on an oval round
    /// the centre through the edge point, reaching `aspect` times as far
    /// across the line from the centre to the edge as along it (1 is a circle).
    case radial(stops: [GradientStop], center: Vec2, edge: Vec2, aspect: Double)
    /// `center` and the point `toward` which the first stop lies, in
    /// pixels; the stops go a whole turn clockwise from there.
    case angular(stops: [GradientStop], center: Vec2, toward: Vec2)
    /// As `radial`, but the last stop lies on a diamond: its points at
    /// the edge point and opposite it, and `aspect` times as far across.
    case diamond(stops: [GradientStop], center: Vec2, edge: Vec2, aspect: Double)
    /// Held by reference, so the other paints stay small to copy.
    indirect case image(ResolvedImage)
}

/// A picture fill, placed. Drawn inside the shape's outline only.
public struct ResolvedImage: Sendable, Equatable {
    public var mediaID: UUID
    /// The whole picture's box in the layer's pixels, after its turns. For
    /// a tiled picture, the first tile, repeated right and down from it
    /// until the layer is covered.
    public var frame: Box
    /// Quarter turns clockwise, 0 to 3.
    public var turns: Int
    public var tiles: Bool
    public var opacity: Double
    /// Colour adjustments, nil for none.
    public var adjust: ImageAdjust? = nil
    /// Degrees clockwise on top of the quarter turns, about the frame's middle.
    public var angle = 0.0
}

public struct ResolvedStroke: Sendable, Equatable {
    public var paint: ResolvedPaint
    public var width: Double
    /// `.center` on open paths regardless of the model, since only a closed
    /// path has an inside and an outside.
    public var alignment: StrokeAlignment
    public var cap: LineCap
    public var join: LineJoin
    /// Dash and gap lengths; a dot is a dash of no length.
    public var dashPattern: [Double]
    public var dashOffset: Double
    /// The stretches of the path its trim shows (`PathTrim`), or nil for the
    /// whole path as it is, and where along the dash pattern each of its
    /// subpaths starts, which `dashOffset` is added to.
    public var trimmed: BezierPath?
    public var dashStarts: [Double] = []
    /// A border of uneven sides, already an area: an outer and an inner
    /// outline, filled between (even-odd) in place of stroking the path.
    /// `alignment` is then `.center`, the area being where it belongs.
    public var band: BezierPath? = nil
    /// The heads on an open line's ends: the first stroked at the stroke's
    /// width, the second filled.
    public var headLines: BezierPath? = nil
    public var headFills: BezierPath? = nil
}

public struct ResolvedText: Sendable, Equatable {
    public var text: String
    /// Part way through a Counter or a Change Text: the words going out.
    public var swap: TextSwap?
    public var fontFamily: String
    public var fontWeight: Int
    public var fontSize: Double
    public var color: RGBA
    public var alignment: TextAlignment
    public var letterSpacing: Double
    public var lineHeight: Double?
    public var sizing: TextSizing
    public var tabularDigits: Bool
    /// OpenType features set by hand.
    public var features: [String: Int] = [:]
    /// Italics, decorations, paragraphs, runs and the rest (`TextExtras`).
    public var more: TextMore = .plain
    /// Whether the letters are filled with `color`; false leaves only the
    /// stroke.
    public var showsFill: Bool = true
    public var stroke: ResolvedTextStroke?
    /// While a text preset moves its letters, words or lines one by one,
    /// each of them, drawn in place of the whole text; empty otherwise.
    public var units: [ResolvedTextUnit] = []

    public var style: TextStyle {
        TextStyle(fontFamily: fontFamily, fontWeight: fontWeight, fontSize: fontSize, alignment: alignment,
                  letterSpacing: letterSpacing, lineHeight: lineHeight, tabularDigits: tabularDigits,
                  features: features, more: more)
    }
}

/// An outline round a text's letters.
public struct ResolvedTextStroke: Sendable, Hashable {
    public var color: RGBA
    public var width: Double
    public var alignment: StrokeAlignment
    public var join: LineJoin

    public init(color: RGBA, width: Double, alignment: StrokeAlignment, join: LineJoin) {
        self.color = color
        self.width = width
        self.alignment = alignment
        self.join = join
    }
}

/// One letter, word or line of a text, moved on its own by a text preset.
/// How motion blur draws a layer: `count` copies averaged together, the
/// first placed by `start` (from the layer's own space into its parent's, in
/// place of its `projection`) and each next by `step` more, taken in the
/// layer's own space first. Across a shutter, a fraction of a frame, motion
/// is steady enough that one step repeated follows it. Boxed, as `Warp` is,
/// so a layer without it costs nothing to copy.
///
/// An export works each moment out exactly instead (`exact`), and draws the
/// scene once for each (`ResolvedScene.shutterScenes`, with the layer `at`
/// each), averaging them in full precision.
public enum MotionSpread: Sendable, Equatable {
    case none
    indirect case spread(start: Projective, step: Projective, count: Int)
    /// Where the layer is at each moment across the shutter, in order.
    indirect case exact([Projective])
    /// One of those moments: drawn once, here.
    indirect case at(Projective)

    /// Where to draw the layer in place of its own `projection`, if not there.
    public var placed: Projective? {
        switch self {
        case .none: nil
        case .spread(let start, _, _): start
        case .exact(let samples): samples.first
        case .at(let p): p
        }
    }

    /// The least a layer's farthest corner must travel across the shutter,
    /// in pixels of the space it moves in, for it to be drawn blurred
    /// (11 December 2026). Under half a pixel the smear cannot be seen, and
    /// it costs as much as any other: the layer drawn into a picture and
    /// laid down eight times on the canvas, the whole scene drawn sixteen
    /// times in an export. A slow push in on a whole sequence with blur on
    /// (a seventh of a pixel a frame in ADAP v3) did that on every frame of
    /// its length, with every blurring layer inside it blurred twice over.
    public static let leastTravel = 0.5

    /// From the first copy's place, the next one's and the last one's, for
    /// something `size` big: `.none` when they are all within `leastTravel`
    /// of one place, when the first cannot be undone, or when repeating the
    /// first step does not land the last copy where it belongs. Motion that
    /// is not steady across the shutter (a jump, a turn from edge-on) would
    /// otherwise throw copies far from the layer; it is drawn sharp instead.
    public init(first: Projective, next: Projective, last: Projective, count: Int, size: Size2) {
        guard count > 1, let back = first.inverted else {
            self = .none
            return
        }
        let step = next.then(back)
        var reached = first
        for _ in 1..<count { reached = step.then(reached) }
        let box = Box(origin: .zero, size: Size2(max(size.width, 1), max(size.height, 1)))
        var travel = 0.0, miss = 0.0
        for corner in box.corners {
            guard let from = first.apply(corner), let to = last.apply(corner), let got = reached.apply(corner) else {
                self = .none
                return
            }
            travel = max(travel, hypot(to.x - from.x, to.y - from.y))
            miss = max(miss, hypot(got.x - to.x, got.y - to.y))
        }
        // Still as far as the eye can tell, or off by more than a pixel and
        // a fifth of the way.
        guard travel >= Self.leastTravel, miss <= max(1, travel * 0.2) else {
            self = .none
            return
        }
        self = .spread(start: first, step: step, count: count)
    }

    /// Copies a steady step apart from `first` to exactly `last`, however
    /// the layer moved between: for a posterised layer, whose shutter spans
    /// a whole step of an eased move, too uneven for `init`'s steady check.
    /// The step is the even root of the way from one to the other, found
    /// when that way is a move, a turn and a uniform scale (as the layer's
    /// own space sees it); otherwise `.none`.
    public static func even(from first: Projective, to last: Projective, count: Int, size: Size2) -> MotionSpread {
        guard count > 1, first.isAffine, last.isAffine, let back = first.affine.inverted else { return .none }
        // From the layer's own space at the first copy to its own space at
        // the last: what `step` repeated must come to.
        let way = last.affine.then(back)
        let m = Double(count - 1)
        let scale = hypot(way.a, way.b)
        let tolerance = 1e-6 * max(scale, 1)
        guard scale > 1e-9, abs(way.a - way.d) <= tolerance, abs(way.b + way.c) <= tolerance else { return .none }
        let turn = atan2(way.b, way.a) / m
        let size1 = pow(scale, 1 / m)
        let a = size1 * cos(turn), b = size1 * sin(turn)
        // The move a step makes: summed over the steps, with each turned and
        // scaled by those before, it is the whole way's move.
        var sa = 0.0, sb = 0.0, pa = 1.0, pb = 0.0
        for _ in 0..<(count - 1) {
            sa += pa; sb += pb
            (pa, pb) = (pa * a - pb * b, pa * b + pb * a)
        }
        let det = sa * sa + sb * sb
        guard det > 1e-12 else { return .none }
        // The sum is a turn and scale too, (sa, sb); undo it on the move.
        let tx = (sa * way.tx + sb * way.ty) / det
        let ty = (sa * way.ty - sb * way.tx) / det
        let step = Projective(Affine(a: a, b: b, c: -b, d: a, tx: tx, ty: ty))
        let box = Box(origin: .zero, size: Size2(max(size.width, 1), max(size.height, 1)))
        let travel = box.corners.map { corner -> Double in
            guard let from = first.apply(corner), let to = last.apply(corner) else { return 0 }
            return hypot(to.x - from.x, to.y - from.y)
        }.max() ?? 0
        return travel >= leastTravel ? .spread(start: first, step: step, count: count) : .none
    }
}

/// How motion blur is worked out: quickly for the canvas, as eight copies a
/// steady step apart, or exactly for exports, as sixteen moments each drawn
/// whole and averaged. `off` draws every layer once, sharp: the canvas's,
/// when Settings has its motion blur switched off (11 December 2026).
public enum MotionBlurQuality: Sendable {
    case off, preview, export

    public var samples: Int {
        switch self {
        case .off: 1
        case .preview: 8
        case .export: 16
        }
    }
}

extension ResolvedScene {
    /// The scene at each moment across the shutter, for an export to draw
    /// and average, every layer and letter that blurs placed where it is
    /// then: nil when nothing does (see `MotionSpread.exact`).
    public var shutterScenes: [ResolvedScene]? {
        func count(_ m: MotionSpread) -> Int {
            if case .exact(let s) = m { return s.count }
            return 0
        }
        var samples = 0
        for layer in layers {
            samples = max(samples, count(layer.motion))
            if case .text(let t) = layer.content { for unit in t.units { samples = max(samples, count(unit.motion)) } }
        }
        guard samples > 1 else { return nil }
        func moment(_ m: MotionSpread, _ k: Int) -> MotionSpread {
            if case .exact(let s) = m { return .at(s[min(k, s.count - 1)]) }
            return m
        }
        return (0..<samples).map { k in
            let placed = layers.map { layer -> ResolvedLayer in
                var l = layer
                l.motion = moment(layer.motion, k)
                if case .text(var t) = layer.content, !t.units.isEmpty {
                    for i in t.units.indices { t.units[i].motion = moment(t.units[i].motion, k) }
                    l.content = .text(t)
                }
                return l
            }
            return ResolvedScene(time: time, size: size, background: background, layers: placed, masks: masks)
        }
    }
}

public struct ResolvedTextUnit: Sendable, Equatable {
    /// Its characters, in UTF-16 units of the text.
    public var range: NSRange
    /// Its box in the text's own space, where it sits at rest.
    public var box: Box
    /// From its own box (origin at its top-left) into the text's space, as
    /// it is drawn now: moved, scaled, turned and tilted about its centre.
    public var transform: Projective
    public var opacity: Double
    /// In Figma's units, as `ResolvedLayer.blur`.
    public var blur: Double
    /// A clip of its own box, or `.none`.
    public var reveal: Reveal
    /// A colour laid over its glyphs, its strength in its alpha, as a
    /// Colour Roll has it; nil for none.
    public var tint: RGBA?
    /// Motion blur, as a layer's (`ResolvedLayer.motion`).
    public var motion: MotionSpread = .none

    public init(range: NSRange, box: Box, transform: Projective, opacity: Double, blur: Double, reveal: Reveal) {
        self.range = range
        self.box = box
        self.transform = transform
        self.opacity = opacity
        self.blur = blur
        self.reveal = reveal
    }
}

public struct ResolvedShadow: Sendable, Equatable {
    public var color: RGBA
    public var offset: Vec2
    /// As Figma measures it: twice the Gaussian's standard deviation.
    public var blur: Double
    public var opacity: Double
    /// Pixels the shadow's shape grows by before blurring; shapes only.
    public var spread: Double
}

public struct ResolvedMask: Sendable, Equatable {
    /// The mask, in `ResolvedScene.masks`.
    public var layerID: UUID
    /// From the mask's own space into the masked layer's, through whatever
    /// groups either sits in, tilts and all.
    public var transform: Projective
    /// The mask shows by its brightness too, not only by what it covers.
    public var luminance = false
    /// The one surface of the 3D object masking it that the layer shows on,
    /// by name; nil for all of it.
    public var surface: String?
    /// The other surfaces that layers in front of this one show on, so the
    /// two meet with no gap between them (`ObjectPass.Part`).
    public var surfacesInFront: [String] = []

    public init(layerID: UUID, transform: Projective) {
        self.layerID = layerID
        self.transform = transform
    }
}

extension ResolvedScene {
    /// Every layer's place in `layers`, back to front as drawn: the list's
    /// own order, except that layers placed in a 3D space are drawn far to
    /// near among their siblings, and layers with a Z-Index low to high,
    /// each with everything inside it, as the renderer orders them (by
    /// `drawingKey`). Layers at the same depth and number keep their order.
    /// For finding what a click lands on and what a glass sees behind it;
    /// nothing per frame asks it.
    public func drawingOrder() -> [Int] {
        guard layers.contains(where: { $0.placed != .none || $0.zIndex != 0 }) else { return Array(layers.indices) }
        var children: [UUID?: [Int]] = [:]
        let ids = Set(layers.map(\.id))
        for i in layers.indices {
            // A layer whose parent is not drawn is listed at the top, as
            // the list itself would have it.
            let parent = layers[i].parentID.flatMap { ids.contains($0) ? $0 : nil }
            children[parent, default: []].append(i)
        }
        var out: [Int] = []
        out.reserveCapacity(layers.count)
        func add(_ parent: UUID?) {
            guard var list = children[parent] else { return }
            if list.contains(where: { layers[$0].placed != .none || layers[$0].zIndex != 0 }) {
                list = list.enumerated().sorted { a, b in
                    let da = layers[a.element].drawingKey, db = layers[b.element].drawingKey
                    return da != db ? da < db : a.offset < b.offset
                }.map(\.element)
            }
            for i in list {
                out.append(i)
                add(layers[i].id)
            }
        }
        add(nil)
        return out
    }
}

/// A progressive layer blur's ramp, kept out of line as `HatchingState`
/// is: nearly no layer has one.
public enum BlurRampState: Sendable, Equatable {
    case even
    indirect case ramp(BlurRamp)

    public var ramp: BlurRamp? {
        if case .ramp(let r) = self { return r }
        return nil
    }
}

/// A layer's first Noise and first Texture, kept out of line as
/// `HatchingState` is.
public enum SurfaceState: Sendable, Equatable {
    case plain
    indirect case worked(noise: NoiseEffect?, texture: TextureEffect?)

    public var noise: NoiseEffect? {
        if case .worked(let n, _) = self { return n }
        return nil
    }

    public var texture: TextureEffect? {
        if case .worked(_, let t) = self { return t }
        return nil
    }
}

/// A layer's first Charcoal Hatching, kept out of line as `GlassState` is:
/// most layers have none, and every layer is copied many times a frame.
public enum HatchingState: Sendable, Equatable {
    case none
    indirect case hatching(Hatching)

    public var hatching: Hatching? {
        if case .hatching(let h) = self { return h }
        return nil
    }
}
