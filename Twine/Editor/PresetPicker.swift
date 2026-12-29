import SwiftUI
import MotionModel
import MotionEditing
import MotionEvaluation
import MotionRendering
import CoreImage
import Theme

/// Every preset the selection can take, in headed groups, each on a tile
/// that plays it, so what you pick is what you saw. A pair (Fade In and
/// Fade Out) is one tile playing both; it goes on as In and turns to Out in
/// its settings.
struct PresetPicker: View {
    let presets: [Preset]
    /// Picking puts the preset in the selected bars' place rather than adding it.
    var swapping = false
    let pick: (Preset) -> Void
    let close: () -> Void

    private let columns = [GridItem(.flexible(), spacing: Theme.space8), GridItem(.flexible(), spacing: Theme.space8)]

    @State private var search = ""
    @FocusState private var searching: Bool

    /// The presets whose name, other way's name (Fade Out for Fade) or group
    /// holds what is typed, every one while nothing is.
    private var matching: [Preset] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return presets }
        return presets.filter { preset in
            [preset.name, Presets.name(of: preset.kind), preset.kind.reversed.map(Presets.name(of:)) ?? "", preset.group.title]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// With text or a 3D object selected, its own group comes first.
    private var groups: [PresetGroup] {
        let own = [PresetGroup.text, .object].filter { g in presets.contains { $0.group == g } }
        return own + PresetGroup.allCases.filter { !own.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderRow(title: "Presets") {
                IconButton(icon: .close, help: "Back") { close() }
            }
            VStack(alignment: .leading, spacing: Theme.panelPad) {
                TextField("Search", text: $search)
                    .textFieldStyle(.plain)
                    .font(ThemeFont.label)
                    .focused($searching)
                    .padding(.horizontal, Theme.space8)
                    .frame(height: Theme.control)
                    .fieldGround()
                    .focusRing(searching)
                    // Return takes the first match, as the first tile shown.
                    .onSubmit {
                        if let first = groups.lazy.compactMap({ g in matching.first { $0.group == g } }).first {
                            pick(first)
                            UnitField.leaveField()
                        }
                    }
                    .onExitCommand {
                        close()
                        UnitField.leaveField()
                    }
                    .onAppear { searching = true }
                if matching.isEmpty {
                    Text("No presets")
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkTertiary)
                }
                ForEach(groups, id: \.self) { group in
                    let shown = matching.filter { $0.group == group }
                    if !shown.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.space8) {
                            Text(group.title)
                                .font(ThemeFont.labelStrong)
                                .foregroundStyle(Theme.inkPrimary)
                            LazyVGrid(columns: columns, spacing: Theme.space10) {
                                ForEach(shown) { preset in
                                    PresetTile(preset: preset, swapping: swapping) { pick(preset) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.panelPad)
            .padding(.bottom, Theme.panelPad)
        }
    }
}

private struct PresetTile: View {
    let preset: Preset
    var swapping = false
    let pick: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            VStack(spacing: Theme.space6) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { PresetThumbnail(preset: preset) }
                    .background(hovering ? Theme.fillHighlightStrong : Theme.fillHighlight)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusWell))
                Text(preset.name)
                    .font(ThemeFont.caption)
                    .foregroundStyle(hovering ? Theme.inkPrimary : Theme.inkSecondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A preset playing on a stand-in, over and over. The motion is the real
/// one, worked out by the same rules that play it on the canvas, so the
/// tile can never show something the preset does not do. A text preset
/// plays on a row of small squares standing for its letters.
struct PresetThumbnail: View {
    let preset: Preset

    var body: some View {
        let preview = PresetPreview.of(preset)
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: preview.period)
            let state = preview.state(at: t)
            let letters = preview.letters(at: t)
            Canvas { context, size in
                if preview.isSound {
                    Self.drawSound(state, in: &context, size: size)
                } else if let letters {
                    let k = size.width / PresetPreview.scene
                    for (i, letter) in letters.enumerated() {
                        var c = context
                        c.translateBy(x: PresetPreview.letterCentre(i) * k, y: PresetPreview.scene / 2 * k)
                        Self.drawShape(letter, side: PresetPreview.letter, in: &c, scale: k, tints: true)
                    }
                } else {
                    var c = context
                    let k = size.width / PresetPreview.scene
                    c.translateBy(x: state.position.x * k, y: state.position.y * k)
                    Self.drawShape(state, side: PresetPreview.side, in: &c, scale: k)
                }
            }
        }
    }

    /// A rounded square of `side` at the context's origin, as `state` has
    /// it: faded, blurred, turned, scaled, tilted (drawn as the narrowing a
    /// turn in depth gives) and clipped by any reveal. A letter `tints` with
    /// a Colour Roll's colour over it.
    private static func drawShape(_ state: LayerState, side: Double, in context: inout GraphicsContext, scale k: Double,
                                  tints: Bool = false) {
        guard state.isShown, state.opacity > 0.001, !state.reveal.showsNothing,
              abs(state.scale.x) > 0.0001, abs(state.scale.y) > 0.0001 else { return }
        context.opacity = state.opacity
        if let turn = state.turn.turn {
            drawObject(turn, in: context, scale: k)
            return
        }
        // Blur is stored as Figma has it, twice the spread.
        if state.layerBlur > 0 { context.addFilter(.blur(radius: state.layerBlur / 2 * k)) }
        // A page curl is Core Image's, as on the canvas, on a picture of the square.
        if case .curled(let curl) = state.curl {
            let w = side * k
            guard let picture = PresetPreview.curled(curl, side: w) else { return }
            context.draw(Image(decorative: picture, scale: PresetPreview.curlScale),
                         in: CGRect(x: -w / 2, y: -w / 2, width: w, height: w))
            return
        }
        // Bent or moved in depth, it is drawn point by point as the canvas
        // sees it, from its own tilt's depth.
        if state.z != 0 || state.bend != .zero {
            let place = Camera3D.ownPoints(position: .zero, z: state.z, anchor: Vec2(side / 2, side / 2), scale: state.scale,
                                           rotation: state.rotation, skew: state.skew, tilt: state.tilt, bend: state.bend,
                                           size: Size2(side, side))
            let flat = RoundedRectangle(cornerRadius: side * PresetPreview.roundness)
                .path(in: CGRect(x: 0, y: 0, width: side, height: side))
            context.fill(carried(flat, place, scale: k), with: .color(Theme.previewShape))
            return
        }
        // A turn in depth is drawn in its true perspective, about its hinge
        // when it has one, so a page turn swings on its edge.
        if state.tilt.isTilted {
            let turn = Projective.layer(position: .zero, anchor: Vec2(side / 2, side / 2), scale: state.scale,
                                        rotation: state.rotation, skew: state.skew, tilt: state.tilt,
                                        size: Size2(side, side))
            let flat = RoundedRectangle(cornerRadius: side * PresetPreview.roundness)
                .path(in: CGRect(x: 0, y: 0, width: side, height: side))
            context.fill(projected(flat, turn, scale: k), with: .color(Theme.previewShape))
            return
        }
        context.rotate(by: .degrees(state.rotation))
        context.scaleBy(x: state.scale.x * max(abs(cos(state.tilt.y * .pi / 180)), 0.001),
                        y: state.scale.y * max(abs(cos(state.tilt.x * .pi / 180)), 0.001))
        let w = side * k, h = side * k
        let box = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        if case .clipped(let r) = state.reveal {
            context.clip(to: Path(CGRect(x: box.minX + r.x * w, y: box.minY + r.y * h, width: r.width * w, height: r.height * h)))
            context.translateBy(x: r.dx * w, y: r.dy * h)
            context.scaleBy(x: r.zoom, y: r.zoom)
        }
        let square = RoundedRectangle(cornerRadius: w * PresetPreview.roundness).path(in: box)
        context.fill(square, with: .color(Theme.previewShape))
        if tints, case .solid(let tint)? = state.fill, tint.a > 0 {
            context.fill(square, with: .color(tint.opaque.opacity(min(tint.a, 1))))
        }
    }

    /// A block turned as a 3D object is, standing for one: the sides facing
    /// the viewer, each as bright as it faces a light at the upper left.
    private static func drawObject(_ turn: Turn3D, in context: GraphicsContext, scale k: Double) {
        let pose = Pose3D.turnY(degrees: turn.y).then(.turnX(degrees: turn.x)).then(.turnZ(degrees: turn.z))
        let camera = Camera3D(distance: PresetPreview.eye, vanishingPoint: .zero)
        let half = PresetPreview.block, light = ObjectLight().direction
        // Each side by the way it faces and the two ways it runs.
        let axes = [Vec3(half.x, 0, 0), Vec3(0, half.y, 0), Vec3(0, 0, half.z)]
        for i in 0..<3 {
            for way in [-1.0, 1] {
                let out = axes[i] * way, a = axes[(i + 1) % 3], b = axes[(i + 2) % 3]
                let middle = pose.apply(out), normal = middle * (1 / middle.dot(middle).squareRoot())
                guard normal.dot(Vec3(0, 0, PresetPreview.eye) - middle) > 0 else { continue }
                let corners = [a + b, a - b, Vec3.zero - a - b, b - a].compactMap { camera.project(pose.apply(out + $0)) }
                guard corners.count == 4 else { continue }
                var side = Path()
                side.addLines(corners.map { CGPoint(x: $0.x * k, y: $0.y * k) })
                side.closeSubpath()
                let lit = max(normal.dot(Vec3(light.x, light.y, light.z)), 0)
                context.fill(side, with: .color(Theme.previewShape.opacity(PresetPreview.unlit + (1 - PresetPreview.unlit) * lit)))
            }
        }
    }

    /// `path` cut into short straight pieces and each point carried by
    /// `place`, then scaled to the tile: a bend curves straight sides.
    private static func carried(_ path: Path, _ place: (Vec2) -> Vec2?, scale k: Double) -> Path {
        var out = Path()
        var last: CGPoint?
        func put(_ q: CGPoint, start: Bool) {
            guard let v = place(Vec2(q.x, q.y)) else { return }
            let p = CGPoint(x: v.x * k, y: v.y * k)
            if start { out.move(to: p) } else { out.addLine(to: p) }
        }
        path.cgPath.flattened(threshold: 0.5).applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                last = e.points[0]
                put(e.points[0], start: true)
            case .addLineToPoint:
                let to = e.points[0]
                if let from = last {
                    let steps = max(Int((hypot(to.x - from.x, to.y - from.y) / 4).rounded(.up)), 1)
                    for i in 1...steps {
                        let f = CGFloat(i) / CGFloat(steps)
                        put(CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f), start: false)
                    }
                }
                last = to
            case .closeSubpath:
                out.closeSubpath()
            default:
                break
            }
        }
        return out
    }

    /// `path` carried point by point through `turn`, then scaled to the tile.
    private static func projected(_ path: Path, _ turn: Projective, scale k: Double) -> Path {
        func place(_ q: CGPoint) -> CGPoint {
            let v = turn.apply(Vec2(q.x, q.y)) ?? .zero
            return CGPoint(x: v.x * k, y: v.y * k)
        }
        var out = Path()
        path.forEach { element in
            switch element {
            case .move(let to): out.move(to: place(to))
            case .line(let to): out.addLine(to: place(to))
            case .quadCurve(let to, let control): out.addQuadCurve(to: place(to), control: place(control))
            case .curve(let to, let c1, let c2): out.addCurve(to: place(to), control1: place(c1), control2: place(c2))
            case .closeSubpath: out.closeSubpath()
            }
        }
        return out
    }

    /// A sound has nothing to draw, so its level is shown as bars.
    private static func drawSound(_ state: LayerState, in context: inout GraphicsContext, size: CGSize) {
        let level = min(max(state.volume ?? 1, 0), 1)
        let heights: [CGFloat] = [0.35, 0.65, 1, 0.65, 0.35]
        let bar = size.width * 0.07, gap = bar * 0.8, tallest = size.height * 0.5
        let total = CGFloat(heights.count) * bar + CGFloat(heights.count - 1) * gap
        for (i, f) in heights.enumerated() {
            let h = max(tallest * f * level, bar)
            let box = CGRect(x: (size.width - total) / 2 + CGFloat(i) * (bar + gap), y: (size.height - h) / 2,
                             width: bar, height: h)
            context.fill(Capsule().path(in: box), with: .color(Theme.previewShape))
        }
    }
}

/// A preset on a stand-in layer in a small square scene, worked out once per
/// preset and kept.
@MainActor
struct PresetPreview {
    /// The side of the scene a tile shows, in the scene's pixels. The preset
    /// travels its real distances in it, so a slide and a shake keep their
    /// sizes against each other.
    static let scene = 320.0
    /// The stand-in: a rounded square, so a turn shows as a circle's would not.
    static let side = 128.0
    static let roundness = 0.22
    /// A 3D object's stand-in: half a block's width, height and depth, how
    /// far off it is seen from, and how strong a side turned from the light is.
    static let block = Vec3(48, 68, 48)
    static let eye = 700.0
    static let unlit = 0.4
    /// A text preset's letters: five small squares in a row.
    static let letter = 44.0
    static let letters = 5
    private static let letterGap = 12.0
    /// An empty moment before it plays, a hold between a pair's In and Out,
    /// and a rest after, so each loop reads as one go.
    private static let lead = 0.35
    private static let hold = 0.5
    private static let rest = 0.7

    let layer: Layer
    let tracks: ActionTracks
    let period: Double
    let isSound: Bool
    let isText: Bool

    private static var cache: [String: PresetPreview] = [:]

    static func of(_ preset: Preset) -> PresetPreview {
        if let known = cache[preset.id] { return known }
        let made = make(preset)
        cache[preset.id] = made
        return made
    }

    /// The centre of letter `i` across the scene.
    static func letterCentre(_ i: Int) -> Double {
        let total = Double(letters) * letter + Double(letters - 1) * letterGap
        return (scene - total) / 2 + letter / 2 + Double(i) * (letter + letterGap)
    }

    private static func make(_ preset: Preset) -> PresetPreview {
        let isSound = preset.isSound
        let corner = Vec2((scene - side) / 2, (scene - side) / 2)
        let layer = isSound
            ? Layer(name: preset.name, content: .audio(AudioContent(mediaID: UUID())),
                    size: Size2(side, side), position: Vec2(scene / 2, scene / 2))
            : preset.kind.isObject
            ? Layer(name: preset.name, content: .model(ModelContent(mediaID: UUID())),
                    size: Size2(side, side), position: Vec2(scene / 2, scene / 2))
            : LayerFactory.shape(.rectangle, in: Box(origin: corner, size: Size2(side, side)), name: preset.name)
        let rate = FrameRate(frames: 60)
        var first = Presets.action(preset, for: layer, at: lead, frameRate: rate)
        // Letters travel their own size, as they do on a text.
        if preset.isText, case .preset(var p) = first.spec, p.distance != nil {
            p.distance = letter
            first.spec = .preset(p)
        }
        var actions = [first]
        // A pair plays its way in, then its way out, with the same settings.
        if let out = preset.kind.reversed, case .preset(var p) = first.spec {
            p.preset = out
            let own = PresetRecipe.defaults(out)
            if !preset.isText { p = own }
            let length = preset.isText ? first.duration : max(rate.snapped(PresetRecipe.length(out)), rate.frameDuration)
            actions.append(Action(target: layer.id, start: first.end + hold, duration: length,
                                  easing: PresetRecipe.easing(out), spec: .preset(p)))
        }
        return PresetPreview(layer: layer, tracks: ActionTracks(actions),
                             period: (actions.last?.end ?? lead) + rest, isSound: isSound, isText: preset.isText)
    }

    func state(at time: Double) -> LayerState { tracks.state(of: layer, at: time) }

    /// Pixels to a point for a curling square's picture.
    static let curlScale: CGFloat = 2
    private static let curlContext = CIContext()
    private static var squares: [Int: CIImage] = [:]

    /// The stand-in, `side` points across, curled as `curl` has it.
    static func curled(_ curl: PageCurl, side: Double) -> CGImage? {
        let pixels = max(Int((side * curlScale).rounded()), 1)
        let size = CGSize(width: pixels, height: pixels)
        let square = squares[pixels] ?? {
            let made = Self.square(pixels: pixels)
            squares[pixels] = made
            return made
        }()
        guard let square, let ground = NSColor(Theme.previewShape).usingColorSpace(.sRGB) else { return nil }
        let back = PageCurlFilter.lifted(RGBA(ground.redComponent, ground.greenComponent, ground.blueComponent))
        guard let output = PageCurlFilter.curled(square, size: size, curl: curl, back: back) else { return nil }
        return curlContext.createCGImage(output, from: CGRect(origin: .zero, size: size))
    }

    private static func square(pixels: Int) -> CIImage? {
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let w = CGFloat(pixels)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: w), cornerWidth: w * roundness,
                               cornerHeight: w * roundness, transform: nil))
        context.setFillColor(NSColor(Theme.previewShape).cgColor)
        context.fillPath()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    /// A text preset's letters at `time`, each as moved from its place; nil
    /// for any other preset.
    func letters(at time: Double) -> [LayerState]? {
        guard isText else { return nil }
        return tracks.textAnimation(of: layer.id, at: time)?.states(count: Self.letters, at: time)
            ?? Array(repeating: TextAnimation.rest, count: Self.letters)
    }
}
