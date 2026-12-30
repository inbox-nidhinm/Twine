import Foundation
import QuartzCore
import CoreImage
import IOSurface
import MotionModel
import MotionEvaluation

/// Draws scenes as a Core Animation layer tree, composited on the GPU.
///
/// Core Animation's own animation is switched off: every property is set
/// directly from the scene inside a transaction with actions disabled, so a
/// scrub lands exactly on the frame asked for and nothing eases in between.
///
/// Layers are kept between frames and matched to the scene by layer id, so a
/// frame only changes what moved. Every layer gets a container `CALayer`
/// carrying its transform, opacity, shadow, blur and mask; a group's
/// children sit in a holder inside that container, which clips them and is
/// what makes group opacity and group transforms apply to the children as
/// one picture. A frame's fills go under the holder and its strokes over it.
public final class CoreAnimationRenderer: SceneRenderer {
    /// The composition, `size` points across with its origin at the top-left.
    /// Put it in a layer whose coordinates run downward (a flipped view, or a
    /// layer with `isGeometryFlipped`) and scale it with a transform to zoom.
    public let rootLayer = CALayer()
    /// The layers, over the composition's background as its own colour. The
    /// background is drawn by this layer rather than by one beside it, so a
    /// layer's blend mode has it to blend with: a blend only sees what is
    /// drawn in its own superlayer.
    private let contentLayer = CALayer()
    private var nodes: [UUID: Node] = [:]
    /// A layer's drawing, for the tests to look at.
    func node(for id: UUID) -> Node? { nodes[id] }
    /// Whether the drawing of a layer that leaves the scene is kept aside
    /// (`aside`) for when it comes back. The canvas asks for it: a layer
    /// hidden by a Hide action leaves the scene with everything inside it,
    /// and at its Show all of it was made again in one frame, every text
    /// drawn afresh and sent to the screen (42 to 52 ms at each Show of an
    /// app screen in the user's Revamp 08, 11 December 2026). Whoever turns
    /// it on says which layers are gone for good (`forgetLayers`). Off for
    /// an export, which seldom sees a layer twice and would only hold on to
    /// every layer it had drawn.
    public var keepsHiddenLayers = false {
        didSet { if !keepsHiddenLayers { aside = [:] } }
    }
    /// The nodes of layers that have left the scene, off the tree, as they
    /// were when they left.
    private var aside: [UUID: Node] = [:]
    /// How many layers' drawing is kept aside.
    public var layersKeptAside: Int { aside.count }
    /// Lets go of the drawing kept aside for layers `stillThere` says no
    /// to: those deleted from the project.
    public func forgetLayers(_ stillThere: (UUID) -> Bool) {
        for id in aside.keys where !stillThere(id) { aside[id] = nil }
    }
    /// Each masked layer's mask, by the masked layer's id. Kept per masked
    /// layer rather than per mask, since a Core Animation layer can be the
    /// mask of only one other.
    private var masks: [UUID: MaskNode] = [:]

    /// Whether pictures (text now; images and video later) are drawn upside
    /// down and must be turned over. Off screen the layer tree runs y up and
    /// the texture's rows turn it the right way, which shapes never notice
    /// but a picture does. The offscreen renderer turns this on.
    public var flipsContents = false {
        didSet {
            for node in nodes.values { node.flipsContents = flipsContents }
            for node in aside.values { node.flipsContents = flipsContents }
            for mask in masks.values { mask.node.flipsContents = flipsContents }
        }
    }

    /// On screen, the part of the composition the canvas shows, in its
    /// points: glass pictures cover no more of it than that and the reach
    /// of their bend, so glass zoomed far in costs no more than the screen.
    /// Nil off screen, where the whole composition is drawn.
    public var visibleArea: CGRect? {
        didSet {
            guard visibleArea != oldValue, drawsGlassBehind, let glassScene else { return }
            drawGlassBehind(glassScene)
        }
    }
    /// The scene glass was last drawn in.
    private var glassScene: ResolvedScene?
    /// Where each glass layer is in the scene's `layers`, in the same order.
    private var glassIndices: [Int] = []

    /// Whether glass draws what is behind it itself (`GlassBehind`) rather
    /// than through backdrops. On screen it must: a backdrop there shows
    /// whatever the window server has where it lies, other windows and the
    /// Dock included, and under the title bar what is behind the window.
    /// With it on, `render` draws the pictures after its own transaction, so
    /// it must not be called inside an explicit `CATransaction`, which would
    /// hold back what the pictures' renderers need flushed.
    public var drawsGlassBehind = false {
        didSet {
            guard drawsGlassBehind != oldValue else { return }
            for node in nodes.values { node.drawsGlassBehind = drawsGlassBehind }
            for node in aside.values { node.drawsGlassBehind = drawsGlassBehind }
            if !drawsGlassBehind { behinds = [:] }
        }
    }
    /// Whether a text's picture is made as a surface, which the screen
    /// shows as it is, where an image is copied on its way there (see
    /// `TextImage.contents`). The canvas turns it on; an export draws
    /// images, as it always has.
    public var showsTextAsSurfaces = false {
        didSet {
            for node in nodes.values { node.textAsSurfaces = showsTextAsSurfaces }
            for node in aside.values { node.textAsSurfaces = showsTextAsSurfaces }
            for mask in masks.values { mask.node.textAsSurfaces = showsTextAsSurfaces }
        }
    }
    /// Whether a Page Curl that has only moved on is sent as how far it has
    /// gone, not as its whole filter again (see `Node.curlsByProgress`).
    /// The canvas turns it on, as it is the screen that the filter is
    /// packed up for; an export sets the filter each frame, as it always
    /// has.
    public var sendsCurlProgressAlone = false {
        didSet {
            for node in nodes.values { node.curlsByProgress = sendsCurlProgressAlone }
            for node in aside.values { node.curlsByProgress = sendsCurlProgressAlone }
            for mask in masks.values { mask.node.curlsByProgress = sendsCurlProgressAlone }
        }
    }

    /// How many surfaces texts hold, in every renderer together (see
    /// `TextSurface`).
    public var textSurfacesHeld: Int { TextSurface.held }

    private var behinds: [UUID: GlassBehind] = [:]
    /// Where each hatched layer is in the scene's `layers`, in order.
    private var hatchIndices: [Int] = []
    /// Each hatched layer's drawer and shader, kept while it stays hatched.
    private var hatchers: [UUID: Hatcher] = [:]

    /// Where image and video layers get their pictures. Without one they draw
    /// as a grey box, as they do when a file is missing.
    public var media: MediaProvider?

    /// Draws the 3D objects.
    let objects = ObjectPass()

    /// How many device pixels to rasterise per point. Raise it for Retina
    /// screens and high-resolution exports.
    public var contentsScale: CGFloat = 2 {
        didSet {
            // What is aside would all be drawn again at the new scale for
            // layers out of sight: made afresh if they come back instead.
            if contentsScale != oldValue { aside = [:] }
            for node in nodes.values { node.setContentsScale(contentsScale, holdingText: holdsTextScale) }
            for mask in masks.values { mask.node.setContentsScale(contentsScale, holdingText: holdsTextScale) }
        }
    }

    /// On screen, how many of the screen's pixels a composition point
    /// covers, which zoomed out is fewer than `contentsScale`: hatching is
    /// drawn no finer than that, as finer costs time and shows nothing
    /// more. Nil off screen, where hatching is drawn at `contentsScale`.
    public var screenScale: CGFloat?
    /// While set, a change of `contentsScale` leaves texts with the pictures
    /// they have, stretched; cleared, they are drawn again at the scale now.
    /// For a pinch on the canvas, whose every step is a new scale: drawing
    /// every text in the project again on each step (630 of them, in a
    /// large import) is what made zooming stutter. Never set for exports.
    public var holdsTextScale = false {
        didSet {
            guard oldValue, !holdsTextScale else { return }
            for node in nodes.values { node.settleTextScale() }
            for mask in masks.values { mask.node.settleTextScale() }
        }
    }

    public init() {
        for layer in [rootLayer, contentLayer] {
            layer.anchorPoint = .zero
            layer.actions = Node.noActions
        }
        rootLayer.masksToBounds = true
        rootLayer.addSublayer(contentLayer)
    }

    /// Takes every picture and video frame out of the layers, which keep
    /// them in memory whatever the media library lets go of. The next
    /// `render` asks for them again.
    public func letGoOfPictures() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        aside = [:]
        for node in nodes.values { node.letGoOfPictures() }
        for mask in masks.values { mask.node.letGoOfPictures() }
        objects.letGo()
        CATransaction.commit()
    }

    /// Whether anything in the scene last rendered is drawn from what is
    /// behind it: glass, a background blur, hatching or a progressive
    /// blur. Core Animation cannot be trusted to know such a layer has
    /// changed when something under it has, so a drawing of only what
    /// changed (`OffscreenRenderer`, for motion blur's moments) is not
    /// made of such a scene.
    var seesBehind: Bool {
        !glassIndices.isEmpty || !hatchIndices.isEmpty || !rampIndices.isEmpty || nodes.values.contains { $0.backdropShown }
    }

    public func render(_ scene: ResolvedScene) {
        renderTree(scene)
        if drawsGlassBehind, !glassIndices.isEmpty { drawGlassBehind(scene) } else if !behinds.isEmpty { behinds = [:] }
        if !hatchIndices.isEmpty { drawHatching(scene) } else if !hatchers.isEmpty { hatchers = [:] }
        if !rampIndices.isEmpty { drawRamps(scene) } else if !rampers.isEmpty { rampers = [:] }
    }

    // MARK: Progressive blur

    private var rampIndices: [Int] = []
    private var rampers: [UUID: Ramper] = [:]

    private final class Ramper {
        let picture = GlassBehind()
        let pass = RampBlurPass()
        var pixelsPerPoint: Double?
    }

    /// Draws each layer with a progressive blur by itself, upright in its
    /// own points with room round it for the blur to spread, blurs that
    /// picture along the ramp, and hands it to the layer to show in place
    /// of what it draws, as hatching does.
    private func drawRamps(_ scene: ResolvedScene) {
        var kept: [UUID: Ramper] = [:]
        var shown: [(Node, IOSurface?, Size2, Double)] = []
        for i in rampIndices where i < scene.layers.count {
            let layer = scene.layers[i]
            guard let node = nodes[layer.id], layer.size.width > 0, layer.size.height > 0 else { continue }
            let ramp = layer.blur > 0 ? layer.blurRamp.ramp : nil
            if Self.isFadedOut(layer, in: scene) {
                shown.append((node, nil, layer.size, 0))
                continue
            }
            let ramper = rampers[layer.id] ?? Ramper()
            kept[layer.id] = ramper
            // A Gaussian reaches about three deviations: one and a half
            // times the blur as Figma measures it.
            let margin = ((ramp.map { max(layer.blur, $0.startRadius, 0) * 1.5 } ?? 0) + (layer.surface.texture?.radius ?? 0)).rounded(.up)
            let wide = layer.size.width + margin * 2, tall = layer.size.height + margin * 2
            var perPoint = Double(min(node.pixelScale, screenScale ?? node.pixelScale)) * Double(Self.stretch(of: layer, in: scene))
            if holdsTextScale, let held = ramper.pixelsPerPoint { perPoint = held }
            perPoint = max(min(perPoint, Double(GlassBehind.largestSide) / max(wide, tall)), 0.05)
            ramper.pixelsPerPoint = perPoint
            let width = max(Int((wide * perPoint).rounded(.up)), 1), height = max(Int((tall * perPoint).rounded(.up)), 1)
            let sx = Double(width) / wide, sy = Double(height) / tall
            let alone = ResolvedScene(time: 0, size: layer.size, background: nil, layers: Self.alone(i, in: scene), masks: scene.masks)
            let toPicture = Projective(Affine.translation(Vec2(margin, margin)).then(.scale(Vec2(sx, sy))))
            var surface: IOSurface?
            if let drawn = ramper.picture.draw(alone, transform: toPicture, width: width, height: height,
                                               contentsScale: CGFloat(perPoint), media: media) {
                func point(_ p: Vec2) -> CGPoint {
                    CGPoint(x: (margin + p.x * layer.size.width) * sx, y: (margin + p.y * layer.size.height) * sy)
                }
                let work = RampBlurPass.Work(
                    ramp: ramp.map { .init(start: max($0.startRadius, 0) * sx, end: layer.blur * sx, from: point($0.start), to: point($0.end)) },
                    noise: layer.surface.noise, texture: layer.surface.texture, pixelsPerPoint: sx)
                surface = ramper.pass.draw(drawn, generation: ramper.picture.generation, work: work)
            }
            shown.append((node, surface, layer.size, margin))
        }
        rampers = kept
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (node, surface, size, margin) in shown { node.showHatching(surface, size: size, outset: margin) }
        CATransaction.commit()
    }

    /// Draws, for each glass, a picture of the glass over the layers drawn
    /// before it (everything behind it, in the order the screen draws, so
    /// in a 3D frame by depth: what is before it in its group, its groups'
    /// own fills, and all before them), upright over the part of the
    /// composition the glass works in that can be seen, at the canvas's
    /// pixels a point, and hands it over. Time is left out, so a still
    /// background is not drawn again.
    private func drawGlassBehind(_ scene: ResolvedScene) {
        var kept: [UUID: GlassBehind] = [:]
        var shown: [(Node, IOSurface?, CGRect, Projective)] = []
        let composition = CGRect(origin: .zero, size: scene.size.cg)
        let order = scene.drawingOrder()
        var rank = [Int](repeating: 0, count: scene.layers.count)
        for (place, index) in order.enumerated() { rank[index] = place }
        for i in glassIndices where i < scene.layers.count {
            let id = scene.layers[i].id
            guard let node = nodes[id], let whole = node.glassBehindArea,
                  let world = scene.worldProjection(of: id), let toLocal = world.inverted else { continue }
            let corners = [Vec2(whole.minX, whole.minY), Vec2(whole.maxX, whole.minY),
                           Vec2(whole.maxX, whole.maxY), Vec2(whole.minX, whole.maxY)].compactMap(world.apply)
            guard corners.count == 4, var around = Box(around: corners) else { continue }
            if let visible = visibleArea {
                // What can be seen, and as far again as the bend and frost
                // reach, so the seen part bends in what lies just past it;
                // snapped out to quarters of the view, so a small pan draws
                // nothing again.
                let reach = Double(-whole.minX) * Double(Self.stretch(of: scene.layers[i], in: scene))
                let step = max(Double(max(visible.width, visible.height)) / 4, 1)
                let seen = Box(minX: (Double(visible.minX) - reach) / step, minY: (Double(visible.minY) - reach) / step,
                               maxX: (Double(visible.maxX) + reach) / step, maxY: (Double(visible.maxY) + reach) / step)
                around = Box(minX: max(around.minX, seen.minX.rounded(.down) * step), minY: max(around.minY, seen.minY.rounded(.down) * step),
                             maxX: min(around.maxX, seen.maxX.rounded(.up) * step), maxY: min(around.maxY, seen.maxY.rounded(.up) * step))
                guard around.width > 0, around.height > 0 else { continue }
            }
            // Whole pixels, so the picture's lie on the composition's.
            let texels = min(Double(node.pixelScale), Double(GlassBehind.largestSide) / max(around.width, around.height, 1))
            let area = CGRect(x: floor(around.minX * texels) / texels, y: floor(around.minY * texels) / texels,
                              width: 0, height: 0)
                .union(CGRect(x: ceil(around.maxX * texels) / texels, y: ceil(around.maxY * texels) / texels, width: 0, height: 0))
                .intersection(composition)
            guard !area.isNull, area.width > 0, area.height > 0 else { continue }
            let width = Int((area.width * texels).rounded()), height = Int((area.height * texels).rounded())
            let toPicture = Projective(.translation(Vec2(-area.minX, -area.minY))).then(Projective(.scale(Vec2(texels, texels))))
            // The groups holding the glass at full strength: what they do to
            // the glass (fade, blend, blur, mask) they do to its picture on
            // the canvas, and done in the picture too, it came out twice,
            // or, through backdrops in a faded group, saw nothing behind.
            var holders = Set<UUID>()
            var up = scene.parentID(of: id)
            while let parent = up, holders.insert(parent).inserted { up = scene.parentID(of: parent) }
            var layers: [ResolvedLayer] = []
            for j in scene.layers.indices where rank[j] < rank[i] {
                layers.append(holders.contains(scene.layers[j].id) ? Self.atFullStrength(scene.layers[j]) : scene.layers[j])
            }
            layers.append(Self.glassOnly(scene.layers[i]))
            let behind = ResolvedScene(time: 0, size: scene.size, background: scene.background, layers: layers, masks: scene.masks)
            let drawer = behinds[id] ?? GlassBehind()
            kept[id] = drawer
            let surface = drawer.draw(behind, transform: toPicture, width: width, height: height,
                                      contentsScale: CGFloat(texels), media: media)
            shown.append((node, surface, area, toLocal))
        }
        behinds = kept
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (node, surface, area, toLocal) in shown { node.showGlassBehind(surface, area: area, toLocal: toLocal) }
        CATransaction.commit()
    }

    /// A hatched layer's drawer, the shader run over its picture, and the
    /// pixels a point it was last drawn at.
    private final class Hatcher {
        let picture = GlassBehind()
        let pass = HatchingPass()
        var pixelsPerPoint: Double?
        /// What it last drew, to tell a layer being resized or retuned.
        var size: Size2?
        var hatching: Hatching?
        var isDraft = false
        /// The picture it last handed over, and when it was drawn.
        var shown: IOSurface?
        var drawnAt: CFTimeInterval = 0
    }

    /// The least time between two draft drawings of one layer's hatching.
    /// Between them the last picture is stretched to the layer's new size,
    /// a few pixels' difference: each drawing is a trip to another thread
    /// and two waits on the graphics chip, about 8 ms whatever the size,
    /// and a drag sends a step for every move of the mouse.
    private static let draftInterval: CFTimeInterval = 0.04

    /// While set, a hatched layer whose size or settings change is drawn at
    /// half the pixels a point (never under one), and stays so until this
    /// is cleared and the scene rendered again. For a drag on the canvas or
    /// in a field, each step of which hatches the layer afresh: on a large
    /// Retina picture that is some six million pixels a step, and the
    /// processor waits on the graphics chip for each (3 December 2026: a
    /// resize step 11 ms against 3 plain). Layers only moved, turned or
    /// scaled keep their pictures as they are. Never set for exports.
    public var draftsHatching = false

    /// Whether the scene last rendered has a hatched layer.
    public var hasHatching: Bool { !hatchIndices.isEmpty }

    /// How many layers are holding hatched pictures. For the tests.
    var hatchedLayers: Int { hatchers.count }

    /// Draws each hatched layer (`ResolvedLayer.hatching`) by itself,
    /// upright in its own points, children and all, then runs the Charcoal
    /// Hatching shader over that picture and hands the result to the layer,
    /// which shows it in place of what it draws. Drawn at the pixels a point
    /// the layer covers (the canvas's or the export's, times every scale
    /// on the way), so the lines stay sharp however far it is zoomed or
    /// scaled, and no bigger than `GlassBehind.largestSide`. While a pinch
    /// holds texts (`holdsTextScale`), hatching keeps the scale it had, and
    /// is drawn again when the pinch settles.
    private func drawHatching(_ scene: ResolvedScene) {
        var kept: [UUID: Hatcher] = [:]
        var shown: [(Node, IOSurface?, Size2)] = []
        for i in hatchIndices where i < scene.layers.count {
            let layer = scene.layers[i]
            guard let node = nodes[layer.id], let hatching = layer.hatching.hatching,
                  layer.size.width > 0, layer.size.height > 0 else { continue }
            // Faded right out, as a clip waiting off stage is: nothing of it
            // shows, so nothing is drawn and its pictures are let go (some
            // 130 MB for a full frame at 4K). Without this every hatched
            // layer in a project was hatched on every frame of an export,
            // and a hatched video decoded, wherever the timeline was.
            if Self.isFadedOut(layer, in: scene) {
                shown.append((node, nil, layer.size))
                continue
            }
            let hatcher = hatchers[layer.id] ?? Hatcher()
            kept[layer.id] = hatcher
            let side = max(layer.size.width, layer.size.height)
            var perPoint = Double(min(node.pixelScale, screenScale ?? node.pixelScale)) * Double(Self.stretch(of: layer, in: scene))
            if holdsTextScale, let held = hatcher.pixelsPerPoint { perPoint = held }
            perPoint = max(min(perPoint, Double(GlassBehind.largestSide) / side), 0.05)
            hatcher.pixelsPerPoint = perPoint
            let changed = hatcher.size != nil && (hatcher.size != layer.size || hatcher.hatching != hatching)
            hatcher.isDraft = draftsHatching && (changed || hatcher.isDraft)
            let now = CACurrentMediaTime()
            if hatcher.isDraft, changed, hatcher.shown != nil, now - hatcher.drawnAt < Self.draftInterval {
                // Too soon after the last: the picture it has, at the new size.
                shown.append((node, hatcher.shown, layer.size))
                continue
            }
            if hatcher.isDraft { perPoint = max(perPoint / 2, min(perPoint, 1)) }
            if changed || hatcher.size == nil { hatcher.drawnAt = now }
            hatcher.size = layer.size
            hatcher.hatching = hatching
            let width = max(Int((layer.size.width * perPoint).rounded(.up)), 1)
            let height = max(Int((layer.size.height * perPoint).rounded(.up)), 1)
            let alone = ResolvedScene(time: 0, size: layer.size, background: nil, layers: Self.alone(i, in: scene),
                                      masks: scene.masks)
            let toPicture = Projective(.scale(Vec2(Double(width) / layer.size.width, Double(height) / layer.size.height)))
            var surface: IOSurface?
            if let drawn = hatcher.picture.draw(alone, transform: toPicture, width: width, height: height,
                                                contentsScale: CGFloat(perPoint), media: media) {
                surface = hatcher.pass.draw(drawn, generation: hatcher.picture.generation, hatching: hatching,
                                            layout: layer.size.cg, pixelsPerPoint: Double(width) / layer.size.width)
            }
            hatcher.shown = surface
            shown.append((node, surface, layer.size))
        }
        hatchers = kept
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (node, surface, size) in shown { node.showHatching(surface, size: size) }
        CATransaction.commit()
    }

    /// Whether the layer, or a group holding it, is at no opacity at all.
    static func isFadedOut(_ layer: ResolvedLayer, in scene: ResolvedScene) -> Bool {
        if layer.opacity <= 0 { return true }
        var up = layer.parentID
        while let id = up, let parent = scene.layer(id) {
            if parent.opacity <= 0 { return true }
            up = parent.parentID
        }
        return false
    }

    /// The layer at `index` and everything inside it, as a scene of their
    /// own: the layer upright at the origin with nothing done to it as a
    /// whole (no move, turn, scale, fade, blend, blur, mask or shadow,
    /// which are done to the hatched picture instead), its children as they
    /// are. Glass and background blur under hatching have nothing behind
    /// them to show.
    static func alone(_ index: Int, in scene: ResolvedScene) -> [ResolvedLayer] {
        var bare = scene.layers[index]
        let id = bare.id
        bare.parentID = nil
        bare.position = bare.anchor
        bare.scale = Vec2(1, 1)
        bare.rotation = 0
        bare.warp = .none
        bare.placed = .none
        bare.zIndex = 0
        bare.opacity = 1
        bare.blendMode = .normal
        bare.blur = 0
        bare.blurRamp = .even
        bare.surface = .plain
        bare.mask = nil
        bare.reveal = .none
        bare.curl = .none
        bare.motion = .none
        bare.shadows = []
        bare.backgroundBlur = nil
        bare.glass = .none
        bare.hatching = .none
        var layers = [bare]
        var inside: Set<UUID> = [id]
        let all = scene.layers
        for j in all.indices.dropFirst(index + 1) {
            guard let parent = all[j].parentID, inside.contains(parent) else { continue }
            inside.insert(all[j].id)
            layers.append(all[j])
        }
        return layers
    }

    /// `layer` as only its glass: no fills, strokes, shadows, blurs, mask,
    /// fade or blend, and no light, which the layer itself draws over its
    /// fills. Drawn last over what is behind it by a picture's renderer,
    /// whose backdrops bend, split and frost exactly as an export's do;
    /// filtering that picture again on the canvas instead read the colour
    /// split's map out of place (a cyan band along the top and bottom).
    static func atFullStrength(_ group: ResolvedLayer) -> ResolvedLayer {
        var full = group
        full.opacity = 1
        full.blendMode = .normal
        full.blur = 0
        full.mask = nil
        full.reveal = .none
        full.curl = .none
        full.motion = .none
        // A frame's strokes lie over its children, the glass among them.
        full.frame?.strokes = []
        return full
    }

    static func glassOnly(_ layer: ResolvedLayer) -> ResolvedLayer {
        var bare = layer
        switch bare.content {
        case .shape(var shape):
            shape.fills = []
            shape.strokes = []
            bare.content = .shape(shape)
        default:
            bare.frame?.fills = []
            bare.frame?.strokes = []
        }
        if case .glass(var glass) = bare.glass {
            glass.lightIntensity = 0
            bare.glass = .glass(glass)
        }
        bare.shadows = []
        bare.innerShadows = []
        bare.blur = 0
        bare.backgroundBlur = nil
        bare.opacity = 1
        bare.blendMode = .normal
        bare.mask = nil
        bare.reveal = .none
        bare.curl = .none
        bare.motion = .none
        return bare
    }

    private func renderTree(_ scene: ResolvedScene) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let bounds = CGRect(origin: .zero, size: scene.size.cg)
        if rootLayer.bounds != bounds {
            rootLayer.bounds = bounds
            contentLayer.frame = bounds
        }
        contentLayer.backgroundColor = scene.background?.cgColor

        // Layers are read in place, by index: `for in` copied every one,
        // which in a large project cost as much as comparing it.
        let layers = scene.layers
        // While every layer is where it was last time, under the same
        // parent, the tree's shape is as it was and only the layers
        // themselves need looking at.
        var sameTree = layers.count == drawn.count
        var glassAt: [Int] = []
        var hatchAt: [Int] = []
        var rampAt: [Int] = []
        for i in layers.indices {
            let id = layers[i].id
            let node: Node
            if sameTree, drawn[i].id == id, drawn[i].parent == layers[i].parentID {
                node = drawn[i].node
            } else {
                sameTree = false
                node = nodes[id] ?? {
                    // Back from aside as it left, or new.
                    if let kept = aside.removeValue(forKey: id) {
                        nodes[id] = kept
                        return kept
                    }
                    let made = Node(scale: contentsScale)
                    made.flipsContents = flipsContents
                    made.textAsSurfaces = showsTextAsSurfaces
                    made.curlsByProgress = sendsCurlProgressAlone
                    made.drawsGlassBehind = drawsGlassBehind
                    made.objects = objects
                    nodes[id] = made
                    return made
                }()
            }
            if !holdsTextScale, case .text = layers[i].content {
                node.setTextZoom(Self.textZoom(of: layers[i], in: scene, scale: contentsScale))
            }
            if !holdsTextScale, case .model = layers[i].content {
                node.setObjectPixels(objectPixels(of: layers[i], in: scene))
            }
            if case .spread = layers[i].motion { node.setMotionZoom(Self.stretch(of: layers[i], in: scene)) }
            node.update(layers[i], media: media)
            if layers[i].glass != .none { glassAt.append(i) }
            if layers[i].hatching != .none { hatchAt.append(i) } else if (layers[i].blurRamp != .even && layers[i].blur > 0) || layers[i].surface != .plain { rampAt.append(i) }
        }
        glassIndices = glassAt
        hatchIndices = hatchAt
        rampIndices = rampAt
        glassScene = glassAt.isEmpty ? nil : scene

        if !sameTree {
            var seen = Set<UUID>(minimumCapacity: layers.count)
            var children: [UUID?: [CALayer]] = [:]
            var placed: [Drawn] = []
            placed.reserveCapacity(layers.count)
            for i in layers.indices {
                guard let node = nodes[layers[i].id] else { continue }
                seen.insert(layers[i].id)
                children[layers[i].parentID, default: []].append(node.container)
                placed.append(Drawn(id: layers[i].id, parent: layers[i].parentID, node: node))
            }
            for (id, node) in nodes where !seen.contains(id) {
                node.container.removeFromSuperlayer()
                nodes[id] = nil
                guard keepsHiddenLayers else { continue }
                // Its mask goes with the scene it left: back unmasked, it
                // would still wear it.
                if node.container.mask != nil { node.container.mask = nil }
                aside[id] = node
            }
            Self.setSublayers(contentLayer, children[nil] ?? [])
            for i in layers.indices {
                guard case .group = layers[i].content, let node = nodes[layers[i].id] else { continue }
                Self.setSublayers(node.children, children[layers[i].id] ?? [])
            }
            drawn = placed
        }
        // Nothing to give or take away when no layer has a mask or had one.
        if !(scene.masks.isEmpty && masks.isEmpty) { updateMasks(scene) }
    }

    /// The layers as last drawn, in order, with their parents and nodes.
    private struct Drawn {
        let id: UUID
        let parent: UUID?
        let node: Node
    }
    private var drawn: [Drawn] = []

    /// Gives every masked layer its mask, drawn by a node of its own and
    /// placed in the masked layer's space, and takes masks away that have
    /// gone.
    private func updateMasks(_ scene: ResolvedScene) {
        var masked = Set<UUID>()
        // By place, passing over the unmasked without copying them or
        // looking up their nodes: nearly every layer, every frame.
        let layers = scene.layers
        for i in layers.indices {
            guard let mask = layers[i].mask, let source = scene.mask(mask.layerID),
                  let node = nodes[layers[i].id] else { continue }
            let resolved = layers[i]
            let made = masks[resolved.id] ?? {
                let m = MaskNode(scale: contentsScale)
                m.node.flipsContents = flipsContents
                m.node.textAsSurfaces = showsTextAsSurfaces
                m.node.curlsByProgress = sendsCurlProgressAlone
                m.node.objects = objects
                masks[resolved.id] = m
                return m
            }()
            if !holdsTextScale, case .text = source.content {
                made.node.setTextZoom(Self.textZoom(of: source, in: scene, scale: contentsScale))
            }
            if !holdsTextScale, case .model = source.content {
                made.node.setObjectPixels(objectPixels(of: source, in: scene))
            }
            made.update(source, mask: mask, bounds: node.container.bounds, media: media)
            if case .model(let model) = source.content, model.shading > 0 {
                node.setObjectShading(model, size: source.size, transform: mask.transform, pixels: made.node.objectPixels, media: media)
            } else {
                node.setObjectShading(nil, media: media)
            }
            if node.container.mask !== made.root { node.container.mask = made.root }
            masked.insert(resolved.id)
        }
        // A layer no longer masked is one that had a mask node: only those
        // can still wear one.
        for id in masks.keys where !masked.contains(id) {
            masks[id] = nil
            if let node = nodes[id] {
                if node.container.mask != nil { node.container.mask = nil }
                node.setObjectShading(nil, media: media)
            }
        }
    }

    /// How much bigger than its own size a text is drawn, through its own
    /// scale and every group's and frame's around it, so its picture can be
    /// drawn that much finer: a text in a frame scaled to 300% was drawn at
    /// its own size and stretched, and came out soft on the canvas and in
    /// exports. Rounded up in steps of about 41% (a half power of two) so a
    /// Scale action draws the text again a handful of times rather than on
    /// every frame, and held so the picture's longer side stays within
    /// `TextImage.maxSide` pixels: below 1 when the scale alone would pass
    /// it (a 600 point headline at 800% on a Retina screen asked for 9,600
    /// pixels and about 100 MB), though never coarser than a pixel a point.
    static func textZoom(of layer: ResolvedLayer, in scene: ResolvedScene, scale: CGFloat) -> CGFloat {
        let side = max(layer.size.width, layer.size.height, 1)
        let s = max(Double(scale), 1)
        return min(stretch(of: layer, in: scene), CGFloat(max(TextImage.maxSide / (side * s), 1 / s)))
    }

    /// How much bigger than its own size a layer shows, through its own
    /// scale and every group's and frame's around it, rounded up in steps
    /// of about 41% (a half power of two), never below 1.
    static func stretch(of layer: ResolvedLayer, in scene: ResolvedScene, times more: Double = 1) -> CGFloat {
        guard let w = scene.worldTransform(of: layer.id) else { return 1 }
        let stretch = max(hypot(w.a, w.b), hypot(w.c, w.d)) * more
        guard stretch.isFinite, stretch > 1.001 else { return 1 }
        return CGFloat(pow(2, (log2(stretch) * 2).rounded(.up) / 2))
    }

    /// How many pixels a point of a 3D object is drawn at: what the screen
    /// or the export shows of it, through every scale it sits in.
    private func objectPixels(of layer: ResolvedLayer, in scene: ResolvedScene) -> Double {
        // In a 3D frame its picture is as large as it is near, which its
        // flat place does not say.
        var nearer = 1.0
        if case .model(let object) = layer.content, object.view != nil, let seen = layer.placed.projection {
            nearer = abs(seen.a) / max(abs(layer.scale.x), abs(layer.scale.y), 1e-6)
        }
        return Double(min(contentsScale, screenScale ?? contentsScale)) * Double(Self.stretch(of: layer, in: scene, times: nearer))
    }

    /// Only touches the tree when the order actually changed.
    private static func setSublayers(_ parent: CALayer, _ layers: [CALayer]) {
        let current = parent.sublayers ?? []
        if current.count == layers.count && zip(current, layers).allSatisfy({ $0 === $1 }) { return }
        parent.sublayers = layers
    }
}

// MARK: - A mask

/// The layer a mask is set to: the mask layer, drawn as it would be on its
/// own and moved into the masked layer's space. Core Animation keeps the
/// masked layer where this is opaque.
private final class MaskNode {
    let root = CALayer()
    let node: Node

    init(scale: CGFloat) {
        node = Node(scale: scale)
        node.ignoresBlend = true
        root.anchorPoint = .zero
        root.actions = Node.noActions
        root.addSublayer(node.container)
    }

    private var luminance = false

    func update(_ source: ResolvedLayer, mask: ResolvedMask, bounds: CGRect, media: MediaProvider?) {
        if mask.luminance != luminance {
            luminance = mask.luminance
            root.filters = luminance ? Blending.luminanceToAlpha().map { [$0] } : nil
        }
        root.frame = bounds
        // By its brightness, a see-through part counts as it looks.
        node.setObjectKind(luminance ? .seen : .solid, part: mask.surface.map { ObjectPass.Part(name: $0, inFront: mask.surfacesInFront) })
        node.update(source, media: media)
        node.container.transform = mask.transform.caTransform
    }
}

// MARK: - One layer

final class Node {
    /// No implicit animation on anything this renderer creates. Never
    /// mutated after it is made, and `NSNull` is immutable, so sharing it
    /// between an export's thread and the main thread is safe.
    nonisolated(unsafe) static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "opacity": NSNull(),
        "sublayers": NSNull(), "contents": NSNull(), "path": NSNull(), "fillColor": NSNull(),
        "strokeColor": NSNull(), "lineWidth": NSNull(), "strokeStart": NSNull(), "strokeEnd": NSNull(),
        "shadowColor": NSNull(), "shadowOffset": NSNull(), "shadowRadius": NSNull(), "shadowOpacity": NSNull(),
        "filters": NSNull(), "colors": NSNull(), "locations": NSNull(), "startPoint": NSNull(),
        "endPoint": NSNull(), "frame": NSNull(), "mask": NSNull(), "backgroundColor": NSNull(),
        "lineDashPattern": NSNull(), "lineDashPhase": NSNull(), "masksToBounds": NSNull(), "hidden": NSNull(), "shadowPath": NSNull(),
    ]

    let container = CALayer()
    /// A group's children, set by the renderer. Clipping happens here rather
    /// than on the container, so a clipping group keeps its shadow, and a
    /// frame clips to its own rounded outline.
    let children = CALayer()
    private let clipMask = CAShapeLayer()
    /// Whether texts' pictures are surfaces (`TextImage.contents`). Takes
    /// hold with the next picture drawn.
    var textAsSurfaces = false
    /// Whether a curl that has only moved on is sent to the screen as its
    /// progress alone. Core Animation packs a layer's Core Image filter up
    /// whole each time `filters` is set, and every picture in it as all its
    /// pixels however it was made: for a curling 1920 by 1080 page that is
    /// its back, 8 MB (and was 16, with a clear page under it of the same
    /// size), drawn out and packed on the main thread at every frame of the
    /// curl (6 ms), into blocks of 4,
    /// 6 and 10 MB that are let go at once but stay counted against the app
    /// until the system wants them: half a gigabyte after the three curls
    /// of the user's Revamp 08 (12 December 2026). So the filter is set
    /// once, named, and each frame after adds a tiny animation that holds
    /// its time at the curl's progress (`filters.curl.inputTime`), which is
    /// a few hundred bytes. Anything else changing (the corner, the size,
    /// the back, a blur) sets the filter again.
    var curlsByProgress = false
    /// The curl's filter is on the container, as `curlBackSent` and the
    /// corner in `curl` had it.
    private var curlSent = false
    private var curlBackSent: CIImage?
    private static let curlName = "curl"
    var flipsContents = false {
        didSet {
            last = nil
            // Picture fills are built the right way up for one or the other.
            if !signature.isEmpty { clearPaint() }
        }
    }
    /// Whether glass shows a picture the renderer draws of what is behind it
    /// (`GlassBehind`) rather than looking through a backdrop.
    var drawsGlassBehind = false {
        didSet {
            guard drawsGlassBehind != oldValue else { return }
            last = nil
            glass = nil
            arrangedShape = []
        }
    }
    /// The layer as it was last drawn. A frame where it has not changed
    /// leaves it alone: in a busy scene most layers are still at any moment,
    /// and during a drag only one moves.
    private var last: ResolvedLayer?
    private var scale: CGFloat
    /// The kinds of fill and stroke layers currently built, so they are only
    /// rebuilt when a paint changes kind rather than on every frame.
    private var signature: [String] = []
    private var paintLayers: [PaintLayers] = []
    private var blurRadius = 0.0
    private var blurRamp = BlurRampState.even
    /// The page curl last drawn, and the back of the page it was drawn
    /// with, kept while the look and size stay the same.
    private var curl: Curl = .none
    private var curlSize = Size2(0, 0)
    private var curlBack: (color: RGBA, size: CGSize, outline: CGPath?, image: CIImage)?
    /// Frosted glass: the blurred background, under the fills and clipped
    /// to the shape. Made when a layer first needs one.
    private var backdrop: CALayer?
    private let backdropMask = CAShapeLayer()
    private var backdropRadius = 0.0
    private var backdropRamp: BlurRamp?
    /// A progressive background blur's stronger steps, over `backdrop`.
    private var backdropBands: [(layer: CALayer, fade: CAGradientLayer, outline: CAShapeLayer)] = []
    fileprivate private(set) var backdropShown = false
    /// Figma's Glass: what is behind bent under the fills, the rim lit over
    /// them (see `GlassLayers`). Made when a layer first needs it.
    private var glass: GlassLayers?
    private var glassShown = false
    /// A shape's or frame's drop shadows, each a layer that draws only its
    /// shadow, from the outline, with the shape itself cut out of it; and
    /// its inner shadows, over its fills.
    private var shadowLayers: [ShadowLayer] = []
    /// The outline shadows were last cast from, and the look it came from,
    /// so a layer that only moves or fades never works it out again.
    /// The sublayers `arrange` last set, and what they were made of.
    private var arranged: [CALayer] = []
    private var arrangedShape: [Int] = []
    /// Counts the times the fills and strokes are built afresh, which
    /// changes the layers without changing their number.
    private var rebuilds = 0
    private var outlineLook: ResolvedShape?
    private var outlinePath: CGPath?
    private var innerShadowLayers: [InnerShadowLayer] = []
    /// The last shape's area, which for an even-odd path is a boolean
    /// operation: shapes with a picture are updated every frame, still or
    /// not, and worked this out again for their inner shadows and backdrop.
    private var areaCache: (shape: ResolvedShape, area: CGPath)?

    private func area(of shape: ResolvedShape) -> CGPath {
        if let areaCache, areaCache.shape == shape { return areaCache.area }
        let area = shape.area
        areaCache = (shape, area)
        return area
    }
    /// A mask's own node leaves its compositing to the mask, whatever the
    /// mask layer's blend mode.
    var ignoresBlend = false
    private var blend: BlendMode = .normal
    /// Whether the container has a mesh warp on it now (see `MeshWarp`).
    private var meshed = false
    /// A text layer's words: the current text, and the previous one while a
    /// Counter or Change Text moves from one to the other.
    private var textLayers: [CALayer] = []
    private var textKeys: [TextImage.Key?] = [nil, nil]
    private var textImages: [TextImage?] = [nil, nil]
    /// How much bigger than its own size the text shows (see
    /// `CoreAnimationRenderer.textZoom`); its pictures are drawn that much
    /// finer than `scale`.
    private var textZoom: CGFloat = 1
    /// The scale texts are drawn at: `scale`, or the one from before a
    /// pinch began while the renderer holds texts as they are.
    private var textBase: CGFloat
    private var textScale: CGFloat { textBase * textZoom }
    /// How much bigger than its own size the layer shows while it blurs,
    /// so its copies' one picture is drawn fine enough.
    private var motionZoom: CGFloat = 1
    /// A video layer's frame.
    private var mediaLayer: CALayer?
    /// What draws 3D objects, the renderer's; the picture of this layer's as
    /// it shows; and how many pixels a point it is drawn at.
    var objects: ObjectPass?
    private var object: ObjectPass.Picture?
    fileprivate private(set) var objectPixels = 0.0
    /// What the object is drawn for.
    private var objectKind = ObjectPass.Kind.seen
    private var objectPart: ObjectPass.Part?
    /// The light and dark of the 3D object that masks this layer, over all
    /// it draws (`setObjectShading`).
    private var objectShading: (layer: CALayer, picture: ObjectPass.Picture?, transform: Projective)?
    /// The object's file is still being read: looked at again when it comes.
    private var awaitsObject = false

    func letGoOfPictures() {
        for paint in paintLayers { paint.letGoOfPicture() }
        mediaLayer?.contents = nil
        object = nil
        objectShading?.layer.removeFromSuperlayer()
        objectShading = nil
        last = nil
    }
    /// While a text preset moves a text's letters, words or lines one by
    /// one, each of them, and the pictures they are drawn from.
    private var unitLayers: [TextUnitLayer] = []
    private var unitImages: [UnitImageKey: TextImage] = [:]
    /// Made the first time a Mask preset clips the layer: a holder as big as
    /// the part that shows, clipping, around the layer's own sublayers.
    private var revealClip: CALayer?
    private var revealContent: CALayer?
    /// Made the first time motion blur draws the layer: copies of all it
    /// draws, averaged (see `MotionCopies`).
    private var motionCopies: MotionCopies?
    /// What the layer draws into: inside the copies once there are any.
    private var root: CALayer { motionCopies?.body ?? container }
    /// Where the layer's own sublayers go: inside the reveal once there is one.
    private var host: CALayer { shade?.content ?? revealContent ?? root }
    /// Made the first time the layer is hatched: everything it draws, hidden
    /// once the hatched picture of it shows, and that picture (see
    /// `CoreAnimationRenderer.drawHatching`). Its drop shadows stay outside,
    /// cast as ever.
    private var shade: (content: CALayer, picture: CALayer)?
    /// The sublayers the shade's holder last had.
    private var shadeArranged: [CALayer] = []

    init(scale: CGFloat) {
        self.scale = scale
        textBase = scale
        container.anchorPoint = .zero
        container.position = .zero
        container.allowsGroupOpacity = true
        container.actions = Self.noActions
        for l in [children, clipMask] {
            l.anchorPoint = .zero
            l.actions = Self.noActions
        }
        clipMask.fillColor = CGColor(gray: 0, alpha: 1)
    }

    func setContentsScale(_ scale: CGFloat, holdingText: Bool = false) {
        self.scale = scale
        last = nil
        container.contentsScale = scale
        for p in paintLayers { p.setContentsScale(scale) }
        // Text is a picture drawn at a scale, so it is drawn again, unless
        // the scale is still changing (see `holdsTextScale`).
        if !holdingText { settleTextScale() }
    }

    /// Draws the text again at the scale now, if it was drawn at another.
    func settleTextScale() {
        guard textBase != scale else { return }
        textBase = scale
        last = nil
        textKeys = [nil, nil]
    }

    func setTextZoom(_ zoom: CGFloat) {
        guard zoom != textZoom else { return }
        textZoom = zoom
        last = nil
        textKeys = [nil, nil]
    }

    func setObjectPixels(_ pixels: Double) {
        guard pixels != objectPixels else { return }
        objectPixels = pixels
        last = nil
    }

    func setObjectKind(_ kind: ObjectPass.Kind, part: ObjectPass.Part?) {
        guard kind != objectKind || part != objectPart else { return }
        objectKind = kind
        objectPart = part
        last = nil
    }

    func setMotionZoom(_ zoom: CGFloat) {
        guard zoom != motionZoom else { return }
        motionZoom = zoom
        last = nil
    }

    /// Whether the layer must be looked at again though it has not
    /// changed: a video, whose frame may have, and a picture fill still
    /// being read, which shows when it arrives. A picture that has come is
    /// left alone (11 December 2026): done again on every frame, each
    /// layer with one had its outline and picture set afresh, which Core
    /// Animation takes as a change and draws again, so nothing on a page
    /// with a picture on it could be told to be still.
    private func looksAgain(_ layer: ResolvedLayer) -> Bool {
        if case .video = layer.content { return true }
        if awaitsObject { return true }
        return paintLayers.contains { $0.awaitsPicture }
    }

    func update(_ layer: ResolvedLayer, media: MediaProvider?) {
        if looksAgain(layer) {
            last = nil
        } else {
            // Unwrapped first: comparing with the optional wrapped a copy
            // of the layer every frame.
            if let previous = last, previous == layer { return }
            last = layer
        }
        container.bounds = CGRect(origin: .zero, size: layer.size.cg)
        // The anchor point stays at the layer's origin and the whole local
        // transform goes in the matrix, so a layer of zero width or height
        // (a line) still turns about its real anchor.
        // A bent layer sits square at its parent's origin, and its mesh
        // carries every point of it to where it is seen.
        if let mesh = layer.placed.mesh, MeshWarp.isAvailable {
            container.transform = CATransform3DIdentity
            container.setValue(MeshWarp.transform(mesh, size: layer.size), forKey: "meshTransform")
            meshed = true
        } else {
            if meshed {
                container.setValue(nil, forKey: "meshTransform")
                meshed = false
            }
            container.transform = (layer.motion.placed ?? layer.projection).caTransform
        }
        // Siblings in a shared 3D space are drawn far to near, and flat
        // ones by their Z-Index, low to high: Core Animation orders
        // sublayers by `zPosition` (equal ones in list order), which moves
        // nothing here, as the transform sends no depth to the divide.
        let depth = CGFloat(layer.drawingKey)
        if container.zPosition != depth { container.zPosition = depth }
        container.opacity = Float(layer.opacity)
        updateMotion(layer.motion, size: layer.size)

        if !ignoresBlend, layer.blendMode != blend {
            blend = layer.blendMode
            container.compositingFilter = Blending.filter(for: blend)
        }

        // A shape or frame that draws something casts every shadow from its
        // outline, worked out only when there is a shadow to cast. Anything
        // else casts its first shadow from all it draws.
        let fromOutline = layer.look.map { !$0.fills.isEmpty || !$0.strokes.isEmpty } ?? false
        let outline = fromOutline && !layer.shadows.isEmpty ? cachedOutline(layer) : nil
        updateShadowLayers(outline == nil ? [] : layer.shadows, outline: outline,
                           strength: outline == nil ? 1 : layer.look.map(Self.strength) ?? 1)

        // Blur amounts arrive as Figma measures them, twice the Gaussian's
        // standard deviation. Core Animation's shadow radius is the standard
        // deviation, as is the blur filter's radius.
        if !fromOutline, let shadow = layer.shadow {
            container.shadowColor = shadow.color.cgColor
            container.shadowOffset = CGSize(width: shadow.offset.x, height: shadow.offset.y)
            container.shadowRadius = shadow.blur / 2
            container.shadowOpacity = Float(shadow.opacity)
            // Text, video and groups have no outline to spread.
            container.shadowPath = nil
        } else {
            container.shadowOpacity = 0
            container.shadowPath = nil
        }

        // The curl is cut to the layer's size, so a new size draws it again
        // (resizing a layer while paused mid-curl left the old one).
        if layer.blur != blurRadius || layer.blurRamp != blurRamp || layer.curl != curl || (layer.curl != .none && layer.size != curlSize) {
            // Only how far the curl has gone is new: its progress alone goes
            // to the screen (see `curlsByProgress`).
            if curlsByProgress, curlSent, case .curled(let now) = layer.curl, case .curled(let before) = curl, now.corner == before.corner,
               layer.blur == blurRadius, layer.blurRamp == blurRamp, layer.size == curlSize, back(of: layer) === curlBackSent {
                curl = layer.curl
                let hold = CABasicAnimation(keyPath: "filters.\(Self.curlName).inputTime")
                hold.fromValue = now.progress
                hold.toValue = now.progress
                // Over at once and held, so the screen is not kept drawing.
                hold.duration = 0.001
                hold.fillMode = .both
                hold.isRemovedOnCompletion = false
                container.add(hold, forKey: Self.curlName)
            } else {
                blurRadius = layer.blur
                blurRamp = layer.blurRamp
                curl = layer.curl
                curlSize = layer.size
                // A progressive blur is worked into the layer's picture instead.
                var filters: [Any] = layer.blur > 0 && !Self.ramps(layer, ignoresBlend) ? [Blur.filter(amount: layer.blur)] : []
                if case .curled(let c) = layer.curl {
                    let back = back(of: layer)
                    let made = PageCurlFilter.filters(c, size: layer.size.cg, back: back)
                    (made.first as? CIFilter)?.name = Self.curlName
                    filters += made
                    curlSent = !made.isEmpty
                    curlBackSent = back
                } else {
                    curlBack = nil
                    curlSent = false
                    curlBackSent = nil
                }
                container.removeAnimation(forKey: Self.curlName)
                container.filters = filters.isEmpty ? nil : filters
            }
        }
        updateReveal(layer.reveal, size: layer.size)
        updateShade((layer.hatching != .none && !ignoresBlend) || Self.worked(layer, ignoresBlend))

        switch layer.content {
        case .shape(let shape):
            updateShape(shape, size: layer.size, media: media)
            updateBackdrop(layer.backgroundBlur, shape: shape, size: layer.size)
            updateGlass(layer.glass, shape: shape, size: layer.size)
            updateInnerShadows(layer.innerShadows, shape: shape, strength: layer.innerShadows.isEmpty ? 1 : Self.strength(shape),
                               size: layer.size)
            arrange(fills: shape.fills.count, middle: nil)
        case .group:
            if let frame = layer.frame {
                updateShape(frame, size: layer.size, media: media)
                updateBackdrop(layer.backgroundBlur, shape: frame, size: layer.size)
                updateGlass(layer.glass, shape: frame, size: layer.size)
                updateInnerShadows(layer.innerShadows, shape: frame, strength: layer.innerShadows.isEmpty ? 1 : Self.strength(frame),
                                   size: layer.size)
                arrange(fills: frame.fills.count, middle: children)
            } else {
                if !signature.isEmpty { clearPaint() }
                backdropShown = false
                glassShown = false
                updateInnerShadows([], shape: nil, strength: 1, size: layer.size)
                arrange(fills: 0, middle: children)
            }
            updateClip(layer)
        case .text(let text):
            if !signature.isEmpty { clearPaint() }
            updateText(text, size: layer.size)
        case .video(let id, let time, let fit):
            if !signature.isEmpty { clearPaint() }
            // A clip faded right out is not read: its frame would be decoded
            // and made a picture for nothing to show (a clip waiting off
            // stage for its turn, or after it). It is read when it shows.
            if layer.opacity > 0 { updateMedia(media?.videoFrame(id, at: time), size: layer.size, fit: fit) }
        case .model(let model):
            if !signature.isEmpty { clearPaint() }
            if layer.opacity > 0 { updateObject(model, size: layer.size, media: media) }
        }
        if case .text = layer.content {} else if !textLayers.isEmpty { clearText() }
        switch layer.content {
        case .video, .model: break
        default:
            mediaLayer?.removeFromSuperlayer()
            mediaLayer = nil
            object = nil
        }
    }

    /// The layer's own sublayers in drawing order: drop shadows, the
    /// frosted backdrop, the glass, fills, inner shadows, the glass's light,
    /// a frame's children, strokes.
    /// Only touches the tree when that order changed.
    private func arrange(fills: Int, middle: CALayer?) {
        // What is built, in counts: when none of it changed since the last
        // time, neither did the order, which is most frames.
        let shape = [paintLayers.count, fills, shadowLayers.count, innerShadowLayers.count, shade == nil ? 0 : 1,
                     backdropShown ? 1 + backdropBands.count : 0,
                     glassShown ? 1 : 0, middle == nil ? 0 : 1, rebuilds]
        if shape == arrangedShape { return }
        arrangedShape = shape
        let roots = paintLayers.map(\.root)
        var wanted: [CALayer] = shade == nil ? shadowLayers.map(\.layer) : []
        if let shade { placeShade(shade, shadows: shadowLayers.map(\.layer)) }
        if backdropShown, let backdrop {
            wanted.append(backdrop)
            wanted += backdropBands.map(\.layer)
        }
        if glassShown, let glass { wanted += glass.underFills }
        wanted += roots.prefix(fills)
        wanted += innerShadowLayers.map(\.holder)
        if glassShown, let glass { wanted += glass.lights }
        if let middle { wanted.append(middle) }
        wanted += roots.dropFirst(fills)
        // Compared with what was last set rather than read back, which
        // copies the list out of Core Animation every frame.
        if arranged.count != wanted.count || !zip(arranged, wanted).allSatisfy({ $0 === $1 }) {
            host.sublayers = wanted
            arranged = wanted
        }
    }

    private func cachedOutline(_ layer: ResolvedLayer) -> CGPath? {
        if let look = layer.look, look == outlineLook, let outlinePath { return outlinePath }
        outlineLook = layer.look
        outlinePath = Self.outline(of: layer)
        return outlinePath
    }

    /// What a shape or frame covers, fills and strokes together, to cast its
    /// shadows from. Nil for anything else, and for a shape or frame that
    /// draws nothing, whose shadows (a frame's children's) come from what is
    /// drawn instead.
    private static func outline(of layer: ResolvedLayer) -> CGPath? {
        guard let shape = layer.look, !shape.fills.isEmpty || !shape.strokes.isEmpty else { return nil }
        let path = shape.area
        var covered: CGPath? = shape.isClosed && !shape.fills.isEmpty ? path : nil
        for stroke in shape.strokes where stroke.width > 0 {
            if let area = stroke.band {
                let band = area.cgPath.normalized(using: .evenOdd)
                covered = covered.map { $0.union(band) } ?? band
                continue
            }
            let dashed = stroke.drawnPath ?? (stroke.dashPattern.isEmpty ? path
                : path.copy(dashingWithPhase: stroke.dashOffset, lengths: stroke.dashPattern.map { CGFloat($0) }))
            let doubled = stroke.alignment != .center
            var band = dashed.copy(strokingWithWidth: stroke.width * (doubled ? 2 : 1), lineCap: stroke.cap.cg,
                                   lineJoin: stroke.join.cg, miterLimit: 10)
            if stroke.alignment == .inside { band = band.intersection(path) }
            if stroke.alignment == .outside { band = band.subtracting(path) }
            if let lines = stroke.headLines {
                band = band.union(lines.cgPath.copy(strokingWithWidth: stroke.width, lineCap: stroke.cap.cg, lineJoin: stroke.join.cg,
                                                    miterLimit: 10))
            }
            if let fills = stroke.headFills { band = band.union(fills.cgPath) }
            covered = covered.map { $0.union(band) } ?? band
        }
        return covered
    }

    /// How strongly a shape's shadows show: as strongly as its most solid
    /// fill, so a see-through card casts a faint shadow, as in Figma, even
    /// with a solid edge (the fill covers far more); a shape with only
    /// strokes, as its most solid stroke.
    private static func strength(_ shape: ResolvedShape) -> Double {
        let paints = shape.fills.isEmpty ? shape.strokes.map(\.paint) : shape.fills
        return paints.map { paint -> Double in
            switch paint {
            case .solid(let c): return c.a
            case .linear(let stops, _, _), .radial(let stops, _, _, _), .angular(let stops, _, _), .diamond(let stops, _, _, _): return stops.map(\.color.a).max() ?? 0
            case .image(let image): return image.opacity
            }
        }.max() ?? 1
    }

    private func updateShadowLayers(_ shadows: [ResolvedShadow], outline: CGPath?, strength: Double) {
        while shadowLayers.count > shadows.count { shadowLayers.removeLast().layer.removeFromSuperlayer() }
        while shadowLayers.count < shadows.count { shadowLayers.append(ShadowLayer(scale: scale)) }
        guard let outline else { return }
        let bounds = container.bounds
        for (layer, shadow) in zip(shadowLayers, shadows) {
            layer.update(shadow, outline: outline, strength: strength, bounds: bounds)
        }
    }

    private func updateInnerShadows(_ shadows: [ResolvedShadow], shape: ResolvedShape?, strength: Double, size: Size2) {
        let list = shape?.isClosed == true ? shadows : []
        while innerShadowLayers.count > list.count { innerShadowLayers.removeLast().holder.removeFromSuperlayer() }
        while innerShadowLayers.count < list.count { innerShadowLayers.append(InnerShadowLayer(scale: scale)) }
        guard let shape, !list.isEmpty else { return }
        let path = area(of: shape)
        for (layer, shadow) in zip(innerShadowLayers, list) {
            layer.update(shadow, path: path, strength: strength, bounds: CGRect(origin: .zero, size: size.cg))
        }
    }

    private func updateBackdrop(_ blur: BackgroundBlur?, shape: ResolvedShape, size: Size2) {
        backdropShown = false
        guard let blur else { return }
        if backdrop == nil {
            guard let made = Blur.makeBackdrop() else { return }
            made.anchorPoint = .zero
            made.actions = Self.noActions
            backdropMask.anchorPoint = .zero
            backdropMask.actions = Self.noActions
            backdropMask.fillColor = CGColor(gray: 0, alpha: 1)
            made.mask = backdropMask
            backdrop = made
        }
        guard let backdrop else { return }
        backdropShown = true
        backdrop.frame = CGRect(origin: .zero, size: size.cg)
        backdropMask.frame = backdrop.bounds
        backdropMask.path = area(of: shape)
        backdrop.opacity = Float(blur.blend)
        if blur.radius != backdropRadius || blur.ramp != backdropRamp {
            backdropRadius = blur.radius
            backdropRamp = blur.ramp
            if let ramp = blur.ramp, ramp.startRadius != blur.radius {
                // Progressive: the blur at the ramp's start under
                // everything, then each stronger one fading in over it.
                let radii = Blur.bandRadii(start: ramp.startRadius, end: blur.radius)
                backdrop.filters = radii[0] > 0 ? [Blur.filter(amount: radii[0])] : nil
                backdrop.isHidden = radii[0] <= 0
                backdropBands = radii.indices.dropFirst().compactMap { i in
                    guard let band = Blur.makeBackdrop() else { return nil }
                    let fade = CAGradientLayer(), outline = CAShapeLayer()
                    for l in [band, fade, outline] {
                        l.anchorPoint = .zero
                        l.actions = Self.noActions
                    }
                    band.filters = [Blur.filter(amount: radii[i])]
                    fade.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)]
                    fade.locations = [NSNumber(value: Double(i - 1) / Double(radii.count - 1)), NSNumber(value: Double(i) / Double(radii.count - 1))]
                    fade.startPoint = CGPoint(x: ramp.start.x, y: ramp.start.y)
                    fade.endPoint = CGPoint(x: ramp.end.x, y: ramp.end.y)
                    outline.fillColor = CGColor(gray: 0, alpha: 1)
                    fade.mask = outline
                    band.mask = fade
                    return (band, fade, outline)
                }
            } else {
                backdrop.filters = [Blur.filter(amount: blur.radius)]
                backdrop.isHidden = false
                backdropBands = []
            }
        }
        for band in backdropBands {
            band.layer.frame = backdrop.frame
            band.layer.opacity = Float(blur.blend)
            band.fade.frame = backdrop.bounds
            band.outline.frame = backdrop.bounds
            band.outline.path = backdropMask.path
        }
    }

    /// Where the glass works, in the layer's points, while it shows and
    /// draws what is behind it itself.
    var glassBehindArea: CGRect? {
        guard glassShown, let glass, glass.drawsBehind, !glass.whole.isEmpty else { return nil }
        return glass.whole
    }

    /// How finely the layer is drawn, in pixels a point of its own.
    var pixelScale: CGFloat { scale }

    func showGlassBehind(_ surface: IOSurface?, area: CGRect, toLocal: Projective) {
        glass?.show(surface, area: area, toLocal: toLocal)
    }

    /// Wraps what the layer draws in the shade while it is hatched, and
    /// unwraps it once it is not, so a layer that was hatched draws exactly
    /// as one that never was.
    /// Whether the layer's blur is progressive and drawn into a picture of
    /// it: not for a mask's node or a hatched layer, whose blur stays even.
    static func ramps(_ layer: ResolvedLayer, _ ignoresBlend: Bool) -> Bool {
        layer.blurRamp != .even && layer.blur > 0 && layer.hatching == .none && !ignoresBlend
    }

    /// Whether what the layer draws is shown as a picture of it, worked on:
    /// a progressive blur, Noise or Texture.
    static func worked(_ layer: ResolvedLayer, _ ignoresBlend: Bool) -> Bool {
        ramps(layer, ignoresBlend) || (layer.surface != .plain && layer.hatching == .none && !ignoresBlend)
    }

    private func updateShade(_ hatched: Bool) {
        let parent = revealContent ?? root
        if hatched, shade == nil {
            let content = CALayer(), picture = CALayer()
            for l in [content, picture] {
                l.anchorPoint = .zero
                l.actions = Self.noActions
            }
            content.sublayers = parent.sublayers
            // Hidden only once there is a picture to show instead.
            parent.sublayers = [content, picture]
            shade = (content, picture)
            shadeArranged = [content, picture]
            arranged = content.sublayers ?? []
            arrangedShape = []
        } else if !hatched, let shade {
            let shadows = shadowLayers.map(\.layer)
            parent.sublayers = (shadeArranged.filter { l in shadows.contains { $0 === l } }) + (shade.content.sublayers ?? [])
            self.shade = nil
            shadeArranged = []
            arranged = parent.sublayers ?? []
            arrangedShape = []
        }
    }

    /// The shade's holder: drop shadows, then what the layer draws (hidden),
    /// then the hatched picture.
    private func placeShade(_ shade: (content: CALayer, picture: CALayer), shadows: [CALayer]) {
        let wanted = shadows + [shade.content, shade.picture]
        guard shadeArranged.count != wanted.count || !zip(shadeArranged, wanted).allSatisfy({ $0 === $1 }) else { return }
        (revealContent ?? root).sublayers = wanted
        shadeArranged = wanted
    }

    /// Shows the hatched picture over the layer's box, or the layer as it is
    /// when there is none (no GPU).
    func showHatching(_ surface: IOSurface?, size: Size2, outset: Double = 0) {
        guard let shade else { return }
        if (shade.picture.contents as AnyObject?) !== surface { shade.picture.contents = surface }
        // A blurred picture reaches `outset` past the box on every side.
        let bounds = CGRect(x: 0, y: 0, width: size.width + outset * 2, height: size.height + outset * 2)
        let corner = CGPoint(x: -outset, y: -outset)
        if shade.picture.bounds != bounds { shade.picture.bounds = bounds }
        if shade.picture.position != corner { shade.picture.position = corner }
        // Off screen the tree runs y up, so the picture, drawn top row
        // first, is turned over, as glass's is.
        let flip = flipsContents ? CATransform3DMakeAffineTransform(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height))
                                 : CATransform3DIdentity
        if !CATransform3DEqualToTransform(shade.picture.transform, flip) { shade.picture.transform = flip }
        let hides = surface != nil
        if shade.content.isHidden != hides { shade.content.isHidden = hides }
    }

    private func updateGlass(_ state: GlassState, shape: ResolvedShape, size: Size2) {
        glassShown = false
        // A mask draws only its alpha, which a backdrop would muddy.
        guard case .glass(let look) = state, shape.isClosed, !ignoresBlend else { return }
        if glass == nil { glass = GlassLayers(drawsBehind: drawsGlassBehind) }
        guard let glass else { return }
        glassShown = true
        glass.update(look, shape: shape, area: area(of: shape), size: size, flips: flipsContents, pixelScale: scale)
    }

    /// The frame covering the layer's box or fitting inside it, centred, or
    /// a grey box where the file is missing, so the layer can still be seen
    /// and picked.
    private func updateMedia(_ image: CGImage?, size: Size2, fit: VideoFit) {
        if mediaLayer == nil {
            let l = CALayer()
            l.actions = Self.noActions
            l.masksToBounds = true
            host.sublayers = [l]
            mediaLayer = l
        }
        guard let mediaLayer else { return }
        let gravity: CALayerContentsGravity = fit == .fill ? .resizeAspectFill : .resizeAspect
        if mediaLayer.contentsGravity != gravity { mediaLayer.contentsGravity = gravity }
        mediaLayer.transform = CATransform3DIdentity
        mediaLayer.frame = CGRect(origin: .zero, size: size.cg)
        mediaLayer.transform = flipsContents ? CATransform3DMakeScale(1, -1, 1) : CATransform3DIdentity
        if let image {
            if (mediaLayer.contents as AnyObject?) !== image { mediaLayer.contents = image }
            mediaLayer.backgroundColor = nil
        } else {
            mediaLayer.contents = nil
            mediaLayer.backgroundColor = CGColor(gray: 0.5, alpha: 1)
        }
    }

    /// The object as it is turned, reaching past the layer's box where the
    /// turn makes it wider. A grey box stands for a missing file, as for a
    /// video.
    private func updateObject(_ model: ResolvedObject, size: Size2, media: MediaProvider?) {
        let mesh = media?.object(model.mediaID)
        awaitsObject = mesh == nil && media?.isBeingRead(model.mediaID) == true
        guard let mesh else {
            object = nil
            updateMedia(nil, size: size, fit: .fit)
            if awaitsObject { mediaLayer?.backgroundColor = nil }
            return
        }
        // Held until the layer shows the next one.
        let before = object
        object = objects?.picture(mesh, as: model, box: size, pixels: max(objectPixels, 0.05), kind: objectKind, part: objectPart)
        updateMedia(nil, size: size, fit: .fit)
        guard let mediaLayer else { return }
        mediaLayer.backgroundColor = nil
        guard let object else { return }
        if mediaLayer.contentsGravity != .resize { mediaLayer.contentsGravity = .resize }
        mediaLayer.transform = CATransform3DIdentity
        mediaLayer.frame = object.frame
        mediaLayer.transform = flipsContents ? CATransform3DMakeScale(1, -1, 1) : CATransform3DIdentity
        mediaLayer.contents = object.surface
        withExtendedLifetime(before) {}
    }

    /// Lays the light and dark of the 3D object masking this layer over all
    /// it draws; nil takes it away. Each layer a mask covers is shaded on
    /// its own and only where it draws (`sourceAtop`), which comes to the
    /// same as shading them all together. `transform` is from the object's
    /// space into this layer's. Called after `update`, on every frame.
    fileprivate func setObjectShading(_ model: ResolvedObject?, size: Size2 = Size2(0, 0), transform: Projective = .identity, pixels: Double = 1,
                                      media: MediaProvider?) {
        guard let model, model.shading > 0, let mesh = media?.object(model.mediaID),
              let picture = objects?.picture(mesh, as: model, box: size, pixels: max(pixels, 0.05), kind: .shading),
              let filter = PrivateFilter.make("sourceAtop") else {
            objectShading?.layer.removeFromSuperlayer()
            objectShading = nil
            return
        }
        let made = objectShading ?? {
            let l = CALayer()
            l.anchorPoint = .zero
            l.actions = Self.noActions
            l.compositingFilter = filter
            // Over everything else, whatever is put in after it.
            l.zPosition = 1
            return (l, nil, .identity)
        }()
        if made.picture !== picture || made.transform != transform {
            let frame = picture.frame
            made.layer.bounds = CGRect(origin: .zero, size: frame.size)
            var place = CATransform3DMakeTranslation(frame.minX, frame.minY + (flipsContents ? frame.height : 0), 0)
            if flipsContents { place = CATransform3DScale(place, 1, -1, 1) }
            made.layer.transform = CATransform3DConcat(place, transform.caTransform)
            if made.picture !== picture { made.layer.contents = picture.surface }
        }
        let strength = Float(min(model.shading, 1))
        if made.layer.opacity != strength { made.layer.opacity = strength }
        objectShading = (made.layer, picture, transform)
        // Setting the layer's own sublayers, or wrapping them in copies for
        // motion blur, leaves this one out or takes it along.
        if made.layer.superlayer !== container { container.addSublayer(made.layer) }
    }

    private func clearText() {
        for l in textLayers { l.removeFromSuperlayer() }
        textLayers = []
        textKeys = [nil, nil]
        textImages = [nil, nil]
        clearUnits()
    }

    private func clearUnits() {
        for u in unitLayers { u.holder.removeFromSuperlayer() }
        unitLayers = []
        unitImages = [:]
    }

    /// Each letter, word or line drawn on its own, moved as the text preset
    /// has it. Its picture is the text drawn over just its box, so it lines
    /// up with the rest exactly as the whole text would.
    private func updateUnits(_ text: ResolvedText, size: Size2) {
        let width = text.sizing == .fixedWidth ? size.width : nil
        let key = TextImage.Key(text: text.text, style: text.style, color: text.color, width: width, scale: textScale,
                                showsFill: text.showsFill, stroke: text.stroke)
        if unitImages.keys.first.map({ $0.text != key }) ?? false { unitImages = [:] }
        while unitLayers.count > text.units.count { unitLayers.removeLast().holder.removeFromSuperlayer() }
        while unitLayers.count < text.units.count {
            let made = TextUnitLayer(scale: scale)
            host.addSublayer(made.holder)
            unitLayers.append(made)
        }
        for (layer, unit) in zip(unitLayers, text.units) {
            let imageKey = UnitImageKey(text: key, location: unit.range.location, length: unit.range.length)
            let image = unitImages[imageKey] ?? {
                let made = TextImage(key, unit: (unit.box, unit.range), asSurface: textAsSurfaces)
                unitImages[imageKey] = made
                return made
            }()
            layer.update(unit, image: image, flips: flipsContents)
        }
    }

    /// Draws the layer as motion blur has it: all it draws, wrapped in copies
    /// while it blurs, and unwrapped again once it stops, so a layer that has
    /// blurred draws exactly as one that never did. The copies draw as one
    /// picture, so a blend mode inside a group blends only within it while
    /// it smears.
    private func updateMotion(_ motion: MotionSpread, size: Size2) {
        guard case .spread = motion else {
            guard let copies = motionCopies else { return }
            container.sublayers = copies.body.sublayers
            motionCopies = nil
            return
        }
        if motionCopies == nil {
            let made = MotionCopies()
            made.body.sublayers = container.sublayers
            container.sublayers = [made.copies]
            motionCopies = made
        }
        motionCopies?.apply(motion, size: size.cg, scale: scale * motionZoom)
    }

    /// The back of a curling page, made again only when its colour, size
    /// or outline change.
    private func back(of layer: ResolvedLayer) -> CIImage {
        let color = PageCurlFilter.backColor(of: layer), size = layer.size.cg
        let outline = layer.look.map(area(of:))
        if let curlBack, curlBack.color == color, curlBack.size == size, curlBack.outline == outline { return curlBack.image }
        let image = PageCurlFilter.back(outline: outline, size: size, color: color, scale: max(scale, 2))
        curlBack = (color, size, outline, image)
        return image
    }

    /// Clips the layer to part of its box, with its content moved and
    /// zoomed behind the clip, as a Mask preset has it. The holders are made
    /// the first time and kept, open and still, once the reveal ends.
    private func updateReveal(_ reveal: Reveal, size: Size2) {
        guard reveal != .none || revealClip != nil else { return }
        if revealClip == nil {
            let clip = CALayer(), content = CALayer()
            for l in [clip, content] {
                l.anchorPoint = .zero
                l.actions = Self.noActions
            }
            content.sublayers = root.sublayers
            clip.addSublayer(content)
            root.sublayers = [clip]
            revealClip = clip
            revealContent = content
        }
        guard let revealClip, let revealContent else { return }
        RevealLayers.apply(reveal, size: size.cg, clip: revealClip, content: revealContent)
    }

    /// Draws the current text, and the previous one during a swap, each at
    /// its point in its transition. Each text keeps its own box, placed in
    /// the layer's by the alignment, so the old and new line up as they
    /// would in the design.
    private func updateText(_ text: ResolvedText, size: Size2) {
        if textLayers.isEmpty {
            textLayers = (0..<2).map { _ in
                let l = CALayer()
                l.actions = Self.noActions
                l.contentsScale = scale
                return l
            }
            host.sublayers = textLayers
        }
        guard text.units.isEmpty else {
            for l in textLayers { l.isHidden = true }
            updateUnits(text, size: size)
            return
        }
        if !unitLayers.isEmpty { clearUnits() }
        let width = text.sizing == .fixedWidth ? size.width : nil
        let swap = text.swap
        let texts = [swap?.previous, text.text]
        for (i, string) in texts.enumerated() {
            let layer = textLayers[i]
            // How far this text is through its transition, and which one.
            let progress: Double, transition: TextTransition, leaving: Bool
            if i == 0 {
                guard let swap, swap.outProgress < 1 else { layer.isHidden = true; continue }
                progress = swap.outProgress
                transition = swap.transitionOut
                leaving = true
            } else {
                if let swap, swap.inProgress <= 0 { layer.isHidden = true; continue }
                progress = swap?.inProgress ?? 1
                transition = swap?.transitionIn ?? .none
                leaving = false
            }
            guard let string else { layer.isHidden = true; continue }
            layer.isHidden = false
            let key = TextImage.Key(text: string, style: text.style, color: text.color, width: width, scale: textScale,
                                    showsFill: text.showsFill, stroke: text.stroke)
            if textKeys[i] != key {
                textKeys[i] = key
                textImages[i] = TextImage(key, asSurface: textAsSurfaces)
                layer.contents = textImages[i]?.contents
                layer.contentsScale = textScale
            }
            guard let image = textImages[i] else { continue }
            let x: Double
            switch text.alignment {
            case .left, .justified: x = 0
            case .center: x = (size.width - image.box.width) / 2
            case .right: x = size.width - image.box.width
            }
            layer.transform = CATransform3DIdentity
            let turn = flipsContents ? CATransform3DMakeScale(1, -1, 1) : CATransform3DIdentity
            layer.frame = CGRect(x: x - image.margin, y: -image.margin,
                                 width: image.box.width + image.margin * 2, height: image.box.height + image.margin * 2)
            // Leaving goes from nothing done (0) to gone (1); arriving from
            // not there (0) to settled (1). Both read as one amount, `shown`.
            let shown = leaving ? 1 - progress : progress
            let distance = text.fontSize
            var effect = CATransform3DIdentity
            switch transition {
            case .none:
                layer.opacity = 1
            case .fade:
                layer.opacity = Float(shown)
            case .slide:
                layer.opacity = Float(shown)
                // Up and away when leaving, up from below when arriving.
                let dy = leaving ? -distance * progress : distance * (1 - progress)
                effect = CATransform3DMakeTranslation(0, dy, 0)
            case .scale:
                layer.opacity = Float(shown)
                let s = 0.6 + 0.4 * shown
                effect = CATransform3DMakeScale(s, s, 1)
            }
            layer.transform = CATransform3DConcat(turn, effect)
        }
    }

    private func clearPaint() {
        for p in paintLayers { p.root.removeFromSuperlayer() }
        paintLayers = []
        signature = []
    }

    /// A group's holder sized to its box and clipped as it asks: to the box
    /// for a group, to its outline for a frame.
    private func updateClip(_ layer: ResolvedLayer) {
        children.frame = CGRect(origin: .zero, size: layer.size.cg)
        if layer.clipsContent, let frame = layer.frame {
            children.masksToBounds = false
            clipMask.frame = children.bounds
            clipMask.path = frame.path.cgPath
            if children.mask !== clipMask { children.mask = clipMask }
        } else {
            if children.mask != nil { children.mask = nil }
            children.masksToBounds = layer.clipsContent
        }
    }

    private func updateShape(_ shape: ResolvedShape, size: Size2, media: MediaProvider?) {
        let wanted = shape.fills.map { "fill-" + $0.kind } + shape.strokes.map { "stroke-" + $0.paint.kind + "-" + $0.alignment.rawValue }
        if wanted != signature {
            clearPaint()
            paintLayers = shape.fills.map { PaintLayers(paint: $0, stroke: nil, scale: scale, flipsContents: flipsContents) }
                + shape.strokes.map { PaintLayers(paint: $0.paint, stroke: $0, scale: scale, flipsContents: flipsContents) }
            // Put in place, with everything else the layer draws, by `arrange`.
            signature = wanted
            rebuilds += 1
        }
        let path = shape.path.cgPath
        let bounds = CGRect(origin: .zero, size: size.cg)
        for (i, fill) in shape.fills.enumerated() {
            paintLayers[i].update(paint: fill, stroke: nil, path: path, rule: shape.fillRule.ca, bounds: bounds, media: media)
            paintLayers[i].blend(i < shape.fillBlends.count ? shape.fillBlends[i] : .normal)
        }
        for (i, stroke) in shape.strokes.enumerated() {
            paintLayers[shape.fills.count + i].update(paint: stroke.paint, stroke: stroke, path: path, rule: shape.fillRule.ca,
                                                      bounds: bounds, media: media)
        }
    }
}

// MARK: - One fill or stroke

/// The layers that draw one fill or one stroke.
///
/// A solid fill is one shape layer. A gradient is a gradient layer masked by
/// the shape, and so is a picture: its holder, masked by the shape, carries
/// the picture where the fill places it, or for a tiled one, a row of
/// columns of it. A stroke sits inside a wrapper whose mask trims it to the inside
/// or outside of the path, which is how Core Animation, which only strokes
/// centred on the path, gets the other two alignments: the stroke is drawn at
/// twice the width and half of it is masked away.
/// Places a reveal's two holders: the clip, as big as the part of the box
/// that shows and clipping to itself, with its bounds in the layer's own
/// coordinates so what it holds needs no moving; and inside it the content,
/// moved and zoomed about the box's centre.
enum RevealLayers {
    static func apply(_ reveal: Reveal, size: CGSize, clip: CALayer, content: CALayer) {
        let b = reveal.box
        let open = reveal == .none ? CGRect(origin: .zero, size: size)
            : CGRect(x: b.x * size.width, y: b.y * size.height, width: b.width * size.width, height: b.height * size.height)
        clip.masksToBounds = reveal != .none
        clip.bounds = open
        clip.position = open.origin
        content.bounds = CGRect(origin: .zero, size: size)
        content.position = .zero
        let centre = Vec2(size.width / 2, size.height / 2)
        let moved = Affine.translation(Vec2(-centre.x, -centre.y)).then(.scale(Vec2(b.zoom, b.zoom)))
            .then(.translation(Vec2(centre.x + b.dx * size.width, centre.y + b.dy * size.height)))
        content.transform = reveal == .none ? CATransform3DIdentity : moved.caTransform
    }
}

/// Motion blur's copies, for the canvas: a replicator drawing its body
/// `count` times, each copy moved by `step` from the one before, in the
/// body's own space (the replicator turns about its origin, which is the
/// layer's). Each copy is drawn at a share of its strength and added to the
/// rest, so together they are the average of the moments across the
/// shutter, and the replicator draws them as one picture first, so they add
/// to one another and not to what is behind. Still, it is one copy at full
/// strength. Each share is rounded to a whole step of 255 before the copies
/// are added, which with many copies adds up (24 copies of an off-white of
/// 247 came to white), so exports draw each moment whole and average in
/// full precision instead (`OffscreenRenderer`, `MotionSpread.exact`).
///
/// The body is drawn once into a picture and the copies are made of that
/// picture (`shouldRasterize`): left to itself, the replicator drew every
/// layer inside the body again for every copy, so a blurring group of 500
/// layers was 4,000 layers a frame, 130 ms on the canvas where it drew in
/// 11 sharp. The picture is drawn at the layer's size on screen, held to
/// `maxPicture` pixels a side, a little soft only when zoomed far in on a
/// large group, which the blur smears anyway.
final class MotionCopies {
    let copies = CAReplicatorLayer()
    let body = CALayer()

    init() {
        for l in [copies, body] {
            l.anchorPoint = .zero
            l.position = .zero
            l.actions = Node.noActions
            l.allowsGroupOpacity = true
        }
        copies.addSublayer(body)
    }

    func apply(_ motion: MotionSpread, size: CGSize, scale: CGFloat) {
        let bounds = CGRect(origin: .zero, size: size)
        if copies.bounds != bounds {
            copies.bounds = bounds
            body.bounds = bounds
        }
        if case .spread(_, let step, let count) = motion, let add = Compositing.add() {
            copies.instanceCount = count
            copies.instanceTransform = step.caTransform
            body.opacity = 1 / Float(count)
            if body.compositingFilter == nil { body.compositingFilter = add }
            let side = max(size.width, size.height, 1)
            let pictureScale = max(1, min(scale, Self.maxPicture / side))
            // Shown far bigger than its picture can hold (a large group zoomed
            // hundreds of times, only a sliver of it on screen), the picture
            // would be enlarged into blobs: the copies are drawn from the
            // layers instead, each sharp at its own scale, which costs more
            // but only while such a layer blurs.
            if scale <= pictureScale * Self.coarsest {
                if body.rasterizationScale != pictureScale { body.rasterizationScale = pictureScale }
                if !body.shouldRasterize { body.shouldRasterize = true }
            } else if body.shouldRasterize {
                body.shouldRasterize = false
            }
            // Just under full, so the copies are drawn together, apart,
            // before they are laid over the rest: a group only forms when
            // it fades.
            copies.opacity = Self.grouped
        } else if copies.instanceCount != 1 || body.compositingFilter != nil {
            copies.instanceCount = 1
            copies.instanceTransform = CATransform3DIdentity
            body.opacity = 1
            body.compositingFilter = nil
            body.shouldRasterize = false
            copies.opacity = 1
        }
    }

    /// The most pixels a side the body's picture is drawn at.
    static let maxPicture: CGFloat = 4096

    /// How many times the body's picture may be enlarged on screen before
    /// the copies are drawn from the layers themselves instead: enough that
    /// zooming the canvas in on a blurring group keeps the quick picture,
    /// which the blur smears anyway, far short of a deep zoom's hundreds.
    static let coarsest: CGFloat = 8

    /// Fades by a thousandth, which no pixel shows.
    static let grouped: Float = 0.999
}

/// Which picture a letter, word or line is drawn from.
private struct UnitImageKey: Hashable {
    let text: TextImage.Key
    let location: Int
    let length: Int
}

/// One letter, word or line of a text moved by a text preset: a holder
/// placed by its transform, fading and blurring as a whole, and inside it a
/// reveal and the picture.
private final class TextUnitLayer {
    let holder = CALayer()
    /// Each letter blurs by its own motion.
    private let motion = MotionCopies()
    private let clip = CALayer()
    private let content = CALayer()
    private let picture = CALayer()
    /// The Colour Roll colour the picture is mixed towards, at its strength.
    private var tint: RGBA?
    private var blur = 0.0

    init(scale: CGFloat) {
        for l in [holder, clip, content, picture] {
            l.anchorPoint = .zero
            l.actions = Node.noActions
        }
        picture.contentsScale = scale
        holder.allowsGroupOpacity = true
        holder.addSublayer(motion.copies)
        motion.body.addSublayer(clip)
        clip.addSublayer(content)
        content.addSublayer(picture)
    }

    func update(_ unit: ResolvedTextUnit, image: TextImage, flips: Bool) {
        let size = CGSize(width: unit.box.width, height: unit.box.height)
        holder.bounds = CGRect(origin: .zero, size: size)
        holder.position = .zero
        holder.transform = (unit.motion.placed ?? unit.transform).caTransform
        motion.apply(unit.motion, size: size, scale: image.scale)
        holder.opacity = Float(unit.opacity)
        if unit.blur != blur {
            blur = unit.blur
            holder.filters = unit.blur > 0 ? [Blur.filter(amount: unit.blur)] : nil
        }
        RevealLayers.apply(unit.reveal, size: size, clip: clip, content: content)
        if (picture.contents as AnyObject?) !== image.contents {
            picture.contents = image.contents
            picture.contentsScale = image.scale
        }
        // The picture covers the box and a margin all round it.
        picture.transform = CATransform3DIdentity
        picture.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        picture.frame = CGRect(x: image.origin.x - unit.box.minX, y: image.origin.y - unit.box.minY,
                               width: image.box.width, height: image.box.height)
        picture.transform = flips ? CATransform3DMakeScale(1, -1, 1) : CATransform3DIdentity
        updateTint(unit.tint)
    }

    /// Mixes the picture's colours towards a Colour Roll's by its strength,
    /// keeping their coverage, so soft edges stay as soft as the text's own.
    private func updateTint(_ color: RGBA?) {
        guard color != tint else { return }
        tint = color
        picture.filters = color.map { [TextTint.filter($0)] }
    }
}

private final class PaintLayers {
    let root = CALayer()
    private let shape = CAShapeLayer()
    private var gradient: CAGradientLayer?
    private let alignmentMask = CAShapeLayer()
    /// A picture fill: the holder masked by the shape, the picture, and for
    /// a tiled one, the replicators that repeat it across and down.
    private var holder: CALayer?
    private var picture: CALayer?

    /// Whether its picture was still being read when it was last asked
    /// for, so the layer is to ask again.
    private(set) var awaitsPicture = false

    func letGoOfPicture() { picture?.contents = nil }

    /// An open line's heads, inside `shape` so they take its paint: the
    /// first stroked, the second filled. Made when a stroke first has one.
    private var heads: (lines: CAShapeLayer, fills: CAShapeLayer)?

    private func showHeads(_ stroke: ResolvedStroke, ink: CGColor) {
        guard stroke.headLines != nil || stroke.headFills != nil || heads != nil else { return }
        if heads == nil {
            let made = (lines: CAShapeLayer(), fills: CAShapeLayer())
            for l in [made.lines, made.fills] {
                l.anchorPoint = .zero
                l.actions = Node.noActions
                l.contentsScale = shape.contentsScale
                shape.addSublayer(l)
            }
            made.lines.fillColor = nil
            made.fills.strokeColor = nil
            heads = made
        }
        guard let heads else { return }
        heads.lines.path = stroke.headLines?.cgPath
        heads.lines.strokeColor = ink
        heads.lines.lineWidth = stroke.width
        heads.lines.lineCap = stroke.cap.ca
        heads.lines.lineJoin = stroke.join.ca
        heads.fills.path = stroke.headFills?.cgPath
        heads.fills.fillColor = ink
    }

    /// A diamond gradient's four quarters, inside `gradient`.
    private var diamond: [CAGradientLayer] = []
    private var across: CAReplicatorLayer?
    private var down: CAReplicatorLayer?
    private let flipsContents: Bool
    private var blend = BlendMode.normal

    /// A fill's own blend mode: with the fills under it, and with what is
    /// behind the layer while the layer is not gathered into one picture.
    func blend(_ mode: BlendMode) {
        if mode == blend { return }
        blend = mode
        root.compositingFilter = Blending.filter(for: mode)
    }

    /// The most tiles drawn along either side, so a tiny tile cannot ask for
    /// millions of copies.
    private static let maxTiles = 256

    init(paint: ResolvedPaint, stroke: ResolvedStroke?, scale: CGFloat, flipsContents: Bool) {
        self.flipsContents = flipsContents
        for layer in [root, shape, alignmentMask] {
            layer.anchorPoint = .zero
            layer.actions = Node.noActions
        }
        if paint.kind == "solid" {
            root.addSublayer(shape)
        } else if case .image(let image) = paint {
            let h = CALayer(), p = CALayer()
            for l in [h, p] { l.actions = Node.noActions }
            h.anchorPoint = .zero
            p.contentsGravity = .resize
            h.mask = shape
            if image.tiles {
                let x = CAReplicatorLayer(), y = CAReplicatorLayer()
                for l in [x, y] {
                    l.anchorPoint = .zero
                    l.actions = Node.noActions
                }
                y.addSublayer(p)
                x.addSublayer(y)
                h.addSublayer(x)
                across = x
                down = y
            } else {
                h.addSublayer(p)
            }
            root.addSublayer(h)
            holder = h
            picture = p
        } else {
            let g = CAGradientLayer()
            g.anchorPoint = .zero
            g.actions = Node.noActions
            g.mask = shape
            root.addSublayer(g)
            gradient = g
        }
        if let stroke, stroke.alignment != .center {
            alignmentMask.fillColor = CGColor(gray: 0, alpha: 1)
            root.mask = alignmentMask
        }
        setContentsScale(scale)
    }

    func setContentsScale(_ scale: CGFloat) {
        for layer in [root, shape, alignmentMask] { layer.contentsScale = scale }
        heads?.lines.contentsScale = scale
        heads?.fills.contentsScale = scale
        gradient?.contentsScale = scale
    }

    func update(paint: ResolvedPaint, stroke: ResolvedStroke?, path: CGPath, rule: CAShapeLayerFillRule,
                bounds: CGRect, media: MediaProvider?) {
        root.frame = bounds
        shape.frame = bounds
        shape.path = path
        shape.fillRule = rule
        awaitsPicture = false

        if case .image(let image) = paint {
            updatePicture(image, bounds: bounds, media: media)
            return
        }

        // The shape is either the visible paint (solid) or the gradient's mask,
        // in which case only its coverage matters and it is drawn in black.
        let ink: CGColor
        if case .solid(let color) = paint { ink = color.cgColor } else { ink = CGColor(gray: 0, alpha: 1) }

        if let band = stroke?.band {
            // Uneven sides: the border's own area, filled.
            shape.path = band.cgPath
            shape.fillRule = .evenOdd
            shape.fillColor = ink
            shape.strokeColor = nil
        } else if let stroke {
            showHeads(stroke, ink: ink)
            let doubled = stroke.alignment != .center
            shape.fillColor = nil
            shape.strokeColor = ink
            shape.lineWidth = stroke.width * (doubled ? 2 : 1)
            shape.lineCap = stroke.cap.ca
            shape.lineJoin = stroke.join.ca
            if let drawn = stroke.drawnPath {
                // Trimmed: the stretches, already cut into their dashes.
                shape.path = drawn
                shape.lineDashPattern = nil
            } else {
                shape.lineDashPattern = stroke.dashPattern.isEmpty ? nil : stroke.dashPattern.map { NSNumber(value: $0) }
                shape.lineDashPhase = stroke.dashOffset
            }
            if doubled {
                alignmentMask.frame = bounds
                if stroke.alignment == .inside {
                    alignmentMask.fillRule = rule
                    alignmentMask.path = path
                } else {
                    // Everything except the shape: a rectangle well beyond the
                    // stroke, with the shape cut out of it.
                    let outside = CGMutablePath()
                    let reach = stroke.width * 4 + 8
                    outside.addRect(path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach))
                    outside.addPath(path)
                    alignmentMask.fillRule = .evenOdd
                    alignmentMask.path = outside
                }
            }
        } else {
            shape.fillColor = ink
            shape.strokeColor = nil
        }

        guard let gradient else { return }
        // A gradient's box is the layer's box, or the stroke's reach for a
        // stroke, so a stroke's gradient does not stop at the layer's edge.
        let reach = stroke.map { $0.width * 2 } ?? 0
        let box = bounds.insetBy(dx: -reach, dy: -reach)
        // Only a turned oval moves these off level (see `placeTurned`);
        // set only when it did, as setting it at all costs a redraw.
        if !CATransform3DIsIdentity(gradient.transform) { gradient.transform = CATransform3DIdentity }
        if !CATransform3DIsIdentity(shape.transform) { shape.transform = CATransform3DIdentity }
        gradient.frame = box
        shape.frame = CGRect(x: -box.minX, y: -box.minY, width: bounds.width, height: bounds.height)
        func unit(_ p: Vec2) -> CGPoint {
            CGPoint(x: box.width > 0 ? (p.x - box.minX) / box.width : 0.5,
                    y: box.height > 0 ? (p.y - box.minY) / box.height : 0.5)
        }
        switch paint {
        case .linear(let stops, let start, let end):
            gradient.type = .axial
            gradient.colors = stops.map(\.color.cgColor)
            gradient.locations = stops.map { NSNumber(value: $0.position) }
            gradient.startPoint = unit(start)
            gradient.endPoint = unit(end)
        case .radial(let stops, let center, let edge, let aspect):
            gradient.type = .radial
            gradient.colors = stops.map(\.color.cgColor)
            gradient.locations = stops.map { NSNumber(value: $0.position) }
            let dx = edge.x - center.x, dy = edge.y - center.y
            let radius = hypot(dx, dy)
            // Core Animation draws a level oval, its reach each way the end
            // point's distance from the start: a circle, or an oval whose
            // line runs level or upright, is drawn so.
            let reach: Vec2?
            if aspect == 1 || radius == 0 { reach = Vec2(radius, radius) }
            else if abs(dy) <= radius * 1e-6 { reach = Vec2(radius, radius * aspect) }
            else if abs(dx) <= radius * 1e-6 { reach = Vec2(radius * aspect, radius) }
            else { reach = nil }
            if let reach {
                gradient.startPoint = unit(center)
                gradient.endPoint = unit(Vec2(center.x + reach.x, center.y + reach.y))
            } else {
                placeTurned(gradient, center: center, radius: radius, angle: atan2(dy, dx), aspect: aspect, covering: box)
            }
        case .angular(let stops, let center, let toward):
            gradient.type = .conic
            gradient.colors = stops.map(\.color.cgColor)
            gradient.locations = stops.map { NSNumber(value: $0.position) }
            gradient.startPoint = unit(center)
            gradient.endPoint = unit(toward)
        case .diamond(let stops, let center, let edge, let aspect):
            // Four straight gradients, one a quarter, in a space where the
            // diamond is square on: along x plus y each grows evenly.
            let dx = edge.x - center.x, dy = edge.y - center.y
            let radius = max(hypot(dx, dy), 1e-6)
            gradient.colors = nil
            placeTurned(gradient, center: center, radius: radius, angle: atan2(dy, dx), aspect: aspect, covering: box)
            if diamond.isEmpty {
                diamond = (0..<4).map { _ in
                    let part = CAGradientLayer()
                    part.anchorPoint = .zero
                    part.actions = Node.noActions
                    part.type = .axial
                    gradient.addSublayer(part)
                    return part
                }
            }
            let size = gradient.bounds.size
            let middle = CGPoint(x: gradient.startPoint.x * size.width, y: gradient.startPoint.y * size.height)
            for (i, part) in diamond.enumerated() {
                let right = i % 2 == 0, lower = i < 2
                let frame = CGRect(x: right ? middle.x : 0, y: lower ? middle.y : 0,
                                   width: max(right ? size.width - middle.x : middle.x, 0),
                                   height: max(lower ? size.height - middle.y : middle.y, 0))
                part.isHidden = frame.width <= 0 || frame.height <= 0
                guard !part.isHidden else { continue }
                part.frame = frame
                part.contentsScale = gradient.contentsScale
                part.colors = stops.map(\.color.cgColor)
                part.locations = stops.map { NSNumber(value: $0.position) }
                // From the corner at the diamond's middle, half the reach
                // along each side: the stops then count x plus y.
                let from = CGPoint(x: right ? 0 : 1, y: lower ? 0 : 1)
                part.startPoint = from
                part.endPoint = CGPoint(x: from.x + (right ? 1 : -1) * radius / 2 / frame.width,
                                        y: from.y + (lower ? 1 : -1) * radius / 2 / frame.height)
            }
        case .solid, .image:
            break
        }
    }
}

extension PaintLayers {
    /// A radial gradient whose oval is turned, which Core Animation cannot
    /// draw: the gradient layer is laid out in a space where the oval is a
    /// circle of `radius` and turned and squashed into the layer's pixels
    /// (its transform), large enough to cover `box` there; the shape that
    /// masks it is carried back through the inverse, so the outline stays put.
    fileprivate func placeTurned(_ gradient: CAGradientLayer, center: Vec2, radius: Double, angle: Double, aspect: Double,
                                 covering box: CGRect) {
        // Squash across, then turn: from the circle's space into pixels.
        let squash = CGAffineTransform(rotationAngle: angle).scaledBy(x: 1, y: aspect)
        let unsquash = squash.inverted()
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            .map { CGPoint(x: $0.x - center.x, y: $0.y - center.y).applying(unsquash) }
        let minX = corners.map(\.x).min()!, maxX = corners.map(\.x).max()!
        let minY = corners.map(\.y).min()!, maxY = corners.map(\.y).max()!
        let width = max(maxX - minX, 1), height = max(maxY - minY, 1)
        // The centre in the circle's space, from the corner of its bounds.
        let middle = CGPoint(x: -minX, y: -minY)
        let placed = middle.applying(squash)
        let origin = CGPoint(x: center.x - placed.x, y: center.y - placed.y)
        gradient.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        gradient.position = origin
        gradient.setAffineTransform(squash)
        gradient.startPoint = CGPoint(x: middle.x / width, y: middle.y / height)
        gradient.endPoint = CGPoint(x: (middle.x + radius) / width, y: (middle.y + radius) / height)
        // The shape's pixels into the gradient's space: back through the
        // squash, from where the gradient now sits.
        let shift = origin.applying(unsquash)
        shape.position = .zero
        shape.setAffineTransform(CGAffineTransform(a: unsquash.a, b: unsquash.b, c: unsquash.c, d: unsquash.d,
                                                   tx: -shift.x, ty: -shift.y))
    }

    /// The picture where its fill places it, turned and (off screen) turned
    /// over, inside the shape. A missing file shows grey, so the shape can
    /// still be seen and picked.
    private func updatePicture(_ image: ResolvedImage, bounds: CGRect, media: MediaProvider?) {
        guard let holder, let picture else { return }
        holder.frame = bounds
        shape.fillColor = CGColor(gray: 0, alpha: 1)
        shape.strokeColor = nil
        holder.opacity = Float(image.opacity)
        // An adjusted picture is worked out from the pixels; any other is
        // shown as the media hands it over, which may be a surface.
        let shown: AnyObject?
        if let adjust = image.adjust {
            shown = media?.image(image.mediaID).map { PictureAdjust.image($0, adjust) }
        } else {
            shown = media?.contents(image.mediaID)
        }
        if (picture.contents as AnyObject?) !== shown { picture.contents = shown }
        // One still being read shows nothing until it comes.
        let missing = shown == nil && media?.isBeingRead(image.mediaID) != true
        awaitsPicture = shown == nil && !missing
        holder.backgroundColor = missing ? CGColor(gray: 0.5, alpha: 1) : nil

        let frame = image.frame
        let upright = image.turns % 2 == 1 ? CGSize(width: frame.height, height: frame.width)
                                           : CGSize(width: frame.width, height: frame.height)
        picture.transform = CATransform3DIdentity
        picture.bounds = CGRect(origin: .zero, size: upright)
        picture.position = CGPoint(x: frame.center.x, y: frame.center.y)
        let turn = Affine.rotation(degrees: Double(image.turns) * 90 + image.angle).caTransform
        picture.transform = flipsContents ? CATransform3DConcat(CATransform3DMakeScale(1, -1, 1), turn) : turn

        guard let across, let down, frame.width > 0, frame.height > 0 else { return }
        across.frame = bounds
        down.frame = bounds
        func count(_ length: Double, _ tile: Double) -> Int { min(max(Int(saturating: (length / tile).rounded(.up)), 1), Self.maxTiles) }
        across.instanceCount = count(bounds.width, frame.width)
        down.instanceCount = count(bounds.height, frame.height)
        across.instanceTransform = CATransform3DMakeTranslation(frame.width, 0, 0)
        down.instanceTransform = CATransform3DMakeTranslation(0, frame.height, 0)
    }
}

// MARK: - Shadows

/// One drop shadow of a shape or frame: a layer drawing nothing but its
/// shadow, cast from the outline, with the outline itself cut out, so it
/// never shows through a see-through fill, as in Figma.
private final class ShadowLayer {
    let layer = CALayer()
    private let knockout = CAShapeLayer()

    init(scale: CGFloat) {
        for l in [layer, knockout] {
            l.anchorPoint = .zero
            l.actions = Node.noActions
            l.contentsScale = scale
        }
        knockout.fillRule = .evenOdd
        knockout.fillColor = CGColor(gray: 0, alpha: 1)
        layer.mask = knockout
    }

    private var drawn: (ResolvedShadow, CGPath, Double, CGRect)?

    func update(_ shadow: ResolvedShadow, outline: CGPath, strength: Double, bounds: CGRect) {
        // A layer that only moves keeps its shadow as it is.
        if let d = drawn, d.0 == shadow, d.1 === outline, d.2 == strength, d.3 == bounds { return }
        drawn = (shadow, outline, strength, bounds)
        layer.frame = bounds
        layer.shadowPath = Shadows.spread(outline, by: shadow.spread)
        layer.shadowColor = shadow.color.cgColor
        layer.shadowOffset = CGSize(width: shadow.offset.x, height: shadow.offset.y)
        layer.shadowRadius = shadow.blur / 2
        layer.shadowOpacity = Float(shadow.opacity * min(max(strength, 0), 1))
        knockout.frame = CGRect(origin: .zero, size: bounds.size)
        let cover = CGMutablePath()
        cover.addRect(Shadows.reach(of: outline, shadow))
        cover.addPath(outline)
        knockout.path = cover
    }
}

/// One inner shadow: inside the outline, a sheet with the outline (shrunk
/// by any spread) cut out of it, casting its shadow inward.
private final class InnerShadowLayer {
    let holder = CALayer()
    private let clip = CAShapeLayer()
    private let caster = CAShapeLayer()

    init(scale: CGFloat) {
        for l in [holder, clip, caster] {
            l.anchorPoint = .zero
            l.actions = Node.noActions
            l.contentsScale = scale
        }
        clip.fillColor = CGColor(gray: 0, alpha: 1)
        holder.mask = clip
        caster.fillRule = .evenOdd
        holder.addSublayer(caster)
    }

    /// What it was last drawn from, so an unchanged shadow is not cut out
    /// again (a spread is a boolean operation on the path).
    private var drawn: (shadow: ResolvedShadow, path: CGPath, strength: Double, bounds: CGRect)?

    func update(_ shadow: ResolvedShadow, path: CGPath, strength: Double, bounds: CGRect) {
        if let drawn, drawn.shadow == shadow, drawn.strength == strength, drawn.bounds == bounds, drawn.path == path { return }
        drawn = (shadow, path, strength, bounds)
        holder.frame = bounds
        clip.frame = holder.bounds
        clip.path = path
        caster.frame = holder.bounds
        // The colour's own alpha and the opacity go on the holder, so the
        // band a spread leaves and the shadow match.
        holder.opacity = Float(shadow.color.a * shadow.opacity * min(max(strength, 0), 1))
        var solid = shadow.color
        solid.a = 1
        let hole = Shadows.spread(path, by: -shadow.spread)
        let sheet = CGMutablePath()
        sheet.addRect(Shadows.reach(of: path, shadow))
        sheet.addPath(hole)
        caster.path = sheet
        caster.fillColor = solid.cgColor
        caster.shadowColor = solid.cgColor
        caster.shadowOpacity = 1
        caster.shadowOffset = CGSize(width: shadow.offset.x, height: shadow.offset.y)
        caster.shadowRadius = shadow.blur / 2
    }
}

private enum Shadows {
    /// An outline grown by `spread`, or shrunk for a negative one.
    static func spread(_ path: CGPath, by spread: Double) -> CGPath {
        guard spread != 0 else { return path }
        let band = path.copy(strokingWithWidth: abs(spread) * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return spread > 0 ? path.union(band) : path.subtracting(band)
    }

    /// Well past everywhere a shadow of the outline can reach.
    static func reach(of path: CGPath, _ shadow: ResolvedShadow) -> CGRect {
        let far = abs(shadow.offset.x) + abs(shadow.offset.y) + shadow.blur * 2 + abs(shadow.spread) + 16
        return path.boundingBoxOfPath.insetBy(dx: -far, dy: -far)
    }
}

/// Figma's blend modes as Core Animation compositing filters: its own
/// private ones where it has them, looked up by name as the blur is, and
/// otherwise Core Image's.
enum Blending {
    /// For a luminance mask: what is drawn becomes coverage by how bright
    /// it is (black and clear hide, white shows), as Figma's.
    static func luminanceToAlpha() -> Any? {
        PrivateFilter.make("luminanceToAlpha") ?? CIFilter(name: "CIMaskToAlpha")
    }

    static func filter(for mode: BlendMode) -> Any? {
        guard mode != .normal else { return nil }
        if let name = coreAnimationName(mode), let made = PrivateFilter.make(name) { return made }
        return CIFilter(name: coreImageName(mode))
    }

    static func coreAnimationName(_ mode: BlendMode) -> String? {
        switch mode {
        case .normal: return nil
        case .darken: return "darkenBlendMode"
        case .multiply: return "multiplyBlendMode"
        case .linearBurn: return "plusD"
        case .colorBurn: return "colorBurnBlendMode"
        case .lighten: return "lightenBlendMode"
        case .screen: return "screenBlendMode"
        case .linearDodge: return "plusL"
        case .colorDodge: return "colorDodgeBlendMode"
        case .overlay: return "overlayBlendMode"
        case .softLight: return "softLightBlendMode"
        case .hardLight: return "hardLightBlendMode"
        case .difference: return "differenceBlendMode"
        case .exclusion: return "exclusionBlendMode"
        case .hue: return "hueBlendMode"
        case .saturation: return "saturationBlendMode"
        case .color: return "colorBlendMode"
        case .luminosity: return "luminosityBlendMode"
        }
    }

    static func coreImageName(_ mode: BlendMode) -> String {
        switch mode {
        case .normal: return "CISourceOverCompositing"
        case .darken: return "CIDarkenBlendMode"
        case .multiply: return "CIMultiplyBlendMode"
        case .linearBurn: return "CILinearBurnBlendMode"
        case .colorBurn: return "CIColorBurnBlendMode"
        case .lighten: return "CILightenBlendMode"
        case .screen: return "CIScreenBlendMode"
        case .linearDodge: return "CILinearDodgeBlendMode"
        case .colorDodge: return "CIColorDodgeBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softLight: return "CISoftLightBlendMode"
        case .hardLight: return "CIHardLightBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        case .exclusion: return "CIExclusionBlendMode"
        case .hue: return "CIHueBlendMode"
        case .saturation: return "CISaturationBlendMode"
        case .color: return "CIColorBlendMode"
        case .luminosity: return "CILuminosityBlendMode"
        }
    }
}

// MARK: - Conversions

extension ResolvedShape {
    /// What the shape covers as a path that is inside by winding round:
    /// an even-odd path, holes and all, turned into one that needs no
    /// rule, for cutting and joining with others.
    var area: CGPath {
        let cg = path.cgPath
        return fillRule == .evenOdd ? cg.normalized(using: .evenOdd) : cg
    }
}

extension FillRule {
    var ca: CAShapeLayerFillRule { self == .evenOdd ? .evenOdd : .nonZero }
    public var cg: CGPathFillRule { self == .evenOdd ? .evenOdd : .winding }
}

extension ResolvedPaint {
    var isImage: Bool {
        if case .image = self { return true }
        return false
    }

    var kind: String {
        switch self {
        case .solid: return "solid"
        case .linear: return "linear"
        case .radial: return "radial"
        case .angular: return "angular"
        case .diamond: return "diamond"
        case .image(let image): return image.tiles ? "tiles" : "image"
        }
    }
}

extension Projective {
    /// The same transform as a Core Animation matrix, on the flat plane the
    /// layer is drawn in: the perspective row becomes its fourth column.
    public var caTransform: CATransform3D {
        var m = CATransform3DIdentity
        m.m11 = a
        m.m12 = b
        m.m14 = px
        m.m21 = c
        m.m22 = d
        m.m24 = py
        m.m41 = tx
        m.m42 = ty
        m.m44 = w
        return m
    }
}

extension Affine {
    /// The same transform as a Core Animation matrix. Core Animation multiplies
    /// row vectors, so `a`, `c`, `tx` produce x and `b`, `d`, `ty` produce y,
    /// matching `Affine.apply`.
    public var caTransform: CATransform3D {
        var m = CATransform3DIdentity
        m.m11 = a
        m.m12 = b
        m.m21 = c
        m.m22 = d
        m.m41 = tx
        m.m42 = ty
        return m
    }
}

extension LineCap {
    var ca: CAShapeLayerLineCap {
        switch self {
        case .butt: return .butt
        case .round: return .round
        case .square: return .square
        }
    }
}

extension LineCap {
    var cg: CGLineCap {
        switch self {
        case .butt: return .butt
        case .round: return .round
        case .square: return .square
        }
    }
}

extension LineJoin {
    var cg: CGLineJoin {
        switch self {
        case .miter: return .miter
        case .round: return .round
        case .bevel: return .bevel
        }
    }

    var ca: CAShapeLayerLineJoin {
        switch self {
        case .miter: return .miter
        case .round: return .round
        case .bevel: return .bevel
        }
    }
}
