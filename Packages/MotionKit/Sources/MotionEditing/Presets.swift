import Foundation
import MotionModel
import MotionEvaluation

/// One-click animations, as Jitter has them: a preset goes on as one bar,
/// whose settings the inspector shows when it is selected (`PresetAction`).
/// What it does is its recipe (`PresetRecipe`, in MotionEvaluation), worked
/// out as it plays. It can be split into the ordinary actions it is made of
/// for finer control. Presets added before this were added as their
/// actions, and stay so.
///
/// A preset that brings a layer on has a twin that takes it off (Fade In and
/// Fade Out); the library lists the pair once, by its short name, and the
/// inspector turns a bar from one to the other.
///
/// Every preset but the sound ones can move a text's letters, words or lines
/// one by one (`PresetAction.unit`, set in the inspector); the Text group's
/// presets are ones that go on that way, for text layers only.
public struct Preset: Sendable, Equatable, Identifiable {
    /// The kind a new bar takes: for a pair, the one that brings it on.
    public let kind: PresetKind
    public let name: String
    public let group: PresetGroup
    /// Only layers with sound take it.
    public let isSound: Bool
    /// A Text preset's letters, words or lines, order and delay, and any
    /// other setting it goes on with; nil for every other preset.
    public let text: PresetAction?
    /// A Text preset's bar length, longer than its recipe's own since the
    /// letters take turns in it.
    public let length: Double?

    public init(_ kind: PresetKind, _ name: String, _ group: PresetGroup, isSound: Bool = false,
                text: PresetAction? = nil, length: Double? = nil) {
        self.kind = kind
        self.name = name
        self.group = group
        self.isSound = isSound
        self.text = text
        self.length = length
    }

    public var isText: Bool { text != nil }

    public var id: String { isText ? "text-" + name.lowercased().replacingOccurrences(of: " ", with: "-") : kind.rawValue }
}

/// The headed groups the picker shows presets in, in order.
public enum PresetGroup: String, Sendable, CaseIterable {
    case fade, scale, flip, space, object, mask, blur, emphasis, text, sound

    public var title: String {
        switch self {
        case .fade: "Fade"
        case .scale: "Scale"
        case .flip: "Flip"
        case .space: "3D"
        case .object: "3D Object"
        case .mask: "Mask"
        case .blur: "Blur"
        case .emphasis: "Emphasis"
        case .text: "Text"
        case .sound: "Sound"
        }
    }
}

extension PresetKind {
    /// The same preset the other way round, for those that bring a layer on
    /// or take it off; nil for the rest.
    public var reversed: PresetKind? {
        switch self {
        case .fadeIn: .fadeOut
        case .fadeOut: .fadeIn
        case .slideIn: .slideOut
        case .slideOut: .slideIn
        case .scalePop: .scaleOut
        case .scaleOut: .scalePop
        case .rotateIn: .rotateOut
        case .rotateOut: .rotateIn
        case .blurIn: .blurOut
        case .blurOut: .blurIn
        case .dropIn: .dropOut
        case .dropOut: .dropIn
        case .fadeSoundIn: .fadeSoundOut
        case .fadeSoundOut: .fadeSoundIn
        case .shrinkIn: .shrinkOut
        case .shrinkOut: .shrinkIn
        case .twistIn: .twistOut
        case .twistOut: .twistIn
        case .moveScaleIn: .moveScaleOut
        case .moveScaleOut: .moveScaleIn
        case .maskRevealIn: .maskRevealOut
        case .maskRevealOut: .maskRevealIn
        case .maskCenterIn: .maskCenterOut
        case .maskCenterOut: .maskCenterIn
        case .maskResizeIn: .maskResizeOut
        case .maskResizeOut: .maskResizeIn
        case .maskSlideIn: .maskSlideOut
        case .maskSlideOut: .maskSlideIn
        case .maskShrinkIn: .maskShrinkOut
        case .maskShrinkOut: .maskShrinkIn
        case .blurSlideIn: .blurSlideOut
        case .blurSlideOut: .blurSlideIn
        case .blurScaleIn: .blurScaleOut
        case .blurScaleOut: .blurScaleIn
        case .typewriterIn: .typewriterOut
        case .typewriterOut: .typewriterIn
        case .pageTurnIn: .pageTurnOut
        case .pageTurnOut: .pageTurnIn
        case .pageCurlIn: .pageCurlOut
        case .pageCurlOut: .pageCurlIn
        case .flipIn: .flipOut
        case .flipOut: .flipIn
        case .swingIn: .swingOut
        case .swingOut: .swingIn
        case .foldIn: .foldOut
        case .foldOut: .foldIn
        case .tumbleIn: .tumbleOut
        case .tumbleOut: .tumbleIn
        case .flyIn: .flyOut
        case .flyOut: .flyIn
        case .isoLiftIn: .isoLiftOut
        case .isoLiftOut: .isoLiftIn
        case .colorRollIn: .colorRollOut
        case .colorRollOut: .colorRollIn
        case .objectTurnIn: .objectTurnOut
        case .objectTurnOut: .objectTurnIn
        case .pulse, .bounce, .shake, .wiggle, .spin3D, .float, .objectSpin, .objectSwing: nil
        }
    }
}

/// A setting a preset shows in the inspector.
public enum PresetControl: Sendable, Hashable {
    case direction, distance, scale, angle, blur, fades, corner, color
}

public enum Presets {
    /// In the order the picker shows them, group by group. A pair is one
    /// preset.
    public static let library: [Preset] = [
        Preset(.fadeIn, "Fade", .fade),
        Preset(.slideIn, "Slide", .fade),
        Preset(.dropIn, "Drop", .fade),
        Preset(.scalePop, "Grow", .scale),
        Preset(.shrinkIn, "Shrink", .scale),
        Preset(.rotateIn, "Spin", .scale),
        Preset(.twistIn, "Twist", .scale),
        Preset(.moveScaleIn, "Move & Scale", .scale),
        Preset(.pageTurnIn, "Page Turn", .flip),
        Preset(.pageCurlIn, "Page Curl", .flip),
        Preset(.flipIn, "Flip", .space),
        Preset(.swingIn, "Swing", .space),
        Preset(.foldIn, "Fold", .space),
        Preset(.tumbleIn, "Tumble", .space),
        Preset(.flyIn, "Fly", .space),
        Preset(.isoLiftIn, "Iso Lift", .space),
        Preset(.spin3D, "Spin 3D", .space),
        Preset(.float, "Float", .space),
        Preset(.objectTurnIn, "Turn", .object),
        Preset(.objectSpin, "Spin", .object),
        Preset(.objectSwing, "Swing", .object),
        Preset(.maskRevealIn, "Mask Reveal", .mask),
        Preset(.maskCenterIn, "Mask Center", .mask),
        Preset(.maskResizeIn, "Mask Resize", .mask),
        Preset(.maskSlideIn, "Mask & Slide", .mask),
        Preset(.maskShrinkIn, "Mask Shrink", .mask),
        Preset(.blurIn, "Blur", .blur),
        Preset(.blurSlideIn, "Blur & Slide", .blur),
        Preset(.blurScaleIn, "Blur & Scale", .blur),
        Preset(.pulse, "Pulse", .emphasis),
        Preset(.bounce, "Bounce", .emphasis),
        Preset(.shake, "Shake", .emphasis),
        Preset(.wiggle, "Wiggle", .emphasis),
        Preset(.typewriterIn, "Typewriter", .text, text: PresetAction(preset: .typewriterIn, unit: .letters), length: 1),
        Preset(.colorRollIn, "Colour Roll", .text, text: PresetAction(preset: .colorRollIn, unit: .letters), length: 1.2),
        Preset(.slideIn, "Letters Rise", .text,
               text: PresetAction(preset: .slideIn, direction: .bottom, unit: .letters, delay: 0.03), length: 0.8),
        Preset(.scalePop, "Letters Pop", .text, text: PresetAction(preset: .scalePop, unit: .letters, delay: 0.03), length: 0.8),
        Preset(.blurIn, "Words Blur", .text, text: PresetAction(preset: .blurIn, unit: .words, delay: 0.1), length: 0.9),
        Preset(.maskRevealIn, "Lines Reveal", .text, text: PresetAction(preset: .maskRevealIn, unit: .lines, delay: 0.12),
               length: 0.9),
        Preset(.fadeSoundIn, "Sound Fade", .sound, isSound: true),
    ]

    /// A preset of exactly `kind`, named for which way it goes.
    public static func preset(_ kind: PresetKind) -> Preset {
        let group = library.first { !$0.isText && ($0.kind == kind || $0.kind == kind.reversed) }?.group
            ?? library.first { $0.kind == kind }?.group ?? .emphasis
        return Preset(kind, name(of: kind), group, isSound: kind.isSound)
    }

    /// What a bar of `kind` is called: the pair's name and which way, as
    /// Fade In or Fade Out, or the preset's own name.
    public static func name(of kind: PresetKind) -> String {
        func pair(_ p: Preset) -> Bool { p.kind == kind || p.kind == kind.reversed }
        // A pair only the Text group has goes by that preset's name, and
        // its Out by the name with Out.
        let textOnly = !library.contains { !$0.isText && pair($0) }
        let base = library.first { !$0.isText && pair($0) }?.name ?? library.first(where: pair)?.name ?? kind.rawValue
        switch kind.entering {
        case true? where textOnly: return base
        case true?: return base + " In"
        case false?: return base + " Out"
        case nil: return base
        }
    }

    /// The settings the inspector shows for a preset, in order.
    public static func controls(for kind: PresetKind) -> [PresetControl] {
        switch kind {
        case .slideIn, .slideOut: [.direction, .distance, .fades]
        case .scalePop, .scaleOut: [.scale, .fades]
        case .rotateIn, .rotateOut: [.angle, .scale, .fades]
        case .shrinkIn, .shrinkOut: [.scale, .fades]
        case .twistIn, .twistOut: [.angle, .fades]
        case .moveScaleIn, .moveScaleOut: [.direction, .distance, .scale, .fades]
        case .maskRevealIn, .maskRevealOut, .maskResizeIn, .maskResizeOut: [.direction]
        case .maskSlideIn, .maskSlideOut: [.direction, .distance]
        case .maskShrinkIn, .maskShrinkOut: [.scale]
        case .maskCenterIn, .maskCenterOut: []
        case .pageTurnIn, .pageTurnOut: [.direction]
        case .pageCurlIn, .pageCurlOut: [.corner]
        case .blurSlideIn, .blurSlideOut: [.direction, .distance, .blur, .fades]
        case .blurScaleIn, .blurScaleOut: [.scale, .blur, .fades]
        case .blurIn, .blurOut: [.blur, .fades]
        case .dropIn, .dropOut: [.distance, .fades]
        case .pulse: [.scale]
        case .bounce, .shake: [.distance]
        case .wiggle: [.angle]
        case .fadeIn, .fadeOut, .fadeSoundIn, .fadeSoundOut, .typewriterIn, .typewriterOut: []
        case .colorRollIn, .colorRollOut: [.color]
        case .flipIn, .flipOut: [.direction, .angle, .fades]
        case .swingIn, .swingOut: [.direction, .fades]
        case .foldIn, .foldOut: [.direction, .angle, .fades]
        case .tumbleIn, .tumbleOut: [.angle, .distance, .fades]
        case .flyIn, .flyOut: [.distance, .fades]
        case .isoLiftIn, .isoLiftOut: [.angle, .distance, .fades]
        case .spin3D: [.direction, .angle]
        case .float: [.distance, .angle]
        case .objectTurnIn, .objectTurnOut: [.direction, .angle, .fades]
        case .objectSpin, .objectSwing: [.direction, .angle]
        }
    }

    /// The presets that suit every one of `layers`: those whose every part
    /// is something they can all take. Sound presets only suit layers with
    /// sound, which only `project` knows for a video.
    /// Text presets only suit text.
    public static func available(for layers: [Layer], in project: Project) -> [Preset] {
        available(for: layers, taking: ActionFactory.kinds(for: layers, in: project))
    }

    /// The same, for layers whose shared kinds (`ActionFactory.kinds`) are
    /// already known, so a panel that shows both lists asks only once.
    public static func available(for layers: [Layer], taking shared: [ActionKind]) -> [Preset] {
        let kinds = Set(shared)
        guard !kinds.isEmpty else { return [] }
        let allText = layers.allSatisfy(\.isText)
        return library.filter { preset in (!preset.isText || allText) && needs(preset.kind).isSubset(of: kinds) }
    }

    /// Whether `preset` suits every one of `layers`: one `available` offers,
    /// or the other way of a pair it offers (Fade Out, from `preset(_:)`,
    /// where the picker shows Fade).
    public static func suits(_ preset: Preset, _ layers: [Layer], in project: Project) -> Bool {
        available(for: layers, in: project).contains { offered in
            offered == preset || (!preset.isText && !offered.isText && offered.kind.reversed == preset.kind)
        }
    }

    /// The actions a layer must be able to take for the preset to suit it.
    static func needs(_ kind: PresetKind) -> Set<ActionKind> {
        Set(PresetRecipe.channels(PresetRecipe.defaults(kind)).map { channel -> ActionKind in
            switch channel {
            case .position: .move
            case .scale: .scale
            case .rotation: .rotate
            case .layerBlur: .layerBlur
            case .volume: .volume
            case .tilt: .tilt
            case .depth: .depth
            case .bend: .bend
            case .turn: .rotate3D
            // A reveal clips whatever draws, as opacity fades it.
            default: .opacity
            }
        })
    }

    /// The preset as one bar on `layer`, starting at `time`, at its own
    /// length and easing, named after it. `rowOrder` is left for the caller.
    /// A Text preset takes its letters, words or lines and the rest of its
    /// settings, and travels one type size, as the letters are that big.
    public static func action(_ preset: Preset, for layer: Layer, at time: Double, frameRate: FrameRate) -> Action {
        var settings = PresetRecipe.defaults(preset.kind)
        if let text = preset.text {
            settings.unit = text.unit
            settings.order = text.order
            settings.delay = text.delay
            if let direction = text.direction { settings.direction = direction }
            settings.distance = unitDistance(settings, of: layer)
        }
        return Action(target: layer.id, start: frameRate.snapped(max(time, 0)),
                      duration: max(frameRate.snapped(preset.length ?? PresetRecipe.length(preset.kind)), frameRate.frameDuration),
                      easing: PresetRecipe.easing(preset.kind), name: preset.isText ? preset.name : name(of: preset.kind),
                      spec: .preset(settings))
    }

    /// `action`, a preset bar on `layer`, turned into `preset` where it
    /// stands: the same start, row and switch, the new preset's settings,
    /// and its name, easing and length for any of those still as the old
    /// preset gave them (one changed by hand stays). Nil for anything that
    /// is not a preset.
    public static func swapped(_ action: Action, to preset: Preset, on layer: Layer, frameRate: FrameRate) -> Action? {
        guard case .preset(let old) = action.spec else { return nil }
        // The preset the bar came from: a Text one by its name, else its kind's.
        let from = library.first { $0.isText && $0.name == action.name && $0.kind == old.preset } ?? Presets.preset(old.preset)
        func length(_ p: Preset) -> Double {
            max(frameRate.snapped(p.length ?? PresetRecipe.length(p.kind)), frameRate.frameDuration)
        }
        let made = Presets.action(preset, for: layer, at: action.start, frameRate: frameRate)
        var swapped = action
        swapped.spec = made.spec
        if action.name == (from.isText ? from.name : name(of: old.preset)) { swapped.name = made.name }
        if action.easing == PresetRecipe.easing(old.preset) { swapped.easing = made.easing }
        if abs(action.duration - length(from)) < 1e-6 { swapped.duration = made.duration }
        return swapped
    }

    /// How far a preset set to move `layer`'s letters, words or lines one by
    /// one travels: its type size, when the preset travels at all.
    public static func unitDistance(_ settings: PresetAction, of layer: Layer) -> Double? {
        guard settings.distance != nil, case .text(let text) = layer.content else { return settings.distance }
        return settings.unit == nil ? PresetRecipe.defaults(settings.preset).distance : text.fontSize.rounded()
    }

    /// Typewriter bars added before it had a kind of its own (29 September
    /// 2026), which went on as a Fade In letter by letter 50 ms apart and so
    /// faded each letter up, made Typewriters: the same bar, each letter now
    /// appearing at once. Ones whose settings were changed since stay fades.
    public static func withTypewriters(_ project: Project) -> Project {
        let old = PresetAction(preset: .fadeIn, unit: .letters, delay: 0.05)
        func isOld(_ action: Action) -> Bool {
            if action.name == "Typewriter", case .preset(let p) = action.spec { return p == old }
            return false
        }
        guard project.actions.contains(where: isOld) else { return project }
        var project = project
        for i in project.actions.indices where isOld(project.actions[i]) {
            var settings = old
            settings.preset = .typewriterIn
            settings.delay = nil
            project.actions[i].spec = .preset(settings)
        }
        return project
    }

    /// Whether a bar can be split into ordinary actions: not when it moves a
    /// text's letters one by one, or clips or curls the layer, which no
    /// action does.
    public static func splits(_ settings: PresetAction) -> Bool {
        settings.unit == nil && PresetRecipe.channels(settings).isDisjoint(with: [.reveal, .curl])
    }

    /// A preset bar as the ordinary actions it is made of, for editing one
    /// by one: the same motion, with its values fixed from `state`, the
    /// layer as the bar found it (`ActionTracks.inheritedState`), and its
    /// design for what a layer faded right out comes back to. They take the
    /// bar's row, and nil for anything that is not a preset.
    public static func split(_ action: Action, of layer: Layer, from state: LayerState, frameRate: FrameRate) -> [Action]? {
        guard case .preset(let settings) = action.spec, splits(settings) else { return nil }
        let design = LayerState(design: layer)
        func own(_ value: Double, _ designed: Double) -> Double { value > 0.01 ? value : designed > 0.01 ? designed : 1 }
        let ownOpacity = own(state.opacity, design.opacity)
        let ownVolume = min(own(state.volume ?? 1, design.volume ?? 1), 1)
        return PresetRecipe.parts(settings).map { part in
            let spec: ActionSpec
            switch part.effect {
            case .opacity(let from, let to):
                spec = .opacity(OpacityAction(initial: from, end: to ?? ownOpacity))
            case .move(let by, let entering):
                spec = entering
                    ? .move(MoveAction(mode: .by, initial: state.position + by, end: Vec2(-by.x, -by.y)))
                    : .move(MoveAction(mode: .by, end: by))
            case .scale(let from, let to):
                let own = state.scale
                func times(_ f: Double) -> Vec2 { Vec2(own.x * f, own.y * f) }
                spec = .scale(ScaleAction(mode: .to, initial: from.map(times), end: times(to ?? 1)))
            case .rotate(let by, let entering):
                spec = entering
                    ? .rotate(RotateAction(mode: .to, initial: state.rotation - by, end: state.rotation))
                    : .rotate(RotateAction(mode: .by, end: by))
            case .blur(let from, let to):
                spec = .layerBlur(LayerBlurAction(initial: from, end: to))
            case .volume(let from, let to):
                spec = .volume(VolumeAction(initial: from, end: to ?? ownVolume))
            case .tilt(let by, let entering):
                let own = state.tilt
                spec = entering
                    ? .tilt(TiltAction(mode: .to, initial: Tilt(x: own.x, y: own.y - by, depth: own.depth),
                                       end: Tilt(x: own.x, y: own.y, depth: own.depth)))
                    : .tilt(TiltAction(mode: .by, end: Tilt(x: 0, y: by, depth: own.depth)))
            case .turnPage(let side, let by, let entering):
                // To, since a tilt's hinge is carried by its values.
                let own = state.tilt
                let (hinge, lift) = ActionTracks.pageHinge(side, by)
                func turned(_ k: Double) -> Tilt {
                    Tilt(x: own.x + lift.x * k, y: own.y + lift.y * k, depth: own.depth, hinge: hinge)
                }
                spec = entering
                    ? .tilt(TiltAction(mode: .to, initial: turned(-1), end: own))
                    : .tilt(TiltAction(mode: .to, end: turned(1)))
            case .turn(let by, let entering):
                let own = state.tilt
                spec = entering
                    ? .tilt(TiltAction(mode: .to, initial: Tilt(x: own.x - by.x, y: own.y - by.y, depth: own.depth),
                                       end: Tilt(x: own.x, y: own.y, depth: own.depth)))
                    : .tilt(TiltAction(mode: .by, end: Tilt(x: by.x, y: by.y, depth: own.depth)))
            case .depth(let by, let entering):
                spec = entering
                    ? .depth(DepthAction(mode: .to, initial: state.z + by, end: state.z))
                    : .depth(DepthAction(mode: .by, end: by))
            case .turnObject(let by, let entering):
                let own = state.turn.turn ?? .none
                spec = .rotate3D(entering ? Rotate3DAction(mode: .to, initial: own - by, end: own) : Rotate3DAction(mode: .by, end: by))
            case .bend(let from, let to):
                spec = .bend(BendAction(mode: .to, initial: from, end: to ?? state.bend))
            case .color(let from, let to):
                let own = state.fill ?? .solid(from ?? to ?? PresetRecipe.rollColor)
                spec = .color(ColorAction(initial: from.map(Paint.solid), end: to.map(Paint.solid) ?? own))
            case .reveal, .curl:
                // Never reached: `splits` turns away any preset that clips or curls.
                spec = .opacity(OpacityAction(end: ownOpacity))
            }
            let start = frameRate.snapped(action.start + part.start * action.duration)
            let end = frameRate.snapped(action.start + (part.start + part.duration) * action.duration)
            var made = Action(target: action.targetLayerID, start: start, duration: max(end - start, 0),
                              easing: part.easing ?? action.easing, isEnabled: action.isEnabled,
                              rowOrder: action.rowOrder, spec: spec)
            // What moves keeps the bar's motion blur.
            if made.canMotionBlur { made.motionBlur = action.motionBlur }
            return made
        }
    }
}
