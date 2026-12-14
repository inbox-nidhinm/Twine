import SwiftUI
import MotionModel
import MotionEditing
import MotionEvaluation
import Theme

/// The selected action's fields and nothing else: when it runs, how it
/// eases, and its values. Several actions of one kind edit together; mixed
/// kinds share their timing and easing only.
struct ActionInspector: View {
    let controller: EditorController
    let actions: [Action]
    /// The New Action menu, for adding another action to the selected layers
    /// without leaving this one.
    var newActions: [MenuEntry] = []
    var pickPreset: (() -> Void)? = nil
    /// Opens the picker to swap the selected preset bars for another; nil
    /// when none is selected.
    var swapPreset: (() -> Void)? = nil
    /// A sound or video whose Play bars are selected: its level shows under
    /// the fields.
    var sound: Layer? = nil

    private var first: Action { actions[0] }
    /// Presets count as one kind only when they are the same preset.
    private var sameKind: Bool { actions.allSatisfy { $0.spec.kind == first.spec.kind && $0.preset == first.preset } }

    private var kindName: String {
        first.preset.map { Presets.preset($0.preset).name } ?? first.spec.kind.defaultName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderRow(title: actions.count == 1 ? first.name : sameKind ? kindName : "Actions") {}
            VStack(alignment: .leading, spacing: Theme.space10) {
                TimingFields(controller: controller, actions: actions)
                // A Play runs at the clip's own speed, a shake keeps its
                // jolts' own easing, and Posterize Time steps at one rate,
                // so none has any.
                if actions.contains(where: { !$0.isInstant && $0.spec.kind != .play && $0.spec.kind != .posterizeTime
                                             && $0.preset.map { PresetRecipe.usesEasing($0.preset) } ?? true }) {
                    EasingFields(controller: controller, actions: actions)
                }
                if actions.allSatisfy(\.canMotionBlur) {
                    MotionBlurFields(controller: controller, actions: actions)
                }
            }
            .gridBody()
            .padding(.bottom, Theme.panelPad)

            if sameKind, let settings = first.preset {
                // A preset with nothing to set but its timing, and no way to
                // turn it In or Out or move a text letter by letter, shows
                // nothing more.
                let onText = !settings.preset.movesWholeLayer && actions.allSatisfy { controller.project.layer(withID: $0.targetLayerID)?.isText == true }
                if !Presets.controls(for: settings.preset).isEmpty || settings.preset.reversed != nil || onText {
                    PanelDivider()
                    PresetFields(controller: controller, settings: settings, onText: onText)
                        .gridBody()
                        .padding(.vertical, Theme.panelPad)
                }
            } else if sameKind {
                PanelDivider()
                ValueFields(controller: controller, action: first, inherited: controller.inheritedState(for: first),
                            actions: actions)
                    .gridBody()
                    .padding(.vertical, Theme.panelPad)
            }

            if let sound {
                PanelDivider()
                LayerSoundSection(layer: sound, controller: controller)
            }

            // A preset bar can become another where it stands.
            if let swapPreset {
                PanelDivider()
                PanelButton(title: "Swap Preset", icon: .swap, disabled: controller.swappablePresets.isEmpty, action: swapPreset)
                    .help("Picks another preset to put in this one's place, keeping when it starts.")
                    .gridBody()
                    .padding(.vertical, Theme.panelPad)
            }

            // Several actions picked: gather them into a timeline scene.
            if actions.count > 1, controller.selectedScene?.actionIDs.count != actions.count {
                PanelDivider()
                PanelButton(title: "Group into Scene", icon: .plus) { controller.groupSelectedActionsIntoScene() }
                    .help("Gathers these actions under one row on the timeline that shows how long they run, "
                          + "folds, and moves or stretches them together.")
                    .gridBody()
                    .padding(.vertical, Theme.panelPad)
            }

            // At the end, another action or preset for the same layers, so
            // there is no need to pick the layer again.
            if !newActions.isEmpty || pickPreset != nil {
                PanelDivider()
                AddAnother(newActions: newActions,
                           hasPresets: pickPreset != nil && !controller.availablePresets.isEmpty) { pickPreset?() }
                    .gridBody()
                    .padding(.vertical, Theme.panelPad)
            }
        }
    }
}

/// New Action and Select Preset as two outline pills, one over the other, at
/// the foot of an action's settings (the user's choice, 11 December 2026,
/// over the re-DS page's plain rows).
struct AddAnother: View {
    let newActions: [MenuEntry]
    let hasPresets: Bool
    let pickPreset: () -> Void

    @Environment(MenuHost.self) private var menus
    @State private var newFrame: CGRect = .zero

    var body: some View {
        VStack(spacing: Theme.space6) {
            PanelButton(title: "New Action", icon: .plus, disabled: newActions.isEmpty) {
                menus.show(newActions, at: CGPoint(x: newFrame.minX, y: newFrame.maxY + 4))
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { newFrame = $0 }
            .help("Adds another action to the layer at the playhead, half a second long.")
            PanelButton(title: "Select Preset", icon: .presets, disabled: !hasPresets, action: pickPreset)
                .help("Picks a ready-made animation to add to the layer at the playhead.")
        }
    }
}

extension Action {
    /// A preset bar's settings, nil for any other action.
    var preset: PresetAction? {
        if case .preset(let p) = spec { return p }
        return nil
    }
}

// MARK: - Presets

/// What a preset offers to set, below its timing and easing: only the
/// settings that preset uses, each starting at the preset's own value.
private struct PresetFields: View {
    let controller: EditorController
    let settings: PresetAction
    /// Every bar is on a text, so it can move the text letter by letter.
    var onText = false

    private var kind: PresetKind { settings.preset }
    private var own: PresetAction { PresetRecipe.defaults(kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space10) {
            // A preset that brings a layer on turns into its twin that takes
            // it off, keeping its settings.
            if let other = kind.reversed {
                let into = kind.entering == true ? kind : other
                SegmentRow(selection: kind, options: [into, into.reversed ?? other],
                           title: { $0.entering == true ? "In" : "Out" }) { turn(to: $0) }
                    .help("In brings the layer on; Out takes it off.")
            }
            ForEach(Presets.controls(for: kind), id: \.self) { control in
                row(control)
            }
            if onText { textRows }
        }
    }

    /// Whether the whole text moves, or its letters, words or lines one by
    /// one, in what order and how far apart.
    @ViewBuilder private var textRows: some View {
        Text("Text animation")
            .font(ThemeFont.labelStrong)
            .foregroundStyle(Theme.inkPrimary)
            .padding(.top, Theme.space4)
        LabeledRow(label: "Apply to") {
            MenuField(value: Self.title(settings.unit), entries: {
                ([nil] + TextUnit.allCases.map(Optional.some)).map { unit in
                    .item(Self.title(unit), checked: unit == settings.unit) { setUnit(unit) }
                }
            }, height: Theme.control)
        }
        .help("Moves the whole text, or each letter, word or line in turn.")
        if settings.unit != nil {
            LabeledRow(label: "Order") {
                MenuField(value: Self.title(settings.order ?? .forward), entries: {
                    TextOrder.allCases.map { order in
                        .item(Self.title(order), checked: order == (settings.order ?? .forward)) {
                            edit("Order") { $0.order = order }
                        }
                    }
                }, height: Theme.control)
            }
            .help("Which go first. Random shuffles them, the same way every time.")
            // A Typewriter or a Colour Roll spreads its letters over the
            // whole bar, so its length sets the pace.
            if !PresetRecipe.spreadsOverBar(kind) {
                LabeledRow(label: "Delay") {
                    UnitField(value: (settings.delay ?? settings.unit?.delay ?? 0) * 1000, decimals: 0, suffix: "ms",
                              step: 1, accepts: { $0 >= 0 }) { v in edit("Delay") { $0.delay = v / 1000 } }
                }
                .help("The time between one starting and the next. The bar's length holds them all, so a long text on a short bar starts them closer together.")
            }
        }
    }

    private static func title(_ unit: TextUnit?) -> String {
        switch unit {
        case nil: "Whole Text"
        case .letters?: "Letters"
        case .words?: "Words"
        case .lines?: "Lines"
        }
    }

    private static func title(_ order: TextOrder) -> String {
        switch order {
        case .forward: "Forward"
        case .backward: "Backward"
        case .center: "From Center"
        case .edges: "From Edges"
        case .random: "Random"
        }
    }

    /// A distance still at its own value follows the change: a text's
    /// letters travel their type size, the whole text the preset's own.
    private func setUnit(_ unit: TextUnit?) {
        controller.editActions("Apply to \(Self.title(unit))") { a in
            guard case .preset(var p) = a.spec, p.preset == kind,
                  let layer = controller.project.layer(withID: a.targetLayerID) else { return }
            let before = Presets.unitDistance(p, of: layer)
            let kept = p.distance
            p.unit = unit
            if kept == before { p.distance = Presets.unitDistance(p, of: layer) }
            a.spec = .preset(p)
        }
    }

    /// Every selected bar of this preset turned the other way. A name, an
    /// easing or a length still as the preset gave it follows the turn.
    private func turn(to other: PresetKind) {
        guard other != kind else { return }
        let old = kind
        let rate = controller.project.composition.frameRate
        controller.editActions(other.entering == true ? "In" : "Out") { a in
            guard case .preset(var p) = a.spec, p.preset == old else { return }
            p.preset = other
            a.spec = .preset(p)
            if a.name == Presets.name(of: old) { a.name = Presets.name(of: other) }
            if a.easing == PresetRecipe.easing(old) { a.easing = PresetRecipe.easing(other) }
            if abs(a.duration - rate.snapped(PresetRecipe.length(old))) < 1e-6 {
                a.duration = max(rate.snapped(PresetRecipe.length(other)), rate.frameDuration)
            }
        }
    }

    @ViewBuilder private func row(_ control: PresetControl) -> some View {
        switch control {
        case .direction:
            // Its name above, as Easing's is: four choices need the width.
            VStack(alignment: .leading, spacing: Theme.space6) {
                Text(directionLabel)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                SegmentRow(selection: settings.direction ?? own.direction ?? .left, options: PresetDirection.allCases,
                           title: { $0.rawValue.capitalized }, icon: Self.arrow) { d in edit("Direction") { $0.direction = d } }
            }
            .help(directionHelp)
        case .distance:
            LabeledRow(label: kind == .bounce ? "Height" : "Distance") {
                UnitField(value: settings.distance ?? own.distance ?? 0, decimals: 0, suffix: "px", accepts: { $0 >= 0 }) { v in
                    edit("Distance") { $0.distance = v }
                }
            }
            .help(distanceHelp)
        case .scale:
            LabeledRow(label: kind == .pulse ? "Peak" : kind.entering == false ? "To" : "From") {
                UnitField(value: (settings.scale ?? own.scale ?? 1) * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 }) { v in
                    edit("Scale") { $0.scale = v / 100 }
                }
            }
            .help(kind == .pulse ? "How big it grows before settling back."
                  : kind.entering == false ? "The size it shrinks to, of its own." : "The size it grows from, of its own.")
        case .angle:
            LabeledRow(label: "Angle") {
                UnitField(value: settings.angle ?? own.angle ?? 0, decimals: 0, suffix: "°") { v in edit("Angle") { $0.angle = v } }
            }
            .help(kind == .wiggle || kind == .float ? "How far it tips each way."
                  : kind == .spin3D ? "How far it turns. 360° is a whole turn."
                  : kind.entering == false ? "How far it turns on the way out. Negative turns the other way."
                  : "How far it turns on the way in. Negative turns the other way.")
        case .blur:
            LabeledRow(label: "Blur") {
                UnitField(value: settings.blur ?? own.blur ?? 0, decimals: 0, accepts: { $0 >= 0 }) { v in edit("Blur") { $0.blur = v } }
            }
            .help(kind.entering == false ? "How blurred it ends." : "How blurred it starts.")
        case .fades:
            HStack {
                Text("Fade")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 0)
                let fades = settings.fades ?? own.fades ?? true
                PillToggle(isOn: fades) { edit(fades ? "Stop Fading" : "Fade") { $0.fades = !fades } }
            }
            .help(kind.entering == false ? "Fades out as it goes." : "Fades in as it comes on.")
        case .corner:
            // Its name above, as Direction's is.
            VStack(alignment: .leading, spacing: Theme.space6) {
                Text("Corner")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                SegmentRow(selection: settings.corner ?? own.corner ?? .topRight, options: PresetCorner.allCases,
                           title: Self.title, icon: Self.icon) { c in edit("Corner") { $0.corner = c } }
            }
            .help(kind.entering == false ? "The corner the page lifts from." : "The corner the page comes down from.")
        case .color:
            // Its name above, as Direction's is: the well, hex and opacity
            // need the width.
            VStack(alignment: .leading, spacing: Theme.space6) {
                Text(kind.entering == false ? "To" : "From")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                ColorRow(color: settings.color ?? own.color ?? PresetRecipe.rollColor, title: kind.entering == false ? "To" : "From",
                         edit: EditCallbacks(
                            commit: { c in edit("Colour") { $0.color = c } },
                            live: { c in controller.updateActions { a in Self.setColor(c, of: &a, kind: kind) } },
                            begin: { controller.begin("Colour") },
                            end: { controller.end() }))
            }
            .help(kind.entering == false ? "The colour each letter rolls into before it goes."
                  : "The colour each letter comes on in, before it rolls into the text's own.")
        }
    }

    private static func setColor(_ color: RGBA, of a: inout Action, kind: PresetKind) {
        guard case .preset(var p) = a.spec, p.preset == kind else { return }
        p.color = color
        a.spec = .preset(p)
    }

    private static func title(_ corner: PresetCorner) -> String {
        switch corner {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }

    private static func icon(_ corner: PresetCorner) -> Icon {
        switch corner {
        case .topLeft: .cornerTopLeft
        case .topRight: .cornerTopRight
        case .bottomLeft: .cornerBottomLeft
        case .bottomRight: .cornerBottomRight
        }
    }

    private var isPageTurn: Bool { kind == .pageTurnIn || kind == .pageTurnOut }

    /// What the four sides mean to this preset.
    private var directionLabel: String {
        switch kind {
        case .pageTurnIn, .pageTurnOut, .swingIn, .swingOut: "Hinge"
        case .flipIn, .flipOut, .spin3D: "Turn"
        case .foldIn, .foldOut: "Curve"
        default: kind.entering == false ? "To" : "From"
        }
    }

    private var directionHelp: String {
        switch kind {
        case .pageTurnIn, .pageTurnOut: "The edge it turns on, as a page on its spine."
        case .swingIn, .swingOut: "The edge it hangs from as it swings."
        case .flipIn, .flipOut, .spin3D: "The side that goes first as it turns over."
        case .foldIn, .foldOut: "Left or right curls it across; top or bottom, down."
        default: kind.entering == false ? "Which way it leaves." : "Which side it comes in from."
        }
    }

    private var distanceHelp: String {
        switch kind {
        case .shake: "How far it shakes each way."
        case .bounce: "How high it bounces."
        case .flyIn, .tumbleIn: "How far away it starts."
        case .flyOut: "How far towards you it goes."
        case .tumbleOut: "How far away it goes."
        case .float: "How far towards you it drifts."
        default: "How far it travels."
        }
    }

    /// Each side as an arrow pointing to it.

    private static func arrow(_ side: PresetDirection) -> Icon {
        switch side {
        case .left: .arrowLeft
        case .right: .arrowRight
        case .top: .arrowUp
        case .bottom: .arrowDown
        }
    }

    /// Changes every selected bar of this preset together.
    private func edit(_ name: String, _ change: @escaping (inout PresetAction) -> Void) {
        controller.editActions(name) { a in
            guard case .preset(var p) = a.spec, p.preset == kind else { return }
            change(&p)
            a.spec = .preset(p)
        }
    }
}

// MARK: - Timing

private struct TimingFields: View {
    let controller: EditorController
    let actions: [Action]

    var body: some View {
        let frames = controller.editor.showsFrames
        let rate = controller.frameRate
        let first = actions[0]
        // Each on a row of its own with its name inside, as Design's fields
        // have theirs: side by side, the names cut the numbers short.
        VStack(spacing: Theme.space8) {
            UnitField(icon: .spanStart, name: "Start", value: frames ? Double(rate.frame(at: first.start)) : first.start,
                      decimals: frames ? 0 : 2, suffix: frames ? "f" : "s", accepts: { $0 >= 0 },
                      mixed: actions.shared(\.start) == nil) { v in
                let t = rate.snapped(frames ? rate.time(ofFrame: Int(v.rounded())) : v)
                controller.editActions("Change Timing") { $0.start = max(t, 0) }
            }
            .help("When it starts, from the beginning of the animation.")
            if !first.spec.kind.isAlwaysInstant {
                UnitField(icon: .stopwatch, name: "Duration", value: frames ? Double(rate.frame(at: first.duration)) : first.duration,
                          decimals: frames ? 0 : 2, suffix: frames ? "f" : "s", accepts: { $0 >= 0 },
                          mixed: actions.shared(\.duration) == nil) { v in
                    let d = rate.snapped(frames ? rate.time(ofFrame: Int(v.rounded())) : v)
                    controller.editActions("Change Timing") { $0.duration = max(d, 0) }
                }
                .help("How long it runs. 0 makes the change instant.")
            }
        }
    }
}

// MARK: - Easing

/// Motion blur on what the actions move: a switch, and while it is on, how
/// long the shutter stays open.
private struct MotionBlurFields: View {
    let controller: EditorController
    let actions: [Action]

    private var isOn: Bool { actions.allSatisfy { ($0.motionBlur ?? 0) > 0 } }
    private var amount: Double { actions.first?.motionBlur ?? Action.standardMotionBlur }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            ToggleRow(label: "Motion blur", isOn: isOn) {
                let on = !isOn
                controller.editActions(on ? "Motion Blur On" : "Motion Blur Off") { a in
                    a.motionBlur = on ? (a.motionBlur ?? Action.standardMotionBlur) : nil
                }
            }
            .help("Smears the layer along its movement while this plays, as a camera's shutter does.")
            if isOn {
                LabeledRow(label: "Amount") {
                    UnitField(value: amount * 100, suffix: "%", accepts: { $0 > 0 && $0 <= 100 }) { v in
                        controller.editActions("Motion Blur") { $0.motionBlur = v / 100 }
                    }
                }
                .help("How long the shutter stays open, as a share of a frame: 50% is a 180° shutter, 100% a whole frame. The higher, the longer the smear.")
            }
        }
    }
}

private struct EasingFields: View {
    let controller: EditorController
    let actions: [Action]

    @Environment(MenuHost.self) private var menus
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    private var shared: Easing? {
        let first = actions[0].easing
        return actions.allSatisfy { $0.easing == first } ? first : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            // A real button, so a click always lands. Unnamed: the curve
            // and its name say what it is.
            Button(action: open) {
                HStack(spacing: Theme.space8) {
                    if let shared {
                        EasingPath(easing: shared, low: -0.5, high: 1.5)
                            .stroke(Theme.inkSecondary, style: StrokeStyle(lineWidth: Theme.line, lineCap: .round, lineJoin: .round))
                            .frame(width: 10, height: 20)
                    }
                    Text(shared?.title ?? "Mixed")
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    IconView(.chevronDown, size: Theme.iconSmall)
                        .foregroundStyle(Theme.inkTertiary)
                }
                .padding(.leading, Theme.space10)
                .padding(.trailing, Theme.space8)
                .frame(height: Theme.control)
                .frame(maxWidth: .infinity)
                .fieldGround()
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .fill(hovering ? Theme.fillHighlight : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .help("Easing: how the change speeds up and slows down")
            .accessibilityLabel("Easing")
        }
    }

    /// The easing card, beside the inspector towards the canvas, level with
    /// the row.
    private func open() {
        let inspectorLeft = frame.minX - Theme.panelPad
        menus.showPopup(at: CGPoint(x: inspectorLeft - Theme.floatGap - Theme.cardWidth, y: frame.minY - 40)) {
            EasingCard(controller: controller)
        }
    }

}

extension Easing {
    /// Its name in the inspector and on the easing card.
    var title: String {
        switch self {
        case .preset(let preset, _): return preset.title
        case .custom: return "Custom"
        }
    }
}

extension EasingPreset {
    var title: String {
        switch self {
        // Files still say none.
        case .none: return "Linear"
        case .smooth: return "Smooth"
        case .natural: return "Natural"
        case .slowDown: return "Slow down"
        case .accelerate: return "Accelerate"
        case .overshoot: return "Overshoot"
        // Jitter's name for it; files still say spring.
        case .spring: return "Elastic"
        case .bounce: return "Bounce"
        case .impulse: return "Impulse"
        case .swing: return "Swing"
        case .easeOutBack: return "Ease out back"
        case .easeInBack: return "Ease in back"
        }
    }
}

// MARK: - Values

/// The kind's own fields: To or By where it has them, the starting value
/// (empty inherits, and shows what it would inherit), and the end value.
private struct ValueFields: View {
    let controller: EditorController
    let action: Action
    let inherited: LayerState?
    /// Every selected action, all of this kind. Where they differ in a
    /// number, its field reads Mixed (Move, Scale, Rotate, Opacity and
    /// Resize, 26 November 2026; the other kinds still show the first's).
    var actions: [Action] = []

    /// Whether the selected actions differ in a number of their specs.
    private func differ(_ number: (ActionSpec) -> Double?) -> Bool {
        guard actions.count > 1 else { return false }
        let first = number(action.spec)
        return actions.contains { number($0.spec) != first }
    }

    private func moves(_ n: (MoveAction) -> Double?) -> Bool {
        differ { if case .move(let m) = $0 { n(m) } else { nil } }
    }

    private func scales(_ n: (ScaleAction) -> Double?) -> Bool {
        differ { if case .scale(let s) = $0 { n(s) } else { nil } }
    }

    private func rotates(_ n: (RotateAction) -> Double?) -> Bool {
        differ { if case .rotate(let r) = $0 { n(r) } else { nil } }
    }

    private func opacities(_ n: (OpacityAction) -> Double?) -> Bool {
        differ { if case .opacity(let o) = $0 { n(o) } else { nil } }
    }

    private func resizes(_ n: (ResizeAction) -> Double?) -> Bool {
        differ { if case .resize(let r) = $0 { n(r) } else { nil } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space10) {
            switch action.spec {
            case .move(let m): move(m)
            case .scale(let s): scale(s)
            case .rotate(let r): rotate(r)
            case .opacity(let o): opacity(o)
            case .resize(let r): resize(r)
            case .visibility(let v): visibility(v)
            case .zIndex(let z): zIndex(z)
            case .posterizeTime(let p): posterize(p)
            case .skew(let k): skew(k)
            case .tilt(let t): tilt(t)
            case .depth(let d): depth(d)
            case .bend(let b): bend(b)
            case .template(let t): loops(t)
            case .templateSetting(let t): templateSetting(t)
            case .camera(let c): camera(c)
            default: StyleValueFields(controller: controller, action: action, inherited: inherited)
            }
        }
    }

    // MARK: Move

    @ViewBuilder private func move(_ m: MoveAction) -> some View {
        let from = inherited?.position ?? .zero
        StackedRow(label: "From", accessory: { clearButton(m.initial != nil) { editMove("Starting Value") { m, _ in m.initial = nil } } }) {
            OptionalField(unit: "X", value: moves { $0.initial?.x } ? nil : m.initial?.x, placeholder: from.x, mixed: moves { $0.initial?.x }) { v in
                editMove("Starting Value") { m, s in m.initial = v.map { Vec2($0, (m.initial ?? s.position).y) } }
            }
            OptionalField(unit: "Y", value: moves { $0.initial?.y } ? nil : m.initial?.y, placeholder: from.y, mixed: moves { $0.initial?.y }) { v in
                editMove("Starting Value") { m, s in m.initial = v.map { Vec2((m.initial ?? s.position).x, $0) } }
            }
        }
        .help("Where it starts. Empty starts from wherever the layer is when the action begins.")
        StackedRow(label: m.mode == .to ? "To" : "By", menu: modeEntries(m.mode), swap: swap) {
            UnitField(unit: "X", value: m.end.x, mixed: moves { $0.end.x }) { v in editMove("Move") { m, _ in m.end.x = v } }
            UnitField(unit: "Y", value: m.end.y, mixed: moves { $0.end.y }) { v in editMove("Move") { m, _ in m.end.y = v } }
        }
        .help(m.mode == .to ? "Where it ends, in the layer's parent's space." : "How far it moves from where it starts.")
        HStack {
            Text("Curved path")
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 0)
            PillToggle(isOn: m.curve != nil) {
                editMove(m.curve == nil ? "Curve Path" : "Straighten Path") { m, s in
                    if m.curve == nil {
                        let p = ActionGeometry.path(of: m, from: s.position)
                        m.curve = ActionGeometry.defaultCurve(from: p.start, to: p.end)
                    } else {
                        m.curve = nil
                    }
                }
            }
        }
        .help("Bends the path. Drag its handles on the canvas.")
        if m.curve != nil {
            HStack {
                Text("Rotate along path")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 0)
                PillToggle(isOn: m.turnsAlongPath) {
                    editMove(m.turnsAlongPath ? "Stop Rotating Along Path" : "Rotate Along Path") { m, _ in m.turnsAlongPath.toggle() }
                }
            }
            .help("Turns the layer as the path turns, from its own angle, as if it were steering along it.")
        }
    }

    private func editMove(_ name: String, _ change: @escaping (inout MoveAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .move(var m) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&m, state)
            a.spec = .move(m)
        }
    }

    // MARK: Scale

    @ViewBuilder private func scale(_ s: ScaleAction) -> some View {
        let from = inherited?.scale ?? .one
        StackedRow(label: "From", accessory: { clearButton(s.initial != nil) { editScale("Starting Value") { s, _ in s.initial = nil } } }) {
            if s.isLinked {
                OptionalField(icon: .scale, name: "Scale", value: scales { $0.initial?.x } ? nil : s.initial.map { $0.x * 100 }, placeholder: from.x * 100, decimals: 1, suffix: "%", mixed: scales { $0.initial?.x }) { v in
                    editScale("Starting Value") { s, _ in s.initial = v.map { Vec2($0 / 100, $0 / 100) } }
                }
            } else {
                OptionalField(unit: "SX", value: scales { $0.initial?.x } ? nil : s.initial.map { $0.x * 100 }, placeholder: from.x * 100, decimals: 1, suffix: "%", mixed: scales { $0.initial?.x }) { v in
                    editScale("Starting Value") { s, st in s.initial = v.map { Vec2($0 / 100, (s.initial ?? st.scale).y) } }
                }
                OptionalField(unit: "SY", value: scales { $0.initial?.y } ? nil : s.initial.map { $0.y * 100 }, placeholder: from.y * 100, decimals: 1, suffix: "%", mixed: scales { $0.initial?.y }) { v in
                    editScale("Starting Value") { s, st in s.initial = v.map { Vec2((s.initial ?? st.scale).x, $0 / 100) } }
                }
            }
        }
        .help("The scale it starts at. Empty starts from the layer's scale when the action begins.")
        StackedRow(label: s.mode == .to ? "To" : "By", menu: modeEntries(s.mode), swap: swap, accessory: {
            IconButton(icon: s.isLinked ? .link : .unlink, help: s.isLinked ? "Scales both ways together" : "Scales each way separately") {
                editScale("Link Scale") { s, _ in
                    s.isLinked.toggle()
                    if s.isLinked { s.end.y = s.end.x; s.initial = s.initial.map { Vec2($0.x, $0.x) } }
                }
            }
        }) {
            if s.isLinked {
                UnitField(icon: .scale, name: "Scale", value: s.end.x * 100, decimals: 1, suffix: "%", mixed: scales { $0.end.x }) { v in
                    editScale("Scale") { s, _ in s.end = Vec2(v / 100, v / 100) }
                }
            } else {
                UnitField(unit: "SX", value: s.end.x * 100, decimals: 1, suffix: "%", mixed: scales { $0.end.x }) { v in editScale("Scale") { s, _ in s.end.x = v / 100 } }
                UnitField(unit: "SY", value: s.end.y * 100, decimals: 1, suffix: "%", mixed: scales { $0.end.y }) { v in editScale("Scale") { s, _ in s.end.y = v / 100 } }
            }
        }
        .help(s.mode == .to ? "The scale it ends at." : "What it multiplies the starting scale by.")
    }

    private func editScale(_ name: String, _ change: @escaping (inout ScaleAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .scale(var s) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&s, state)
            a.spec = .scale(s)
        }
    }

    // MARK: Rotate

    @ViewBuilder private func rotate(_ r: RotateAction) -> some View {
        StackedRow(label: "From", accessory: { clearButton(r.initial != nil) { editRotate("Starting Value") { $0.initial = nil } } }) {
            OptionalField(icon: .angle, name: "Rotation", value: rotates { $0.initial } ? nil : r.initial, placeholder: inherited?.rotation ?? 0, decimals: 1, suffix: "°", mixed: rotates { $0.initial }) { v in
                editRotate("Starting Value") { $0.initial = v }
            }
        }
        .help("The angle it starts at. Empty starts from the layer's angle when the action begins.")
        StackedRow(label: r.mode == .to ? "To" : "By", menu: modeEntries(r.mode), swap: swap) {
            UnitField(icon: .angle, name: "Rotation", value: r.end, decimals: 1, suffix: "°", mixed: rotates { $0.end }) { v in editRotate("Rotate") { $0.end = v } }
        }
        .help(r.mode == .to ? "The angle it ends at. 720° spins twice." : "How far it turns. Negative turns anticlockwise.")
    }

    private func editRotate(_ name: String, _ change: @escaping (inout RotateAction) -> Void) {
        controller.editActions(name) { a in
            guard case .rotate(var r) = a.spec else { return }
            change(&r)
            a.spec = .rotate(r)
        }
    }

    // MARK: Skew

    @ViewBuilder private func skew(_ k: SkewAction) -> some View {
        let from = inherited?.skew ?? .zero
        StackedRow(label: "From", accessory: { clearButton(k.initial != nil) { editSkew("Starting Value") { k, _ in k.initial = nil } } }) {
            OptionalField(unit: "X", value: k.initial?.x, placeholder: from.x, decimals: 1, suffix: "°") { v in
                editSkew("Starting Value") { k, s in k.initial = v.map { Vec2($0, (k.initial ?? s.skew).y) } }
            }
            OptionalField(unit: "Y", value: k.initial?.y, placeholder: from.y, decimals: 1, suffix: "°") { v in
                editSkew("Starting Value") { k, s in k.initial = v.map { Vec2((k.initial ?? s.skew).x, $0) } }
            }
        }
        .help("The slant it starts at. Empty starts from the layer's slant when the action begins.")
        StackedRow(label: k.mode == .to ? "To" : "By", menu: modeEntries(k.mode), swap: swap) {
            UnitField(unit: "X", value: k.end.x, decimals: 1, suffix: "°") { v in editSkew("Skew") { k, _ in k.end.x = v } }
            UnitField(unit: "Y", value: k.end.y, decimals: 1, suffix: "°") { v in editSkew("Skew") { k, _ in k.end.y = v } }
        }
        .help("X slants its sides, so the bottom moves across; Y slants its top and bottom, so the right side moves down.")
    }

    private func editSkew(_ name: String, _ change: @escaping (inout SkewAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .skew(var k) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&k, state)
            a.spec = .skew(k)
        }
    }

    // MARK: Tilt

    @ViewBuilder private func tilt(_ t: TiltAction) -> some View {
        let from = inherited?.tilt ?? .none
        StackedRow(label: "From", accessory: { clearButton(t.initial != nil) { editTilt("Starting Value") { t, _ in t.initial = nil } } }) {
            OptionalField(unit: "X", value: t.initial?.x, placeholder: from.x, decimals: 1, suffix: "°") { v in
                editTilt("Starting Value") { t, s in t.initial = v.map { Tilt(x: $0, y: (t.initial ?? s.tilt).y, depth: t.end.depth) } }
            }
            OptionalField(unit: "Y", value: t.initial?.y, placeholder: from.y, decimals: 1, suffix: "°") { v in
                editTilt("Starting Value") { t, s in t.initial = v.map { Tilt(x: (t.initial ?? s.tilt).x, y: $0, depth: t.end.depth) } }
            }
        }
        .help("The tilt it starts at. Empty starts from the layer's tilt when the action begins.")
        StackedRow(label: t.mode == .to ? "To" : "By", menu: modeEntries(t.mode), swap: swap) {
            UnitField(unit: "X", value: t.end.x, decimals: 1, suffix: "°") { v in editTilt("Tilt") { t, _ in t.end.x = v } }
            UnitField(unit: "Y", value: t.end.y, decimals: 1, suffix: "°") { v in editTilt("Tilt") { t, _ in t.end.y = v } }
        }
        .help("X tips it back around a level line through its anchor, the top going away; Y turns it around an upright line, the right side going away. 180° shows its back.")
        // In a frame in 3D its camera sets the perspective.
        if controller.project.space3D(holding: action.targetLayerID) == nil {
        StackedRow(label: "Depth") {
            UnitField(value: t.end.depth, decimals: 0, suffix: "px", accepts: { $0 > 1 }) { v in
                editTilt("Depth") { t, _ in
                    t.end.depth = v
                    t.initial?.depth = v
                }
            }
        }
        .help("How far away it is seen from. Nearer makes the perspective stronger.")
        }
    }

    private func editTilt(_ name: String, _ change: @escaping (inout TiltAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .tilt(var t) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&t, state)
            a.spec = .tilt(t)
        }
    }

    // MARK: Template

    @ViewBuilder private func loops(_ t: TemplatePlay) -> some View {
        StackedRow(label: "Loops") {
            UnitField(value: t.loops, decimals: 0, accepts: { $0 >= 1 && $0 <= 1000 }) { v in
                controller.editActions("Loops") { a in
                    guard case .template(var play) = a.spec else { return }
                    play.loops = v.rounded()
                    a.spec = .template(play)
                }
            }
        }
        .help("How many times the template goes round in its bar. Stretching the bar slows it; it always ends where it began.")
    }

    // MARK: Template setting

    /// The settings the template can move, the one chosen, and its range.
    private var settingControls: [TemplateControl] {
        controller.project.layer(withID: action.targetLayerID)?.template.map { TemplateRecipes.animatable($0.kind) } ?? []
    }

    @ViewBuilder private func templateSetting(_ t: TemplateSettingAction) -> some View {
        let controls = settingControls
        let control = controls.first { $0.key == t.key }
        let (lo, hi, unit) = Self.range(of: control)
        let decimals = unit == .plain ? 2 : 0
        let suffix = unit == .percent ? "%" : unit == .degrees ? "°" : ""
        StackedRow(label: "Setting") {
            MenuLabel(title: control?.name ?? t.key, entries: controls.map { c in
                .item(c.name, checked: c.key == t.key) {
                    guard c.key != t.key else { return }
                    controller.editActions("Setting") { a in
                        guard case .templateSetting(var s) = a.spec, let state = controller.inheritedState(for: a) else { return }
                        let (lo, hi, _) = Self.range(of: c)
                        let now = state.template.settings[c.key] ?? lo
                        s.key = c.key
                        s.initial = nil
                        s.end = now < (lo + hi) / 2 ? min(now + (hi - lo) * 0.3, hi) : max(now - (hi - lo) * 0.3, lo)
                        a.spec = .templateSetting(s)
                    }
                }
            })
        }
        .help("Which of the template's settings it moves.")
        StackedRow(label: "From", accessory: { clearButton(t.initial != nil) { editSetting("Starting Value") { $0.initial = nil } } }) {
            OptionalField(value: t.initial, placeholder: inherited?.template.settings[t.key] ?? lo, decimals: decimals, suffix: suffix,
                          accepts: { $0 >= lo && $0 <= hi }) { v in
                editSetting("Starting Value") { $0.initial = v }
            }
        }
        .help("Where the setting starts. Empty starts from wherever it is when the action begins.")
        StackedRow(label: "To", swap: swap) {
            UnitField(value: t.end, decimals: decimals, suffix: suffix, accepts: { $0 >= lo && $0 <= hi }) { v in
                editSetting(control?.name ?? "Setting") { $0.end = v }
            }
        }
        .help(control?.help ?? "Where the setting ends.")
    }

    /// A setting's range and unit, from its control.
    private static func range(of control: TemplateControl?) -> (Double, Double, TemplateUnit) {
        if case .number(let lo, let hi, _, let unit)? = control?.kind { return (lo, hi, unit) }
        return (0, 100, .percent)
    }

    private func editSetting(_ name: String, _ change: @escaping (inout TemplateSettingAction) -> Void) {
        controller.editActions(name) { a in
            guard case .templateSetting(var t) = a.spec else { return }
            change(&t)
            a.spec = .templateSetting(t)
        }
    }

    // MARK: Bend

    @ViewBuilder private func bend(_ b: BendAction) -> some View {
        let from = inherited?.bend ?? .zero
        StackedRow(label: "From", accessory: { clearButton(b.initial != nil) { editBend("Starting Value") { b, _ in b.initial = nil } } }) {
            OptionalField(unit: "X", value: b.initial?.x, placeholder: from.x, decimals: 1, suffix: "°") { v in
                editBend("Starting Value") { b, s in b.initial = v.map { Vec2($0, (b.initial ?? s.bend).y) } }
            }
            OptionalField(unit: "Y", value: b.initial?.y, placeholder: from.y, decimals: 1, suffix: "°") { v in
                editBend("Starting Value") { b, s in b.initial = v.map { Vec2((b.initial ?? s.bend).x, $0) } }
            }
        }
        .help("The curve it starts at. Empty starts from the layer's bend when the action begins.")
        StackedRow(label: b.mode == .to ? "To" : "By", menu: modeEntries(b.mode), swap: swap) {
            UnitField(unit: "X", value: b.end.x, decimals: 1, suffix: "°") { v in editBend("Bend") { b, _ in b.end.x = v } }
            UnitField(unit: "Y", value: b.end.y, decimals: 1, suffix: "°") { v in editBend("Bend") { b, _ in b.end.y = v } }
        }
        .help("X curves it round an upright line, Y round a level one, each that much of a turn. Positive brings the middle forward.")
    }

    private func editBend(_ name: String, _ change: @escaping (inout BendAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .bend(var b) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&b, state)
            a.spec = .bend(b)
        }
    }

    // MARK: Depth

    @ViewBuilder private func depth(_ d: DepthAction) -> some View {
        StackedRow(label: "From", accessory: { clearButton(d.initial != nil) { editDepth("Starting Value") { $0.initial = nil } } }) {
            OptionalField(unit: "Z", value: d.initial, placeholder: inherited?.z ?? 0, decimals: 1, suffix: "px") { v in
                editDepth("Starting Value") { $0.initial = v }
            }
        }
        .help("The depth it starts at. Empty starts from the layer's Z when the action begins.")
        StackedRow(label: d.mode == .to ? "To" : "By", menu: modeEntries(d.mode), swap: swap) {
            UnitField(unit: "Z", value: d.end, decimals: 1, suffix: "px") { v in editDepth("Depth") { $0.end = v } }
        }
        .help(d.mode == .to ? "The depth it ends at: towards you, or away when negative." : "How far it comes towards you, or goes away when negative.")
    }

    private func editDepth(_ name: String, _ change: @escaping (inout DepthAction) -> Void) {
        controller.editActions(name) { a in
            guard case .depth(var d) = a.spec else { return }
            change(&d)
            a.spec = .depth(d)
        }
    }

    // MARK: Camera

    @ViewBuilder private func camera(_ c: CameraAction) -> some View {
        let from = inherited?.camera.space ?? Space3D()
        let isometric = from.isIsometric
        StackedRow(label: "From", accessory: { clearButton(c.initial != nil) { editCamera("Starting Value") { c, _ in c.initial = nil } } }) {
            cameraFields(c.initial, placeholder: from, isometric: isometric, first: true) { change in
                editCamera("Starting Value") { c, start in
                    var space = c.initial ?? start
                    change(&space)
                    c.initial = space
                }
            }
        }
        .help("The camera it starts from. Empty starts from the frame's camera when the action begins.")
        cameraFields(c.initial, placeholder: from, isometric: isometric, first: false) { change in
            editCamera("Starting Value") { c, start in
                var space = c.initial ?? start
                change(&space)
                c.initial = space
            }
        }
        StackedRow(label: "To", swap: swap) {
            cameraFields(c.end, placeholder: c.end, isometric: isometric, first: true) { change in
                editCamera("Camera") { c, _ in change(&c.end) }
            }
        }
        cameraFields(c.end, placeholder: c.end, isometric: isometric, first: false) { change in
            editCamera("Camera") { c, _ in change(&c.end) }
        }
    }

    /// The camera's numbers: its distance on the first row (left out when
    /// isometric, where it means nothing), then the rest, each row its own.
    /// Empty fields show `placeholder`'s values.
    @ViewBuilder private func cameraFields(_ space: Space3D?, placeholder: Space3D, isometric: Bool, first: Bool,
                                           _ set: @escaping (@escaping (inout Space3D) -> Void) -> Void) -> some View {
        if first {
            if isometric {
                Text("Isometric").font(ThemeFont.label).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                OptionalField(icon: .camera, name: "Camera distance", value: space?.distance, placeholder: placeholder.distance, decimals: 0,
                              suffix: "px", accepts: { $0 >= 1 }) { v in set { $0.distance = v ?? placeholder.distance } }
                    .help("How far in front of the frame the camera is. Nearer makes the perspective stronger.")
            }
        } else {
            if !isometric {
            HStack(spacing: Theme.space8) {
                OptionalField(unit: "X", name: "Vanishing point X", value: space.map { $0.vanishingPoint.x * 100 }, placeholder: placeholder.vanishingPoint.x * 100,
                              decimals: 0, suffix: "%") { v in set { $0.vanishingPoint.x = (v ?? placeholder.vanishingPoint.x * 100) / 100 } }
                    .help("Where across the frame the camera looks straight at")
                OptionalField(unit: "Y", name: "Vanishing point Y", value: space.map { $0.vanishingPoint.y * 100 }, placeholder: placeholder.vanishingPoint.y * 100,
                              decimals: 0, suffix: "%") { v in set { $0.vanishingPoint.y = (v ?? placeholder.vanishingPoint.y * 100) / 100 } }
                    .help("Where down the frame the camera looks straight at")
            }
            }
            HStack(spacing: Theme.space8) {
                OptionalField(unit: "X", name: "Orbit X", value: space?.orbit.x, placeholder: placeholder.orbit.x, decimals: 1,
                              suffix: "°") { v in set { $0.orbit.x = v ?? placeholder.orbit.x } }
                    .help("Tips the whole space about the frame's middle")
                OptionalField(unit: "Y", name: "Orbit Y", value: space?.orbit.y, placeholder: placeholder.orbit.y, decimals: 1,
                              suffix: "°") { v in set { $0.orbit.y = v ?? placeholder.orbit.y } }
                    .help("Turns the whole space about the frame's middle: 360° spins a ring once")
            }
            HStack(spacing: Theme.space8) {
                OptionalField(icon: .opacity, name: "Depth fade", value: space.map { $0.depthFade * 100 }, placeholder: placeholder.depthFade * 100,
                              decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    set { $0.depthFade = (v ?? placeholder.depthFade * 100) / 100 }
                }
                .help("Depth fade: how much fainter layers grow behind the frame")
                OptionalField(icon: .layerBlur, name: "Depth blur", value: space?.depthBlur, placeholder: placeholder.depthBlur, decimals: 1,
                              suffix: "px", accepts: { $0 >= 0 }) { v in set { $0.depthBlur = v ?? placeholder.depthBlur } }
                    .help("Depth blur: how much blurrier layers grow behind the frame")
            }
            HStack(spacing: Theme.space8) {
                OptionalField(icon: .flipHorizontal, name: "Backs", value: space.map { $0.backOpacity * 100 }, placeholder: placeholder.backOpacity * 100,
                              decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    set { $0.backOpacity = (v ?? placeholder.backOpacity * 100) / 100 }
                }
                .help("How strongly a layer shows with its back to the camera")
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func editCamera(_ name: String, _ change: @escaping (inout CameraAction, Space3D) -> Void) {
        controller.editActions(name) { a in
            guard case .camera(var c) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&c, state.camera.space ?? Space3D())
            a.spec = .camera(c)
        }
    }

    // MARK: Opacity

    @ViewBuilder private func opacity(_ o: OpacityAction) -> some View {
        StackedRow(label: "From", accessory: { clearButton(o.initial != nil) { editOpacity("Starting Value") { $0.initial = nil } } }) {
            OptionalField(value: opacities { $0.initial } ? nil : o.initial.map { $0 * 100 },
                          placeholder: (inherited?.opacity ?? 1) * 100,
                          suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }, mixed: opacities { $0.initial }) { v in
                editOpacity("Starting Value") { $0.initial = v.map { $0 / 100 } }
            }
        }
        .help("The opacity it starts at. Set it to fade a layer in from nothing, before the action begins.")
        StackedRow(label: "To", swap: swap) {
            UnitField(value: o.end * 100, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }, mixed: opacities { $0.end }) { v in
                editOpacity("Opacity") { $0.end = v / 100 }
            }
        }
    }

    private func editOpacity(_ name: String, _ change: @escaping (inout OpacityAction) -> Void) {
        controller.editActions(name) { a in
            guard case .opacity(var o) = a.spec else { return }
            change(&o)
            a.spec = .opacity(o)
        }
    }

    // MARK: Resize

    @ViewBuilder private func resize(_ r: ResizeAction) -> some View {
        let from = inherited?.size ?? Size2(0, 0)
        StackedRow(label: "From", accessory: { clearButton(r.initial != nil) { editResize("Starting Value") { r, _ in r.initial = nil } } }) {
            OptionalField(unit: "W", value: resizes { $0.initial?.width } ? nil : r.initial?.width, placeholder: from.width, accepts: { $0 >= 0 }, mixed: resizes { $0.initial?.width }) { v in
                editResize("Starting Value") { r, st in r.initial = v.map { Size2($0, (r.initial ?? st.size).height) } }
            }
            OptionalField(unit: "H", value: resizes { $0.initial?.height } ? nil : r.initial?.height, placeholder: from.height, accepts: { $0 >= 0 }, mixed: resizes { $0.initial?.height }) { v in
                editResize("Starting Value") { r, st in r.initial = v.map { Size2((r.initial ?? st.size).width, $0) } }
            }
        }
        .help("The size it starts at. Empty starts from the layer's size when the action begins.")
        StackedRow(label: "To", swap: swap, accessory: {
            IconButton(icon: r.isLinked ? .link : .unlink, help: r.isLinked ? "Keeps proportions: width and height change together"
                                                             : "Width and height change separately") {
                editResize("Link Size") { r, _ in r.isLinked.toggle() }
            }
        }) {
            UnitField(unit: "W", value: r.end.width, accepts: { $0 >= 0 }, mixed: resizes { $0.end.width }) { v in
                editResize("Resize") { r, _ in
                    if r.isLinked, r.end.width > 0 { r.end.height *= v / r.end.width }
                    r.end.width = v
                }
            }
            UnitField(unit: "H", value: r.end.height, accepts: { $0 >= 0 }, mixed: resizes { $0.end.height }) { v in
                editResize("Resize") { r, _ in
                    if r.isLinked, r.end.height > 0 { r.end.width *= v / r.end.height }
                    r.end.height = v
                }
            }
        }
        .help("The size it ends at. The layer grows and shrinks around its anchor.")
    }

    private func editResize(_ name: String, _ change: @escaping (inout ResizeAction, LayerState) -> Void) {
        controller.editActions(name) { a in
            guard case .resize(var r) = a.spec, let state = controller.inheritedState(for: a) else { return }
            change(&r, state)
            a.spec = .resize(r)
        }
    }

    // MARK: Hide/Show

    private func visibility(_ v: VisibilityAction) -> some View {
        SegmentRow(selection: v.isVisible, options: [false, true], title: { $0 ? "Show" : "Hide" }) { show in
            controller.editActions(show ? "Show" : "Hide") { a in
                a.spec = .visibility(VisibilityAction(isVisible: show))
                // A name the user never changed follows what it does.
                if a.name == "Hide" || a.name == "Show" || a.name == ActionKind.visibility.defaultName {
                    a.name = show ? "Show" : "Hide"
                }
            }
        }
        .help("Hides or shows the layer at the action's start. A Show brings back a layer that was hidden or faded out.")
    }

    // MARK: Z-Index

    private func zIndex(_ z: ZIndexAction) -> some View {
        StackedRow(label: "Z-Index") {
            UnitField(value: Double(z.index), decimals: 0, step: 1) { v in
                controller.editActions("Z-Index") { a in
                    guard case .zIndex(var z) = a.spec else { return }
                    z.index = Int(v.rounded())
                    a.spec = .zIndex(z)
                }
            }
        }
        .help("From its start, the layer is drawn in front of the layers beside it with a lower number and behind those with a higher one. Every layer is at 0; the same number keeps the layers panel's order.")
    }

    // MARK: Posterize Time

    private func posterize(_ p: PosterizeTime) -> some View {
        PosterizeRateFields(posterize: p, frameRate: controller.frameRate) { rate in
            controller.editActions("Posterize Time") { a in
                guard case .posterizeTime = a.spec else { return }
                a.spec = .posterizeTime(PosterizeTime(rate: rate).held)
            }
        }
    }

    // MARK: Shared

    /// Swaps From and To, where the action has both.
    private var swap: (() -> Void)? {
        guard let inherited, ActionGeometry.swappingEnds(action, from: inherited) != nil else { return nil }
        return { controller.swapActionEnds() }
    }

    /// To ends at a fixed value; By changes the starting value by an
    /// amount. Chosen from the end row's name.
    private func modeEntries(_ mode: ActionMode) -> [MenuEntry] {
        ActionMode.allCases.map { new in
            .item(new == .to ? "To" : "By", checked: new == mode) {
                guard new != mode else { return }
                controller.editActions("Change Mode") { a in
                    guard let state = controller.inheritedState(for: a) else { return }
                    a = ActionGeometry.switchingMode(a, to: new, from: state)
                }
            }
        }
    }

    /// Empties the starting value, so it inherits again. In the button
    /// column on the From row.
    @ViewBuilder private func clearButton(_ visible: Bool, _ action: @escaping () -> Void) -> some View {
        if visible {
            IconButton(icon: .close, help: "Start from wherever the layer is instead", action: action)
        }
    }
}
