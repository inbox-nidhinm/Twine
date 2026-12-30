import SwiftUI
import MotionModel
import MotionEditing
import MotionEvaluation
import Theme

/// The inspector for one selected layer: where it is, what shape it is, and
/// how it is painted, as designed. Every edit goes through the controller as
/// one undo step.
struct LayerInspector: View {
    let layer: Layer
    let controller: EditorController

    @State private var perCorner = false

    var body: some View {
        // A template's slot shows what it holds, and nothing else.
        if let slot = controller.templateSlot(layer.id) {
            TemplateSlotSection(slot: layer, template: slot.template, index: slot.index, controller: controller)
        } else {
            sections
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Sound has nowhere to be and nothing to show.
            if case .audio = layer.content {} else {
                positionSection
                PanelDivider()
                layoutSection
                if let setup = layer.template {
                    // A template sets its own camera.
                    PanelDivider()
                    TemplateSection(layer: layer, setup: setup, controller: controller)
                }
                PanelDivider()
                appearanceSection
            }
            if case .video(let v) = layer.content {
                PanelDivider()
                VideoSection(layer: layer, video: v, controller: controller)
            }
            if let model = layer.model {
                PanelDivider()
                ObjectSection(layer: layer, model: model, controller: controller)
            }
            switch layer.content {
            case .video where controller.project.hasSound(layer):
                // Only a clip with a sound track has a sound to set.
                PanelDivider()
                SoundSection(layer: layer, controller: controller)
            case .audio:
                SoundSection(layer: layer, controller: controller)
            default:
                EmptyView()
            }
            if case .shape(let shape) = layer.content {
                PanelDivider()
                FillSection(layer: layer, shape: shape, controller: controller)
                PanelDivider()
                StrokeSection(layer: layer, shape: shape, controller: controller)
            }
            if case .text(let text) = layer.content {
                PanelDivider()
                TextSection(layers: [layer], controller: controller)
                PanelDivider()
                TextFillSection(layers: [layer], controller: controller)
                PanelDivider()
                TextStrokeSection(layer: layer, text: text, controller: controller)
            }
            if layer.isFrame, let look = layer.look {
                PanelDivider()
                FillSection(layer: layer, shape: look, controller: controller)
                PanelDivider()
                StrokeSection(layer: layer, shape: look, controller: controller)
            }
            // Every colour inside a group or frame, as Figma lists them.
            if layer.isGroup && layer.template == nil {
                SelectionColorsSection(ids: [layer.id], controller: controller)
            }
            PanelDivider()
            EffectsSection(layer: layer, controller: controller)
            // Masks are made from the layers' right-click menu, as in Figma;
            // a mask says so here, where it can stop being one.
            if layer.isMask {
                PanelDivider()
                MaskSection(layer: layer, controller: controller)
            } else if let object = controller.project.mask(over: layer.id)?.model {
                MaskSurfaceSection(layer: layer, object: object.mediaID, controller: controller)
            }
            if layer.isGuide {
                PanelDivider()
                HeaderRow(title: "Guide") {
                    IconButton(icon: .minus, help: "Remove guide") { controller.perform(.setGuide([layer.id], false)) }
                }
                .sectionPadding()
            }
            PanelDivider()
        }
    }

    private var t: Transform { layer.transform }

    /// Figma's blend modes, in its groups.
    private func blendEntries() -> [MenuEntry] {
        var entries: [MenuEntry] = []
        for (i, group) in BlendMode.groups.enumerated() {
            if i > 0 { entries.append(.separator) }
            entries += group.map { mode in
                .item(mode.title, checked: mode == layer.blendMode) {
                    controller.edit(layer.id) { $0.blendMode = mode }
                }
            }
        }
        return entries
    }

    // MARK: Position

    /// Where the layer sits: lined up with the composition, its place, and,
    /// from the button beside it, the point it turns about. Its turn is in
    /// Layout, beside its corners.
    private var positionSection: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Position") {}
            AlignRow(controller: controller)
            Group {
                HStack(spacing: Theme.space8) {
                    number("X", name: "X position", t.position.x) { l, v in
                        l.transform.position = Vec2(v, l.transform.position.y)
                    }
                    number("Y", name: "Y position", t.position.y) { l, v in
                        l.transform.position = Vec2(l.transform.position.x, v)
                    }
                }
                .rowButton { AnchorButton(layer: layer, controller: controller) }
                // Z shows in a frame in 3D, and wherever one is set.
                if t.z != 0 || controller.project.space3D(holding: layer.id) != nil {
                    HStack(spacing: Theme.space8) {
                        number("Z", name: "Z position", t.z) { l, v in l.transform.z = v }
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                    .holdsButtonColumn()
                }
            }
            .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }

    // MARK: Layout

    /// How big the layer is and what shape: its size, its scale, its
    /// corners or points, and for a group or frame, whether it clips.
    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Layout") {}
            Group {
                // A group's size is only where it was made; a frame's is its own.
                if !layer.isGroup || layer.isFrame {
                    HStack(spacing: Theme.space8) {
                        number("W", layer.size.width, accepts: { $0 >= 0 }) { l, v in l = l.resized(toWidth: v) }
                        number("H", layer.size.height, accepts: { $0 >= 0 }) { l, v in l = l.resized(toHeight: v) }
                    }
                    .rowButton { widthHeightLink }
                }
                scaleRow
                // The turn, beside the corners where the shape has them.
                if let geometry = layer.look?.geometry { shapeFields(geometry) } else { rotationAlone }
                if case .group(let group) = layer.content {
                    CheckRow(label: "Clip content", isOn: group.clipsContent) {
                        controller.edit(layer.id) { l in
                            if case .group(var g) = l.content {
                                g.clipsContent.toggle()
                                l.content = .group(g)
                            }
                        }
                    }
                }
            }
            .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }

    /// Keeps width and height in proportion. Text sets its own height, so it
    /// has none.
    @ViewBuilder private var widthHeightLink: some View {
        if case .text = layer.content {
            EmptyView()
        } else {
            IconButton(icon: layer.keepsProportions ? .link : .unlink,
                       help: layer.keepsProportions ? "Keeps proportions: width and height change together"
                                                    : "Width and height change separately") {
                controller.edit(layer.id) { l in l.keepsProportions.toggle() }
            }
        }
    }

    private var rotationField: some View {
        UnitField(icon: .angle, name: "Rotation", value: t.rotation, decimals: 1, suffix: "°") { v in
            controller.edit(layer.id) { l in l.transform.rotation = v }
        }
    }

    /// The turn in half a row, where the shape has no corners to sit beside.
    private var rotationAlone: some View {
        HStack(spacing: Theme.space8) {
            rotationField
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
        }
        // As wide as SX, above it, which has its link in the column.
        .holdsButtonColumn()
    }

    private var rotationAndRadius: some View {
        HStack(spacing: Theme.space8) {
            rotationField
            cornerRadiusField
        }
    }

    /// Both ways always, with their own link in the column.
    private var scaleRow: some View {
        let scale = t.scale
        return HStack(spacing: Theme.space8) {
            UnitField(unit: "SX", value: scale.x * 100, decimals: 1, suffix: "%") { v in
                controller.edit(layer.id) { l in
                    let s = l.transform.scale
                    let y = l.transform.isScaleLinked ? (s.x != 0 ? s.y / s.x * v / 100 : v / 100) : s.y
                    l.transform.scale = Vec2(v / 100, y)
                }
            }
            UnitField(unit: "SY", value: scale.y * 100, decimals: 1, suffix: "%") { v in
                controller.edit(layer.id) { l in
                    let s = l.transform.scale
                    let x = l.transform.isScaleLinked ? (s.y != 0 ? s.x / s.y * v / 100 : v / 100) : s.x
                    l.transform.scale = Vec2(x, v / 100)
                }
            }
        }
        .rowButton {
            IconButton(icon: t.isScaleLinked ? .link : .unlink,
                       help: t.isScaleLinked ? "Scales both ways together" : "Scales each way separately") {
                controller.edit(layer.id) { l in l.transform.isScaleLinked.toggle() }
            }
        }
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Appearance") {}
            BlendOpacityRow(blend: layer.blendMode.title, entries: blendEntries,
                            opacity: layer.opacity, isGroup: layer.isGroup) { v in
                controller.edit(layer.id) { $0.opacity = v }
            }
            .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }


    // MARK: Shape

    @ViewBuilder private func shapeFields(_ geometry: ShapeGeometry) -> some View {
        switch geometry {
        case .rectangle(let radii):
            let r = radii
            VStack(alignment: .leading, spacing: Theme.space8) {
                rotationAndRadius
                .rowButton {
                    IconButton(icon: .corners, help: perCorner ? "One radius for every corner" : "A radius for each corner") {
                        perCorner.toggle()
                    }
                }
                if perCorner || !r.isUniform {
                    HStack(spacing: Theme.space8) {
                        corner(.cornerTopLeft, r.topLeft) { c, v in c.topLeft = v }
                        corner(.cornerTopRight, r.topRight) { c, v in c.topRight = v }
                    }
                    HStack(spacing: Theme.space8) {
                        corner(.cornerBottomLeft, r.bottomLeft) { c, v in c.bottomLeft = v }
                        corner(.cornerBottomRight, r.bottomRight) { c, v in c.bottomRight = v }
                    }
                }
                if perCorner || r.smoothing > 0 {
                    LabeledRow(label: "Smoothing") {
                        UnitField(value: r.smoothing * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                            guard case .rectangle(var radii) = layer.shapeGeometry else { return }
                            radii.smoothing = v / 100
                            setRadii(radii)
                        }
                    }
                    .accessibilityLabel("Corner smoothing")
                }
            }
        case .polygon(let sides, let corner):
            VStack(alignment: .leading, spacing: Theme.space8) {
                rotationAndRadius
                UnitField(icon: .polygon, name: "Sides", value: Double(sides), step: 0.2, accepts: { $0 >= 3 && $0 <= 60 }) { v in
                    setGeometry(.polygon(sides: Int(v.rounded()), cornerRadius: corner))
                }
            }
        case .star(let points, let inner, let corner):
            VStack(alignment: .leading, spacing: Theme.space8) {
                rotationAndRadius
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .star, name: "Points", value: Double(points), step: 0.2, accepts: { $0 >= 3 && $0 <= 60 }) { v in
                        setGeometry(.star(points: Int(v.rounded()), innerRadius: inner, cornerRadius: corner))
                    }
                    UnitField(icon: .innerRadius, name: "Inner radius", value: inner * 100, decimals: 1, suffix: "%", accepts: { $0 >= 0 }) { v in
                        setGeometry(.star(points: points, innerRadius: v / 100, cornerRadius: corner))
                    }
                }
            }
        case .ellipse(let arc):
            rotationAlone
            // One joined field, as Figma has it: where the slice starts, how
            // much of a full turn it sweeps, and the hole in the middle.
            JoinedFields {
                UnitField(icon: .arc, name: "Arc start", corner: 0, value: arc.start, decimals: 1, suffix: "°") { v in
                    setGeometry(.ellipse(arc: EllipseArc(start: v, end: v + (arc.end - arc.start), innerRadius: arc.innerRadius)))
                }
                UnitField(corner: 0, value: (arc.end - arc.start) / 360 * 100, decimals: 2, suffix: "%",
                          accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    setGeometry(.ellipse(arc: EllipseArc(start: arc.start, end: arc.start + v / 100 * 360, innerRadius: arc.innerRadius)))
                }
                .frame(width: 62)
                .tip("Sweep")
                UnitField(corner: 0, value: arc.innerRadius * 100, decimals: 1, suffix: "%", accepts: { $0 >= 0 && $0 < 100 }) { v in
                    setGeometry(.ellipse(arc: EllipseArc(start: arc.start, end: arc.end, innerRadius: v / 100)))
                }
                .frame(width: 48)
                .tip("Ratio")
            }
        case .path:
            rotationAndRadius
        case .line:
            rotationAlone
        }
    }

    /// The points picked on this layer's points, nil when none are.
    private var pickedRefs: Set<PointRef>? {
        guard let picked = controller.editor.pickedPoints, picked.layerID == layer.id else { return nil }
        return picked.refs
    }

    /// One radius for the corners: the picked points' while some are
    /// picked, else every corner's. Where they differ, the largest shows
    /// dimmed, and typing sets them all.
    private var cornerRadiusField: some View {
        let refs = pickedRefs
        var radii = CornerEditing.radii(of: layer, at: refs)
        if radii.isEmpty, case .rectangle(let r)? = layer.look?.geometry {
            // A frame's corners.
            radii = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]
        }
        let shared = radii.allSatisfy { $0 == radii.first } ? radii.first : nil
        return OptionalField(icon: .cornerTopLeft, name: "Corner radius", tips: false, value: shared, placeholder: radii.max() ?? 0, decimals: 1,
                             accepts: { $0 >= 0 }) { v in
            guard let v else { return }
            if CornerEditing.hasCorners(layer) {
                controller.setCornerRadius(v, of: layer.id, at: refs)
            } else {
                setRadii(CornerRadii(all: v))
            }
        }
    }

    private func corner(_ icon: Icon, _ value: Double, _ set: @escaping (inout CornerRadii, Double) -> Void) -> some View {
        UnitField(icon: icon, name: Self.cornerName(icon), tips: false, value: value, decimals: 1, accepts: { $0 >= 0 }) { v in
            guard case .rectangle(let radii) = layer.shapeGeometry else { return }
            var r = radii
            set(&r, v)
            setRadii(r)
        }
    }

    private static func cornerName(_ icon: Icon) -> String {
        switch icon {
        case .cornerTopLeft: "Top left"
        case .cornerTopRight: "Top right"
        case .cornerBottomLeft: "Bottom left"
        default: "Bottom right"
        }
    }

    private func setRadii(_ r: CornerRadii) {
        guard case .rectangle = layer.shapeGeometry else { return }
        setGeometry(.rectangle(cornerRadii: r))
    }

    private func setGeometry(_ geometry: ShapeGeometry) {
        controller.edit(layer.id) { l in
            if var s = l.look {
                s.geometry = geometry
                l.look = s
            }
        }
    }

    // MARK: Helpers

    private func number(_ unit: String, name: String = "", _ value: Double, accepts: @escaping (Double) -> Bool = { _ in true },
                        _ set: @escaping (inout Layer, Double) -> Void) -> some View {
        UnitField(unit: unit, name: name, value: value, decimals: 1, accepts: accepts) { v in
            controller.edit(layer.id) { l in set(&l, v) }
        }
    }
}

// MARK: - Anchor

extension Layer {
    /// Where the anchor sits as fractions of the box, when it is on one of
    /// the nine points the picker offers.
    var anchorFraction: (Double, Double)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let fx = transform.anchor.x / size.width, fy = transform.anchor.y / size.height
        func snapped(_ f: Double) -> Double? { [0, 0.5, 1].first { abs($0 - f) < 1e-6 } }
        guard let x = snapped(fx), let y = snapped(fy) else { return nil }
        return (x, y)
    }

    /// Moves the anchor, not the layer: its position follows, so it stays
    /// where it is drawn.
    mutating func moveAnchor(to target: Vec2) {
        let old = Affine.layer(position: transform.position, anchor: transform.anchor,
                               scale: transform.scale, rotation: transform.rotation, skew: transform.skew)
        transform.anchor = target
        transform.position = old.apply(target)
    }
}

/// The anchor in the button column beside X and Y (26 November 2026; a box
/// of nine points across half the panel before): nine dots, the anchor's
/// lit, which raise the picker on a card.
private struct AnchorButton: View {
    let layer: Layer
    let controller: EditorController

    @Environment(MenuHost.self) private var menus
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    private let fractions: [Double] = [0, 0.5, 1]

    var body: some View {
        let chosen = layer.anchorFraction
        Button {
            let id = layer.id
            // Under the button, its right edge on the button's.
            menus.showPopup(at: CGPoint(x: frame.maxX - Theme.anchorCard, y: frame.maxY + Theme.space4)) {
                AnchorCard(layerID: id, controller: controller)
            }
        } label: {
            VStack(spacing: Theme.space3) {
                ForEach(fractions, id: \.self) { fy in
                    HStack(spacing: Theme.space3) {
                        ForEach(fractions, id: \.self) { fx in
                            Circle()
                                .fill(chosen.map { $0.0 == fx && $0.1 == fy } ?? false ? Theme.inkPrimary
                                      : hovering ? Theme.inkSecondary : Theme.inkTertiary)
                                .frame(width: Theme.anchorDot, height: Theme.anchorDot)
                        }
                    }
                }
            }
            .frame(width: Theme.control, height: Theme.control)
            .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(hovering ? Theme.fillHighlight : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .tip("Anchor point")
        .accessibilityLabel("Anchor")
    }
}

/// The nine anchor points on a card, reading the layer afresh so the lit
/// point follows each pick.
private struct AnchorCard: View {
    let layerID: UUID
    let controller: EditorController

    var body: some View {
        PopupCard(title: "Anchor", width: Theme.anchorCard) {
            if let layer = controller.project.layer(withID: layerID) {
                AnchorPicker(chosen: layer.anchorFraction) { fx, fy in
                    controller.edit(layerID) { l in l.moveAnchor(to: Vec2(l.size.width * fx, l.size.height * fy)) }
                }
            }
        }
    }
}

/// The nine places an anchor can go, as a small box: its corners, the
/// middles of its edges and its centre. The chosen one is filled; an anchor
/// dragged anywhere else on the canvas leaves none chosen.
struct AnchorPicker: View {
    /// Fractions of the box across and down, nil when the anchor is
    /// elsewhere.
    let chosen: (Double, Double)?
    let pick: (Double, Double) -> Void

    private let fractions: [Double] = [0, 0.5, 1]
    /// Each point's clickable box. The columns sit at the tray's edges, so
    /// the points are inset only by half a box and the tray's padding.
    private let cell = CGSize(width: 20, height: 14)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(fractions, id: \.self) { fy in
                HStack(spacing: 0) {
                    ForEach(fractions, id: \.self) { fx in
                        if fx > 0 { Spacer(minLength: 0) }
                        AnchorDot(isChosen: chosen.map { $0.0 == fx && $0.1 == fy } ?? false,
                                  name: "\(fy == 0 ? "Top" : fy == 1 ? "Bottom" : "Middle") \(fx == 0 ? "left" : fx == 1 ? "right" : "centre")") { pick(fx, fy) }
                            .frame(width: cell.width, height: cell.height)
                    }
                }
            }
        }
        .padding(Theme.menuPad)
        .frame(maxWidth: .infinity)
        .fieldGround()
    }
}

private struct AnchorDot: View {
    let isChosen: Bool
    /// Where it puts the anchor, for its tooltip and VoiceOver.
    let name: String
    let pick: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            Circle()
                .fill(isChosen ? Theme.inkPrimary : hovering ? Theme.inkSecondary : Theme.inkTertiary)
                .frame(width: isChosen ? 7 : 5, height: isChosen ? 7 : 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .tip(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: - Appearance

/// How a layer mixes with what is behind it and how much of it shows, side
/// by side, as Figma has them. For one layer or several.
struct BlendOpacityRow: View {
    let blend: String
    let entries: () -> [MenuEntry]
    let opacity: Double
    var isGroup = false
    /// Several layers of different opacity: the field reads Mixed.
    var mixedOpacity = false
    /// 0 to 1.
    let setOpacity: (Double) -> Void

    var body: some View {
        HStack(spacing: Theme.space8) {
            MenuField(value: blend, entries: entries, height: Theme.control)
                .tip("Blend mode")
            UnitField(value: opacity * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 },
                      mixed: mixedOpacity) { v in
                setOpacity(v / 100)
            }
            .frame(width: Theme.labelWidth)
            .tip("Opacity")
        }
    }
}

// MARK: - Sound

/// A layer's Sound section when it has a sound (a sound, or a video with a
/// sound track), for Animate's inspector too, the user's choice on 29
/// September 2026: the level every Volume action starts from. With `bars`,
/// the selected Play bars, it is their own level (18 December 2026).
struct LayerSoundSection: View {
    let layer: Layer
    var bars: [Action] = []
    let controller: EditorController

    var body: some View {
        if controller.project.hasSound(layer) {
            SoundSection(layer: layer, bars: bars, controller: controller)
        }
    }
}

/// A video's or a sound's level, for preview and export alike: the layer's,
/// which all its Play bars take, or with `bars` those bars' own, so copies
/// of a bar on one layer can each be heard at a level of their own
/// (`SoundLevels`).
private struct SoundSection: View {
    let layer: Layer
    var bars: [Action] = []
    let controller: EditorController

    private var level: Double {
        let project = controller.project
        if let bar = bars.first, let own = SoundLevels.level(of: bar, in: project) { return own }
        return SoundLevels.level(of: layer, in: project) ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Sound") {}
            SliderRow(label: "Volume", value: level * 100, range: 0...100, readout: { "\(Int($0.rounded()))%" },
                      onChange: { v in
                          // There is no mute button (the user asked for the
                          // slider alone), so moving it brings back a sound
                          // muted before.
                          let project = controller.project
                          let command = bars.isEmpty
                              ? SoundLevels.setting(v / 100, onLayer: layer.id, in: project)
                              : SoundLevels.setting(v / 100, onBars: Set(bars.map(\.id)), in: project)
                          if let command { controller.update(command) }
                      },
                      onBegin: { controller.begin("Volume") },
                      onEnd: { controller.end() })
                .opacity(layer.content.sound?.isMuted == true ? 0.4 : 1)
                .help(bars.isEmpty ? "The level of every Play bar of this sound" : "The level of the selected Play bar")
                .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }
}

// MARK: - Fill

struct FillSection: View {
    let layer: Layer
    let shape: ShapeContent
    let controller: EditorController
    /// The other selected layers, whose fills are changed with this one's
    /// (26 November 2026). While every layer has the same fills, the rows
    /// are the first layer's and each edit goes to that fill of every
    /// layer; while they differ, the section reads Mixed and + puts one
    /// fill in place of them all, as in Figma.
    var others: [Layer] = []

    private var isMixed: Bool {
        guard !others.isEmpty else { return false }
        // A picture is one layer's own: its crop and its file.
        if shape.fills.contains(where: { $0.paint.isImage }) { return true }
        return others.contains { other in
            guard let fills = other.look?.fills, fills.count == shape.fills.count else { return true }
            return zip(fills, shape.fills).contains { $0.paint != $1.paint || $0.isEnabled != $1.isEnabled || $0.blendMode != $1.blendMode }
        }
    }

    var body: some View {
        let mixed = isMixed
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Fill") {
                IconButton(icon: .plus, help: mixed ? "Replace the different fills with one"
                                                    : shape.fills.isEmpty ? "Add a fill" : "Add a fill on top") {
                    editShape { s in
                        if mixed {
                            s.fills = [Fill(paint: .color(LayerFactory.defaultFill))]
                        } else {
                            // The first in the shape's own grey; another, a
                            // see-through black over what is there.
                            s.fills.append(Fill(paint: .color(s.fills.isEmpty ? LayerFactory.defaultFill : RGBA(0, 0, 0, 0.2))))
                        }
                    }
                }
            }
            if mixed {
                MixedRow().gridBody()
            } else {
                // Every fill, the top one (the one a Colour action changes)
                // first, as the layers panel lists layers (4 October 2026;
                // only the top one showed before).
                ForEach(Array(shape.fills.enumerated()).reversed(), id: \.element.id) { index, fill in
                    fillRows(fill, index: index)
                        .gridBody()
                }
            }
        }
        .sectionPadding(empty: shape.fills.isEmpty && !mixed)
    }

    private func fillRows(_ fill: Fill, index i: Int) -> some View {
        // One row a fill, as Figma has it: its kind and its colours are set
        // on the card its swatch raises.
        PaintRow(layer: layer, target: .fill(fill.id), paint: fill.paint, isEnabled: fill.isEnabled, controller: controller,
                 others: others.map(\.id),
                 toggle: { editShape { s in if s.fills.indices.contains(i) { s.fills[i].isEnabled.toggle() } } },
                 remove: { editShape { s in if s.fills.indices.contains(i) { s.fills.remove(at: i) } } })
    }

    private func editShape(_ change: (inout ShapeContent) -> Void) {
        controller.editLooks([layer.id] + others.map(\.id), change)
    }
}

/// What a section reads while the selected layers' fills or strokes differ.
struct MixedRow: View {
    var body: some View {
        Text(UnitField.mixedText)
            .font(ThemeFont.label)
            .foregroundStyle(Theme.inkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Theme.control)
    }
}

extension EditorController {
    /// Changes the look of each of these layers the same way, as they are
    /// in the project now, as one undo step. Layers with no look are left.
    func editLooks(_ ids: [UUID], _ change: (inout ShapeContent) -> Void) {
        let edited = freshLayers(ids).compactMap { layer -> Layer? in
            guard var look = layer.look else { return nil }
            var l = layer
            change(&look)
            l.look = look
            return l
        }
        guard !edited.isEmpty else { return }
        perform(layerUpdate(edited))
    }
}

// MARK: - Pictures and video

/// A picture fill: the picture, Replace, how it fills the shape, its turn,
/// and for tiles, their size.
/// A picture fill's colour adjustments, each as Figma shows it: -100 to 100.
private struct PictureAdjustSettings: View {
    let layerID: UUID
    let controller: EditorController

    var body: some View {
        if let layer = controller.project.layer(withID: layerID), let paint = layer.picture?.paint {
            let adjust = paint.adjust ?? ImageAdjust()
            VStack(alignment: .leading, spacing: Theme.space8) {
                if paint.mode == .crop {
                    LabeledRow(label: "Angle") {
                        UnitField(value: paint.angle ?? 0, decimals: 1, suffix: "°", accepts: { $0 >= -360 && $0 <= 360 }) { v in
                            let edited = PictureEditing.editingPicture(layer) { $0.angle = v == 0 ? nil : v }
                            controller.perform(.batch([.updateLayers([edited])], name: "Picture Angle"))
                        }
                    }
                }
                ForEach(ImageAdjust.settings, id: \.name) { s in
                    LabeledRow(label: s.name) {
                        UnitField(value: adjust[keyPath: s.key] * 100, decimals: 0, accepts: { $0 >= -100 && $0 <= 100 }) { v in
                            var next = adjust
                            next[keyPath: s.key] = v / 100
                            let edited = PictureEditing.editingPicture(layer) { $0.adjust = next.held.isNone ? nil : next.held }
                            controller.perform(.batch([.updateLayers([edited])], name: s.name))
                        }
                    }
                }
            }
        }
    }

}

struct PictureFields: View {
    let layer: Layer
    let paint: MotionModel.ImagePaint
    let controller: EditorController
    @Environment(MenuHost.self) private var menus
    @State private var settingsFrame = CGRect.zero

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HStack(alignment: .top, spacing: Theme.space8) {
                PictureWell(image: controller.preview(of: paint.mediaID), turns: paint.turns)
                VStack(alignment: .leading, spacing: Theme.space6) {
                    MenuField(value: paint.mode.title, entries: {
                        ImageScaleMode.allCases.map { mode in
                            .item(mode.title, checked: mode == paint.mode) { controller.setPictureMode(layer.id, mode) }
                        }
                    }, height: Theme.control)
                    .tip("Picture fit")
                    .rowButton {
                        IconButton(icon: .rotate, help: "Rotate picture") { controller.turnPicture(layer.id) }
                    }
                    PanelButton(title: "Replace…") { controller.replaceMedia(of: layer.id) }
                        .rowButton {
                            IconButton(icon: .settings, help: "Colour adjustments") {
                                // Beside the inspector, towards the canvas, level with the button.
                                let inspectorLeft = settingsFrame.maxX + Theme.panelPad - Theme.panelWidth
                                menus.showPopup(at: CGPoint(x: inspectorLeft - Theme.floatGap - Theme.cardWidth,
                                                            y: settingsFrame.minY - 40)) {
                                    PopupCard(title: "Adjust", width: Theme.cardWidth) {
                                        PictureAdjustSettings(layerID: layer.id, controller: controller)
                                    }
                                }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsFrame = $0 }
                        }
                }
            }
            if paint.mode == .tile {
                LabeledRow(label: "Scale") {
                    UnitField(value: paint.tileScale * 100, decimals: 1, suffix: "%", accepts: { $0 > 0 }) { v in
                        edit("Tile Scale") { $0.tileScale = v / 100 }
                    }
                    .accessibilityLabel("Tile size")
                }
            }
            LabeledRow(label: "Opacity") {
                UnitField(value: paint.opacity * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    edit("Image Opacity") { $0.opacity = v / 100 }
                }
                .accessibilityLabel("Opacity")
            }
        }
    }

    private func edit(_ name: String, _ change: (inout MotionModel.ImagePaint) -> Void) {
        let edited = PictureEditing.editingPicture(layer, change)
        controller.perform(.batch([.updateLayers([edited])], name: name))
    }
}

/// A picture or a video's first frame, small, the way round it is shown.
struct PictureWell: View {
    let image: CGImage?
    var turns = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusControl)
        ZStack {
            Checkerboard(cell: Theme.pictureWell / 8)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .rotationEffect(.degrees(Double(turns) * 90))
            }
        }
        .frame(width: Theme.pictureWell, height: Theme.pictureWell)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.edge, lineWidth: Theme.hairline))
    }
}

/// A video's frames in its box, and Replace.
private struct VideoSection: View {
    let layer: Layer
    let video: VideoContent
    let controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Video") {}
            HStack(alignment: .top, spacing: Theme.space8) {
                PictureWell(image: controller.preview(of: video.mediaID))
                VStack(alignment: .leading, spacing: Theme.space6) {
                    SegmentRow(selection: video.fit, options: VideoFit.allCases, title: { $0.title }) { fit in
                        controller.edit(layer.id) { l in
                            if case .video(var v) = l.content {
                                v.fit = fit
                                l.content = .video(v)
                            }
                        }
                    }
                    .tip("Video fit")
                    PanelButton(title: "Replace…") { controller.replaceMedia(of: layer.id) }
                }
            }
            .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }
}

// MARK: - 3D object

/// How the object is turned as designed, and its file, with Depth and Light
/// behind the settings button (the user's request, 30 December 2026).
private struct ObjectSection: View {
    let layer: Layer
    let model: ModelContent
    let controller: EditorController
    @Environment(MenuHost.self) private var menus
    @State private var settingsFrame = CGRect.zero

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "3D object") {}
            Group {
                JoinedFields {
                    turn(.x)
                    turn(.y)
                    turn(.z)
                }
                // A mask that counts only what it covers has no colour to show.
                if !layer.isMask || layer.masksByLuminance { colorRows }
                PanelButton(title: "Replace…") { controller.replaceMedia(of: layer.id) }
                    .rowButton {
                        IconButton(icon: .settings, help: "3D object settings") {
                            // Beside the inspector, towards the canvas, level with the button.
                            let inspectorLeft = settingsFrame.maxX + Theme.panelPad - Theme.panelWidth
                            menus.showPopup(at: CGPoint(x: inspectorLeft - Theme.floatGap - Theme.cardWidth,
                                                        y: settingsFrame.minY - 40)) {
                                PopupCard(title: "3D object", width: Theme.cardWidth) {
                                    ObjectSettings(layerID: layer.id, controller: controller)
                                }
                            }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsFrame = $0 }
                    }
            }
            .gridBody()
        }
        .padding(.bottom, Theme.panelPad)
    }

    /// The file's own colours, or one over them all.
    @ViewBuilder private var colorRows: some View {
        LabeledRow(label: "Colour") {
            SegmentRow(selection: model.color != nil, options: [false, true], title: { $0 ? "Custom" : "Original" }) { custom in
                guard custom != (model.color != nil) else { return }
                controller.edit(layer.id) { $0.model?.color = custom ? .white : nil }
            }
        }
        if let color = model.color {
            HStack(spacing: Theme.space6) {
                ColorWell(color: color, size: Theme.control, onChange: { c in
                    guard var now = controller.project.layer(withID: layer.id) else { return }
                    now.model?.color = c.solid
                    controller.update([now])
                }, onBegin: { controller.begin("Colour") }, onEnd: { controller.end() })
                HexField(color: color) { c in controller.edit(layer.id) { $0.model?.color = c.solid } }
            }
        }
    }

    private func turn(_ axis: TurnAxis) -> some View {
        // No degree sign: three in a row have no room for it.
        UnitField(unit: axis.name, name: "Turn \(axis.name)", corner: 0, tight: true, value: model.turn[keyPath: axis.path], decimals: 1,
                  step: ScrubSurface.step(for: "°")) { v in
            controller.edit(layer.id) { $0.model?.turn[keyPath: axis.path] = v }
        }
    }
}

/// The card the 3D object section's settings button raises: Depth and the
/// light. It reads the layer afresh, so it follows every edit while it is up.
private struct ObjectSettings: View {
    let layerID: UUID
    let controller: EditorController

    var body: some View {
        if let model = controller.project.layer(withID: layerID)?.model {
            // The name a Tilt action has for the same thing. In a 3D frame
            // it is the frame's camera's to say, as a tilt's is.
            if controller.project.space3D(holding: layerID) == nil {
                LabeledRow(label: "Depth") {
                    UnitField(value: model.perspective * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                        controller.edit(layerID) { $0.model?.perspective = v / 100 }
                    }
                    .accessibilityLabel("Depth")
                }
            }
            LabeledRow(label: "Light") {
                HStack(spacing: Theme.space8) {
                    UnitField(value: model.light.angle, decimals: 0, suffix: "°") { v in
                        controller.edit(layerID) { $0.model?.light.angle = v }
                    }
                    .tip("Light angle")
                    UnitField(value: model.light.height, decimals: 0, suffix: "°", accepts: { $0 >= 0 && $0 <= 90 }) { v in
                        controller.edit(layerID) { $0.model?.light.height = v }
                    }
                    .tip("Light height")
                }
            }
        }
    }
}

private extension RGBA {
    /// With nothing showing through: an object's opacity is its layer's.
    var solid: RGBA {
        var c = self
        c.a = 1
        return c
    }
}

/// The three ways a 3D object turns. In Design their fields share one box;
/// a Rotate 3D action's go X and Y in one row and Z under X, as the swap
/// button beside them leaves three no room for a whole turn's number.
struct TurnAxis: Sendable {
    let name: String
    let path: WritableKeyPath<Turn3D, Double> & Sendable

    static let x = TurnAxis(name: "X", path: \.x), y = TurnAxis(name: "Y", path: \.y), z = TurnAxis(name: "Z", path: \.z)
}

// MARK: - Stroke

struct StrokeSection: View {
    let layer: Layer
    let shape: ShapeContent
    let controller: EditorController
    /// The other selected layers, as `FillSection.others`.
    var others: [Layer] = []

    private var isMixed: Bool {
        guard !others.isEmpty else { return false }
        return others.contains { other in
            guard let strokes = other.look?.strokes, strokes.count == shape.strokes.count else { return true }
            return zip(strokes, shape.strokes).contains { a, b in
                a.paint != b.paint || a.isEnabled != b.isEnabled || a.width != b.width || a.alignment != b.alignment
                    || a.cap != b.cap || a.join != b.join || a.dashPattern != b.dashPattern || a.dashOffset != b.dashOffset
                    || a.dotted != b.dotted || a.trim != b.trim
            }
        }
    }

    @Environment(MenuHost.self) private var menus
    /// Each stroke's settings button, to raise its card beside.
    @State private var settingsFrames: [UUID: CGRect] = [:]

    var body: some View {
        let mixed = isMixed
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Stroke") {
                IconButton(icon: .plus, help: mixed ? "Replace the different strokes with one"
                                                    : shape.strokes.isEmpty ? "Add a stroke" : "Add a stroke on top") {
                    editShape { s in
                        if mixed {
                            s.strokes = [Stroke(paint: .color(LayerFactory.defaultStroke), width: 2)]
                            return
                        }
                        // Another sits as the top one does, in the stroke colour.
                        var stroke = s.strokes.last?.withNewID() ?? Stroke(paint: .color(LayerFactory.defaultStroke), width: 2)
                        stroke.paint = .color(LayerFactory.defaultStroke)
                        stroke.isEnabled = true
                        s.strokes.append(stroke)
                    }
                }
            }
            if mixed {
                MixedRow().gridBody()
            } else {
                // Every stroke, the one drawn on top first (4 October 2026;
                // only the first showed before). Stroke and Trim actions
                // drive the bottom one, the first in the list kept.
                ForEach(Array(shape.strokes.enumerated()).reversed(), id: \.element.id) { index, stroke in
                    strokeRows(stroke, index: index)
                        .gridBody()
                }
            }
        }
        .sectionPadding(empty: shape.strokes.isEmpty && !mixed)
    }

    @ViewBuilder private func strokeRows(_ stroke: Stroke, index i: Int) -> some View {
                VStack(alignment: .leading, spacing: Theme.space8) {
                    PaintRow(layer: layer, target: .stroke(stroke.id), paint: stroke.paint, isEnabled: stroke.isEnabled,
                             controller: controller, others: others.map(\.id),
                             toggle: { editShape { s in if s.strokes.indices.contains(i) { s.strokes[i].isEnabled.toggle() } } },
                             remove: { editShape { s in if s.strokes.indices.contains(i) { s.strokes.remove(at: i) } } })
                    HStack(spacing: Theme.space8) {
                        // An open line has no inside or outside.
                        if shape.geometry.isClosed {
                            MenuField(value: stroke.alignment.rawValue.capitalized, entries: {
                                StrokeAlignment.allCases.map { a in
                                    .item(a.rawValue.capitalized, checked: a == stroke.alignment) {
                                        editShape { s in if s.strokes.indices.contains(i) { s.strokes[i].alignment = a } }
                                    }
                                }
                            }, height: Theme.control)
                            .tip("Stroke position")
                        }
                        UnitField(icon: .stroke, name: "Stroke width", value: stroke.width, decimals: 1, suffix: "px", accepts: { $0 >= 0 }) { v in
                            editShape { s in if s.strokes.indices.contains(i) { s.strokes[i].width = v } }
                        }
                    }
                    .rowButton {
                        IconButton(icon: .settings, help: layer.isFrame ? "More stroke settings: ends, corners and dashes"
                                                                        : "More stroke settings: trim, ends, corners and dashes") {
                            // Beside the inspector, towards the canvas, level with the button.
                            let settingsFrame = settingsFrames[stroke.id] ?? .zero
                            let inspectorLeft = settingsFrame.maxX + Theme.panelPad - Theme.panelWidth
                            menus.showPopup(at: CGPoint(x: inspectorLeft - Theme.floatGap - Theme.cardWidth,
                                                        y: settingsFrame.minY - 40)) {
                                PopupCard(title: "Stroke", width: Theme.cardWidth) {
                                    StrokeSettings(layerID: layer.id, strokeID: stroke.id, controller: controller,
                                                   others: others.map(\.id))
                                }
                            }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsFrames[stroke.id] = $0 }
                    }
                }
    }

    private func editShape(_ change: (inout ShapeContent) -> Void) {
        controller.editLooks([layer.id] + others.map(\.id), change)
    }
}

/// How a stroke's line is drawn, as its Style row offers.
enum StrokeLine: CaseIterable {
    case solid, dashed, dotted

    var title: String {
        switch self {
        case .solid: "Solid"
        case .dashed: "Dashed"
        case .dotted: "Dotted"
        }
    }

    static func of(_ stroke: Stroke) -> StrokeLine {
        stroke.dotted ? .dotted : stroke.dashPattern.contains(where: { $0 > 0 }) ? .dashed : .solid
    }

    /// Turns `stroke` to this style, keeping its gap where it has one.
    func apply(to stroke: inout Stroke) {
        let gap = stroke.gap > 0 ? stroke.gap : 6
        switch self {
        case .solid:
            stroke.dotted = false
            stroke.dashPattern = []
        case .dashed:
            stroke.dotted = false
            let dash = stroke.dashPattern.first ?? 0
            stroke.dashPattern = [dash > 0 ? dash : 8, gap]
        case .dotted:
            stroke.dotted = true
            stroke.dashPattern = [0, gap]
        }
    }
}

/// The stroke settings that are set once and left: trim, ends, corners and
/// dashes. Raised from the Stroke section's settings button, and reads the
/// layer afresh each time, so it follows every edit while it is up.
extension StrokeSettings {
    /// One side's width. Sides that differ make a solid border of its own
    /// widths; set them alike again and it is one stroke as before.
    fileprivate func side(_ icon: Icon, _ value: Double, _ name: String, _ path: WritableKeyPath<StrokeSides, Double>) -> some View {
        UnitField(icon: icon, name: name, value: value, decimals: 1, accepts: { $0 >= 0 }) { v in
            edit { s in
                var sides = s.sides ?? StrokeSides(all: s.width)
                sides[keyPath: path] = v
                s.sides = sides.isEven ? nil : sides
                if sides.widest > 0 { s.width = sides.widest }
            }
        }
    }
}

private struct StrokeSettings: View {
    let layerID: UUID
    /// Which of the layer's strokes, by id, so it stays the same one as
    /// others are added or removed.
    let strokeID: UUID
    let controller: EditorController
    /// Other selected layers with the same strokes: theirs change too.
    var others: [UUID] = []

    var body: some View {
        if let layer = controller.project.layer(withID: layerID), let stroke = layer.look?.strokes.first(where: { $0.id == strokeID }) {
            // A frame's stroke has no ends to trim.
            if !layer.isFrame {
                MenuRow(label: "Trim", value: stroke.trim.direction.title, entries: {
                    TrimDirection.allCases.map { d in
                        .item(d.title, checked: d == stroke.trim.direction) { edit { $0.trim.direction = d } }
                    }
                })
                LabeledRow(label: "Drawn") {
                    UnitField(value: stroke.trim.amount * 100, decimals: 1, suffix: "%",
                              accepts: { $0 >= 0 && $0 <= 100 }) { v in
                        edit { $0.trim.amount = v / 100 }
                    }
                }
            }
            if case .rectangle? = layer.look?.geometry {
                let sides = stroke.sides ?? StrokeSides(all: stroke.width)
                titled("Sides") {
                    VStack(spacing: Theme.space8) {
                        HStack(spacing: Theme.space8) {
                            side(.sideTop, sides.top, "Top", \.top)
                            side(.sideRight, sides.right, "Right", \.right)
                        }
                        HStack(spacing: Theme.space8) {
                            side(.sideBottom, sides.bottom, "Bottom", \.bottom)
                            side(.sideLeft, sides.left, "Left", \.left)
                        }
                    }
                }
            }
            if layer.look?.geometry.isClosed == false {
                MenuRow(label: "Start", value: stroke.startHead.title, entries: {
                    ArrowHead.allCases.map { h in .item(h.title, checked: h == stroke.startHead) { edit { $0.startHead = h } } }
                })
                MenuRow(label: "End", value: stroke.endHead.title, entries: {
                    ArrowHead.allCases.map { h in .item(h.title, checked: h == stroke.endHead) { edit { $0.endHead = h } } }
                })
            }
            titled("Ends") {
                SegmentRow(selection: stroke.cap, options: LineCap.allCases, title: { $0.rawValue.capitalized }) { c in
                    edit { $0.cap = c }
                }
            }
            titled("Corners") {
                SegmentRow(selection: stroke.join, options: LineJoin.allCases, title: { $0.rawValue.capitalized }) { j in
                    edit { $0.join = j }
                }
            }
            titled("Style") {
                SegmentRow(selection: StrokeLine.of(stroke), options: StrokeLine.allCases, title: \.title) { line in
                    edit { line.apply(to: &$0) }
                }
            }
            switch StrokeLine.of(stroke) {
            case .dashed:
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .dash, name: "Dash", value: stroke.dashPattern.first ?? 0, decimals: 1, accepts: { $0 > 0 }) { v in
                        edit { s in s.dashPattern = [v, s.gap] }
                    }
                    UnitField(icon: .gap, name: "Gap", value: stroke.gap, decimals: 1, accepts: { $0 >= 0 }) { v in
                        edit { s in s.dashPattern = [s.dashPattern.first ?? v, v] }
                    }
                }
            case .dotted:
                UnitField(icon: .gap, name: "Gap", value: stroke.gap, decimals: 1, accepts: { $0 >= 0 }) { v in
                    edit { s in s.dashPattern = [0, v] }
                }
            case .solid:
                EmptyView()
            }
        }
    }

    private func titled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            Text(title)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
            content()
        }
    }

    private func edit(_ change: @escaping (inout Stroke) -> Void) {
        // The same place in every layer's list, which is where this one is.
        guard let i = controller.project.layer(withID: layerID)?.look?.strokes.firstIndex(where: { $0.id == strokeID }) else { return }
        controller.editLooks([layerID] + others) { s in
            if s.strokes.indices.contains(i) { change(&s.strokes[i]) }
        }
    }
}

// MARK: - Paint

/// A paint's colours: one well for a solid colour, its hex and its
/// opacity; for a gradient, its stops (`GradientStopsEditor`) and the
/// switch for its handles on the canvas.
struct PaintEditor: View {
    let paint: Paint
    let isEnabled: Bool
    let controller: EditorController
    let layer: Layer
    let title: String
    /// Which of the layer's paints this is, for its gradient's handles.
    var slot: PaintSlot? = nil
    /// Builds the whole edited layers for a new paint: the layer, or every
    /// selected text when they are edited together.
    let change: (Paint) -> [Layer]
    let toggle: () -> Void
    /// Puts show and hide on the first colour row, in the button column.
    var showsToggle = false

    var body: some View {
        switch paint {
        case .solid(let color):
            colorRow(color, first: true) { c in .solid(c) }
        case .linearGradient(let g), .radialGradient(let g), .angularGradient(let g), .diamondGradient(let g):
            let editing = controller.editor.gradient.flatMap { $0.layerID == layer.id && $0.slot == slot ? $0 : nil }
            GradientStopsEditor(
                gradient: g, title: title, picked: editing?.stop,
                pick: { stop in
                    if let slot {
                        controller.editor.gradient = GradientEdit(layerID: layer.id, slot: slot, stop: stop)
                        controller.editor.hidesGradient = false
                    }
                },
                edit: GradientCallbacks(
                    commit: { controller.perform(.updateLayers(change(paint.withGradient($0)))) },
                    live: { controller.update(change(paint.withGradient($0))) },
                    begin: { controller.begin($0) },
                    end: { controller.end() }),
                barButton: {
                    if showsToggle { toggleButton }
                },
                firstRowButton: { EmptyView() })
        case .image:
            // Pictures have their own fields.
            EmptyView()
        }
    }

    @ViewBuilder private func colorRow(_ color: RGBA, first: Bool, _ make: @escaping (RGBA) -> Paint) -> some View {
        if first && showsToggle {
            colorFields(color, make).rowButton { toggleButton }
        } else {
            colorFields(color, make)
        }
    }

    private var toggleButton: some View {
        IconButton(icon: isEnabled ? .eye : .eyeSlash, help: isEnabled ? "Hide the \(title.lowercased())" : "Show the \(title.lowercased())",
                   action: toggle)
    }

    private func colorFields(_ color: RGBA, _ make: @escaping (RGBA) -> Paint) -> some View {
        HStack(spacing: Theme.space6) {
            ColorWell(color: color, size: Theme.control, title: title,
                      onChange: { controller.update(change(make($0))) },
                      onBegin: { controller.begin("Colour") },
                      onEnd: { controller.end() })
            HexField(color: color) { controller.perform(.updateLayers(change(make($0)))) }
            UnitField(value: color.a * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                var c = color
                c.a = v / 100
                controller.perform(.updateLayers(change(make(c))))
            }
            .frame(width: 58)
            .accessibilityLabel("Opacity")
        }
    }
}

extension Paint {
    var isSolid: Bool {
        if case .solid = self { return true }
        return false
    }

    var kindName: String {
        switch self {
        case .solid: return "Solid"
        case .linearGradient: return "Linear"
        case .radialGradient: return "Radial"
        case .angularGradient: return "Angular"
        case .diamondGradient: return "Diamond"
        case .image: return "Image"
        }
    }

    /// The same paint as another kind, carrying its colours across: a solid
    /// becomes a gradient from its colour to transparent, and a gradient
    /// becomes a solid of its first colour. A linear gradient runs across
    /// the middle; a radial or angular one starts from the centre, and
    /// keeps its centre and edge when it turns into the other.
    func converted(to kind: String) -> Paint {
        if case .image = self {
            // A picture has no colour to carry over, so it starts from the
            // default grey.
            return Paint.color(LayerFactory.defaultFill).converted(to: kind)
        }
        guard let target = GradientKind(kindName: kind) else {
            return gradient.map { .color($0.stops.first?.color ?? .white) } ?? self
        }
        var g: MotionModel.Gradient
        if let current = gradient {
            g = current
        } else if case .solid(let c) = self {
            var clear = c
            clear.a = 0
            g = MotionModel.Gradient(stops: [GradientStop(position: 0, color: c), GradientStop(position: 1, color: clear)])
        } else {
            return self
        }
        let centred = { (k: GradientKind?) in k == .radial || k == .angular || k == .diamond }
        if gradientKind != target, !(centred(gradientKind) && centred(target)) {
            g.start = target == .linear ? Vec2(0, 0.5) : Vec2(0.5, 0.5)
            g.end = Vec2(1, 0.5)
        }
        return .gradient(g, target)
    }
}

// MARK: - Items

/// The name row over one fill, stroke or effect in a list of them: its
/// icon and name, with its remove button in the button column.
struct InspectorItemTitle: View {
    let icon: Icon
    let title: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Theme.space6) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(Theme.inkTertiary)
            Text(title)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 0)
        }
        .rowButton { IconButton(icon: .minus, help: "Remove", action: remove) }
    }
}

// MARK: - Effects

/// A frame in 3D, as an item in Effects (26 November 2026, the user's
/// request; it was a section of its own): its children placed in one space
/// and seen through one camera. These are its camera and how depth looks,
/// under the item's name row.
private struct SpaceRows: View {
    let layer: Layer
    let space: Space3D
    let controller: EditorController

    private enum Camera: Hashable { case perspective, isometric }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            SegmentRow(selection: space.isIsometric ? Camera.isometric : .perspective, options: [.perspective, .isometric],
                       title: { $0 == .perspective ? "Perspective" : "Isometric" }) { camera in
                edit { $0.isIsometric = camera == .isometric }
            }
            .tip("Projection")
            if !space.isIsometric {
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .camera, name: "Camera distance", value: space.distance, decimals: 0, suffix: "px", accepts: { $0 >= 1 }) { v in
                        edit { $0.distance = v }
                    }
                }
            }
            // Seen from infinitely far, the camera has no point to look at.
            if !space.isIsometric {
            StackedRow(label: "Vanishing point") {
                UnitField(unit: "X", name: "Vanishing X", value: space.vanishingPoint.x * 100, decimals: 0, suffix: "%") { v in
                    edit { $0.vanishingPoint.x = v / 100 }
                }
                UnitField(unit: "Y", name: "Vanishing Y", value: space.vanishingPoint.y * 100, decimals: 0, suffix: "%") { v in
                    edit { $0.vanishingPoint.y = v / 100 }
                }
            }
            }
            StackedRow(label: "Orbit") {
                UnitField(unit: "X", name: "Orbit X", value: space.orbit.x, decimals: 1, suffix: "°") { v in edit { $0.orbit.x = v } }
                UnitField(unit: "Y", name: "Orbit Y", value: space.orbit.y, decimals: 1, suffix: "°") { v in edit { $0.orbit.y = v } }
            }
            HStack(spacing: Theme.space8) {
                UnitField(icon: .opacity, name: "Depth fade", value: space.depthFade * 100, decimals: 0, suffix: "%",
                          accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    edit { $0.depthFade = v / 100 }
                }
                UnitField(icon: .layerBlur, name: "Depth blur", value: space.depthBlur, decimals: 1, suffix: "px", accepts: { $0 >= 0 }) { v in
                    edit { $0.depthBlur = v }
                }
            }
            HStack(spacing: Theme.space8) {
                UnitField(icon: .flipHorizontal, name: "Backs", value: space.backOpacity * 100, decimals: 0, suffix: "%",
                          accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    edit { $0.backOpacity = v / 100 }
                }
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func edit(_ change: @escaping (inout Space3D) -> Void) {
        controller.edit(layer.id) { l in
            guard var space = l.space3D else { return }
            change(&space)
            l.space3D = space
        }
    }
}

/// A mask: the layers in front of it in its group or frame show only
/// where it draws (4 October 2026, as in Figma). Its one control stops it
/// being a mask; Use as Mask is on the layers' right-click menu.
private struct MaskSection: View {
    let layer: Layer
    let controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Mask") {
                IconButton(icon: .minus, help: "Remove mask") {
                    controller.removeMask(layer.id)
                }
            }
            SegmentRow(selection: layer.masksByLuminance, options: [false, true], title: { $0 ? "Luminance" : "Alpha" }) { byLuminance in
                controller.edit(layer.id) { $0.masksByLuminance = byLuminance }
            }
            .tip("Mask type")
            .gridBody()
            if let model = layer.model {
                SliderRow(label: "Shading", value: model.shading * 100, range: 0...100, readout: { "\(Int($0.rounded()))%" },
                          onChange: { v in
                              // The layer as it is now, in whole percents, as shown.
                              guard var now = controller.project.layer(withID: layer.id) else { return }
                              now.model?.shading = v.rounded() / 100
                              controller.update([now])
                          },
                          onBegin: { controller.begin("Shading") },
                          onEnd: { controller.end() })
                    .gridBody()
            }
        }
        .sectionPadding()
    }
}

/// A layer masked by a 3D object whose file names several materials: which
/// of them it shows on. Nothing for an object of one, or a file not read yet.
private struct MaskSurfaceSection: View {
    let layer: Layer
    let object: UUID
    let controller: EditorController

    @State private var read: (object: UUID, surfaces: [String])?

    private var surfaces: [String] { read?.object == object ? read?.surfaces ?? [] : [] }
    private var shown: String? { layer.maskSurface.flatMap { surfaces.contains($0) ? $0 : nil } }

    var body: some View {
        // Always something here, or there is nothing for the task to run on.
        VStack(spacing: 0) {
            if surfaces.count > 1 {
                PanelDivider()
                VStack(alignment: .leading, spacing: Theme.space8) {
                    HeaderRow(title: "Mask") {}
                    LabeledRow(label: "Surface") {
                        MenuField(value: shown ?? Self.whole, entries: entries, height: Theme.control)
                            .accessibilityLabel("Surface")
                    }
                    .holdsButtonColumn()
                    .gridBody()
                }
                .sectionPadding()
            }
        }
        .task(id: object) {
            // Read aside for the canvas: here once it is.
            while controller.media.whenRead.object(object) == nil, controller.media.isBeingRead(object) {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
            read = (object, controller.media.whenRead.object(object)?.surfaces ?? [])
        }
    }

    private static let whole = "Whole"

    private func entries() -> [MenuEntry] {
        [.item(Self.whole, checked: shown == nil) { set(nil) }, .separator]
            + surfaces.map { name in .item(name, checked: name == shown) { set(name) } }
    }

    private func set(_ surface: String?) {
        guard surface != layer.maskSurface else { return }
        controller.edit(layer.id) { $0.maskSurface = surface }
    }
}

/// The four plain ways a progressive blur grows; a ramp from Figma at any
/// other angle is kept as it is, and shows as none of them.
private enum BlurDirection: CaseIterable, Hashable {
    case down, up, right, left

    var title: String {
        switch self {
        case .down: "Grows downward"
        case .up: "Grows upward"
        case .right: "Grows to the right"
        case .left: "Grows to the left"
        }
    }

    var icon: Icon {
        switch self {
        case .down: .arrowDown
        case .up: .arrowUp
        case .right: .arrowRight
        case .left: .arrowLeft
        }
    }

    var ends: (Vec2, Vec2) {
        switch self {
        case .down: (Vec2(0.5, 0), Vec2(0.5, 1))
        case .up: (Vec2(0.5, 1), Vec2(0.5, 0))
        case .right: (Vec2(0, 0.5), Vec2(1, 0.5))
        case .left: (Vec2(1, 0.5), Vec2(0, 0.5))
        }
    }

    static func of(_ ramp: BlurRamp) -> BlurDirection? {
        allCases.first { $0.ends.0 == ramp.start && $0.ends.1 == ramp.end }
    }
}

struct EffectsSection: View {
    let layer: Layer
    let controller: EditorController
    /// The other selected layers, as `FillSection.others`: while every
    /// layer has the same effects, each edit goes to that effect of every
    /// layer; while they differ the section reads Mixed and + puts the one
    /// picked in place of them all. Skew, Tilt and Bend are one layer's.
    var others: [Layer] = []

    private var everyone: [Layer] { [layer] + others }
    private var ids: [UUID] { everyone.map(\.id) }

    private var isMixed: Bool {
        others.contains { other in
            other.effects.count != layer.effects.count
                || zip(other.effects, layer.effects).contains { $0.kind != $1.kind || $0.isEnabled != $1.isEnabled }
        }
    }

    @Environment(MenuHost.self) private var menus
    @State private var addFrame: CGRect = .zero
    /// Skew and Tilt show once they are set, or once added from the menu
    /// while still at zero, until another layer is picked.
    @State private var addedSkew = false
    @State private var addedTilt = false
    @State private var addedBend = false

    private var t: Transform { layer.transform }
    /// Sound is never drawn, so it cannot slant or turn.
    private var canWarp: Bool {
        if !others.isEmpty { return false }
        if case .audio = layer.content { return false }
        return true
    }
    private var showsSkew: Bool { canWarp && (addedSkew || t.skew != .zero) }
    private var showsTilt: Bool { canWarp && (addedTilt || t.tilt.isTilted) }
    private var showsBend: Bool { canWarp && (addedBend || t.bend != .zero) }
    /// A frame of its own (not a template, which sets its own camera) can
    /// hold its layers in 3D.
    private var canHoldSpace: Bool { others.isEmpty && layer.isFrame && layer.template == nil }
    private var showsSpace: Bool { canHoldSpace && layer.space3D != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HeaderRow(title: "Effects") {
                IconButton(icon: .plus, help: isMixed ? "Replace the different effects with one"
                                              : canHoldSpace ? "Add a shadow, a blur, glass, hatching, noise, texture, 3D, a skew, a tilt or a bend"
                                              : others.isEmpty ? "Add a shadow, a blur, glass, hatching, noise, texture, a skew, a tilt or a bend"
                                              : "Add a shadow, a blur, glass, hatching, noise or texture") {
                    var entries: [MenuEntry] = [.item("Drop Shadow", icon: .shadow) { add(.dropShadow(DropShadow())) }]
                    // These follow a shape's outline, so only shapes and
                    // frames have them.
                    let shapes = everyone.allSatisfy { $0.look != nil }
                    if shapes {
                        entries.append(.item("Inner Shadow", icon: .innerShadow) { add(.innerShadow(DropShadow(offset: Vec2(0, 4), blur: 4))) })
                    }
                    entries.append(.item("Layer Blur", icon: .layerBlur) { add(.layerBlur(LayerBlur())) })
                    if shapes {
                        entries.append(.item("Background Blur", icon: .backgroundBlur) { add(.backgroundBlur(BackgroundBlur())) })
                    }
                    // Glass bends within an outline, so an open path has none.
                    if everyone.allSatisfy({ $0.look?.geometry.isClosed == true }) {
                        entries.append(.item("Glass", icon: .glass) { add(.glass(Glass())) })
                    }
                    entries.append(.item("Charcoal Hatching", icon: .filter) { add(.hatching(Hatching())) })
                    entries.append(.item("Noise", icon: .filter) { add(.noise(NoiseEffect())) })
                    entries.append(.item("Texture", icon: .filter) { add(.texture(TextureEffect())) })
                    let addsSpace = canHoldSpace && !showsSpace
                    if addsSpace || (canWarp && !(showsSkew && showsTilt && showsBend)) {
                        entries.append(.separator)
                        if addsSpace {
                            entries.append(.item("3D", icon: .camera) {
                                controller.edit(layer.id) { $0.space3D = Space3D() }
                            })
                        }
                        if !showsSkew { entries.append(.item("Skew", icon: .skew) { addedSkew = true }) }
                        if !showsTilt { entries.append(.item("Tilt", icon: .tilt) { addedTilt = true }) }
                        if !showsBend { entries.append(.item("Bend", icon: .bend) { addedBend = true }) }
                    }
                    menus.show(entries, at: CGPoint(x: addFrame.maxX - Theme.menuMinWidth, y: addFrame.maxY + 4))
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { addFrame = $0 }
            }
            if isMixed {
                MixedRow().gridBody()
            } else {
                ForEach(Array(layer.effects.enumerated()), id: \.element.id) { index, effect in
                    effectRows(effect, index: index)
                        .gridBody()
                }
            }
            if showsSpace, let space = layer.space3D { spaceRows(space).gridBody() }
            if showsSkew { skewRows.gridBody() }
            if showsTilt { tiltRows.gridBody() }
            if showsBend { bendRows.gridBody() }
        }
        .sectionPadding(empty: layer.effects.isEmpty && !isMixed && !showsSpace && !showsSkew && !showsTilt && !showsBend)
    }

    private func titleRow(_ icon: Icon, _ title: String, remove: @escaping () -> Void) -> some View {
        InspectorItemTitle(icon: icon, title: title, remove: remove)
    }

    /// Show and hide, on an effect's first row of values.
    private func eyeButton(_ effect: Effect, _ index: Int) -> some View {
        IconButton(icon: effect.isEnabled ? .eye : .eyeSlash, help: effect.isEnabled ? "Hide the effect" : "Show the effect") {
            edit(index) { $0.isEnabled.toggle() }
        }
    }

    private func spaceRows(_ space: Space3D) -> some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            titleRow(.camera, "3D") {
                controller.edit(layer.id) { $0.space3D = nil }
            }
            SpaceRows(layer: layer, space: space, controller: controller)
        }
    }

    private var skewRows: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            titleRow(.skew, "Skew") {
                addedSkew = false
                controller.edit(layer.id) { l in l.transform.skew = .zero }
            }
            HStack(spacing: Theme.space8) {
                UnitField(unit: "X", name: "Skew X", value: t.skew.x, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.skew.x = v }
                }
                UnitField(unit: "Y", name: "Skew Y", value: t.skew.y, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.skew.y = v }
                }
            }
        }
    }

    private var bendRows: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            titleRow(.bend, "Bend") {
                addedBend = false
                controller.edit(layer.id) { l in l.transform.bend = .zero }
            }
            HStack(spacing: Theme.space8) {
                UnitField(unit: "X", name: "Bend X", value: t.bend.x, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.bend.x = v }
                }
                UnitField(unit: "Y", name: "Bend Y", value: t.bend.y, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.bend.y = v }
                }
            }
        }
    }

    private var tiltRows: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            titleRow(.tilt, "Tilt") {
                addedTilt = false
                controller.edit(layer.id) { l in l.transform.tilt = .none }
            }
            HStack(spacing: Theme.space8) {
                UnitField(unit: "X", name: "Tilt X", value: t.tilt.x, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.tilt.x = v }
                }
                UnitField(unit: "Y", name: "Tilt Y", value: t.tilt.y, decimals: 1, suffix: "°") { v in
                    controller.edit(layer.id) { l in l.transform.tilt.y = v }
                }
            }
            // Depth only matters once it is tilted, and not in a frame in
            // 3D, whose camera it is seen through.
            if t.tilt.isTilted, controller.project.space3D(holding: layer.id) == nil {
                UnitField(icon: .depth, name: "Depth", value: t.tilt.depth, decimals: 0, suffix: "px", accepts: { $0 > 1 }) { v in
                    controller.edit(layer.id) { l in l.transform.tilt.depth = v }
                }
            }
        }
    }

    @ViewBuilder private func effectRows(_ effect: Effect, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            titleRow(effect.icon, effect.title) {
                editAll { l in if l.effects.indices.contains(index) { l.effects.remove(at: index) } }
            }
            switch effect.kind {
            case .dropShadow(let s), .innerShadow(let s):
                HStack(spacing: Theme.space8) {
                    ColorWell(color: s.color, size: Theme.control, title: "Shadow",
                              onChange: { c in controller.update(withShadows(index) { $0.color = c }) },
                              onBegin: { controller.begin("Shadow Colour") },
                              onEnd: { controller.end() })
                    HexField(color: s.color) { c in
                        controller.perform(.updateLayers(withShadows(index) { $0.color = c }))
                    }
                    UnitField(value: s.opacity * 100, decimals: 0, suffix: "%",
                              accepts: { $0 >= 0 && $0 <= 100 }) { v in
                        controller.perform(.updateLayers(withShadows(index) { $0.opacity = v / 100 }))
                    }
                    .frame(width: Theme.labelWidth)
                    .tip("Shadow opacity")
                }
                .rowButton { eyeButton(effect, index) }
                HStack(spacing: Theme.space8) {
                    field(index, "X", name: "Offset X", s.offset.x) { sh, v in
                        sh.offset = Vec2(v, sh.offset.y)
                    }
                    field(index, "Y", name: "Offset Y", s.offset.y) { sh, v in
                        sh.offset = Vec2(sh.offset.x, v)
                    }
                }
                HStack(spacing: Theme.space8) {
                    field(index, icon: .layerBlur, name: "Blur", s.blur, min: 0) { sh, v in sh.blur = v }
                    field(index, icon: .spread, name: "Spread", s.spread) { sh, v in sh.spread = v }
                }
            case .layerBlur(let b):
                LabeledRow(label: "Radius") {
                    UnitField(value: b.radius, decimals: 1, suffix: "px", accepts: { $0 >= 0 }) { v in
                        edit(index) { e in
                            if case .layerBlur(var blur) = e.kind {
                                blur.radius = v
                                e.kind = .layerBlur(blur)
                            }
                        }
                    }
                }
                .rowButton { eyeButton(effect, index) }
                rampRows(b.ramp) { ramp in
                    edit(index) { e in
                        if case .layerBlur(var blur) = e.kind {
                            blur.ramp = ramp
                            e.kind = .layerBlur(blur)
                        }
                    }
                }
            case .backgroundBlur(let b):
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .layerBlur, name: "Blur", value: b.radius, decimals: 1, accepts: { $0 >= 0 }) { v in
                        editBackgroundBlur(index) { $0.radius = v }
                    }
                    UnitField(value: b.blend * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                        editBackgroundBlur(index) { $0.blend = v / 100 }
                    }
                    .tip("Blend")
                }
                .rowButton { eyeButton(effect, index) }
                rampRows(b.ramp) { ramp in editBackgroundBlur(index) { $0.ramp = ramp } }
            case .glass(let g):
                glassRows(g, effect: effect, index: index)
            case .noise(let n):
                SegmentRow(selection: n.tone, options: NoiseEffect.Tone.allCases,
                           title: { $0 == .mono ? "Mono" : $0 == .duo ? "Duo" : "Multi" }) { tone in
                    editNoise(index) { $0.tone = tone }
                }
                .tip("Grain colours")
                .rowButton { eyeButton(effect, index) }
                if n.tone != .multi {
                    noiseColor(index, n.color, "Noise") { $0.color = $1 }
                }
                if n.tone == .duo {
                    noiseColor(index, n.second, "Second Colour") { $0.second = $1 }
                }
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .grain, name: "Grain size", value: n.size, decimals: 1, step: 0.1, accepts: { $0 >= 0.25 && $0 <= 64 }) { v in
                        editNoise(index) { $0.size = v }
                    }
                    UnitField(value: n.density * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                        editNoise(index) { $0.density = v / 100 }
                    }
                    .tip("Density")
                    if n.tone == .multi {
                        UnitField(value: n.color.a * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                            editNoise(index) { $0.color.a = v / 100 }
                        }
                        .tip("Noise opacity")
                    }
                }
            case .texture(let t):
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .grain, name: "Grain size", value: t.size, decimals: 1, accepts: { $0 >= 0.5 && $0 <= 256 }) { v in
                        editTexture(index) { $0.size = v }
                    }
                    UnitField(icon: .spread, name: "Radius", value: t.radius, decimals: 1, accepts: { $0 >= 0 && $0 <= 200 }) { v in
                        editTexture(index) { $0.radius = v }
                    }
                }
                .rowButton { eyeButton(effect, index) }
                SegmentRow(selection: t.clips, options: [true, false], title: { $0 ? "Clean edges" : "Rough edges" }) { clips in
                    editTexture(index) { $0.clips = clips }
                }
                .tip("Edges")
            case .hatching(let h):
                HatchingRows(hatching: h, controller: controller, ids: ids, index: index) {
                    eyeButton(effect, index)
                }
            }
        }
    }

    /// Uniform or Progressive, as Figma names them, and for a progressive
    /// blur the blur it starts from and the way it grows.
    @ViewBuilder private func rampRows(_ ramp: BlurRamp?, _ set: @escaping (BlurRamp?) -> Void) -> some View {
        SegmentRow(selection: ramp != nil, options: [false, true], title: { $0 ? "Progressive" : "Uniform" }) { progressive in
            set(progressive ? (ramp ?? .standard) : nil)
        }
        .tip("Blur type")
        if let ramp {
            HStack(spacing: Theme.space8) {
                UnitField(icon: .layerBlur, name: "Start blur", value: ramp.startRadius, decimals: 1, accepts: { $0 >= 0 }) { v in
                    var next = ramp
                    next.startRadius = v
                    set(next)
                }
                SegmentRow(selection: BlurDirection.of(ramp), options: BlurDirection.allCases.map(Optional.some),
                           title: { $0?.title ?? "" }, icon: { $0?.icon ?? .arrowDown }) { direction in
                    guard let direction else { return }
                    var next = ramp
                    (next.start, next.end) = direction.ends
                    set(next)
                }
                .tip("Blur direction")
            }
        }
    }

    private func glassRows(_ g: Glass, effect: Effect, index: Int) -> some View {
        GlassControls(glass: g, edit: EditCallbacks(
            commit: { v in editGlass(index) { $0 = v } },
            live: { v in editGlass(index) { $0 = v } },
            begin: {}, end: {})) {
            eyeButton(effect, index)
        }
    }

    private func editGlass(_ index: Int, _ change: @escaping (inout Glass) -> Void) {
        edit(index) { e in
            if case .glass(var glass) = e.kind {
                change(&glass)
                e.kind = .glass(glass)
            }
        }
    }

    private func field(_ index: Int, _ unit: String = "", icon: Icon? = nil, name: String, _ value: Double, min: Double? = nil,
                       _ set: @escaping (inout DropShadow, Double) -> Void) -> some View {
        UnitField(unit: unit, icon: icon, name: name, value: value, decimals: 1, accepts: { v in min.map { v >= $0 } ?? true }) { v in
            controller.perform(.updateLayers(withShadows(index) { set(&$0, v) }))
        }
    }


    private func editNoise(_ index: Int, _ change: @escaping (inout NoiseEffect) -> Void) {
        edit(index) { e in
            if case .noise(var noise) = e.kind {
                change(&noise)
                e.kind = .noise(noise)
            }
        }
    }

    private func editTexture(_ index: Int, _ change: @escaping (inout TextureEffect) -> Void) {
        edit(index) { e in
            if case .texture(var texture) = e.kind {
                change(&texture)
                e.kind = .texture(texture)
            }
        }
    }

    /// A grain colour: its well, its hex and its strength.
    private func noiseColor(_ index: Int, _ color: RGBA, _ title: String, _ set: @escaping (inout NoiseEffect, RGBA) -> Void) -> some View {
        HStack(spacing: Theme.space8) {
            ColorWell(color: color, size: Theme.control, title: title,
                      onChange: { c in editNoise(index) { set(&$0, c) } },
                      onBegin: { controller.begin(title) },
                      onEnd: { controller.end() })
            HexField(color: color) { c in editNoise(index) { set(&$0, c) } }
            UnitField(value: color.a * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                var next = color
                next.a = v / 100
                editNoise(index) { set(&$0, next) }
            }
            .frame(width: Theme.labelWidth)
            .accessibilityLabel("Opacity")
        }
    }

    private func editBackgroundBlur(_ index: Int, _ change: @escaping (inout BackgroundBlur) -> Void) {
        edit(index) { e in
            if case .backgroundBlur(var blur) = e.kind {
                change(&blur)
                e.kind = .backgroundBlur(blur)
            }
        }
    }

    private func add(_ kind: EffectKind) {
        let replaces = isMixed
        editAll { l in
            if replaces { l.effects = [Effect(kind: kind)] } else { l.effects.append(Effect(kind: kind)) }
        }
    }

    private func edit(_ index: Int, _ change: (inout Effect) -> Void) {
        editAll { l in
            guard l.effects.indices.contains(index) else { return }
            change(&l.effects[index])
        }
    }

    /// Every selected layer, as it is in the project now, as one undo step.
    private func editAll(_ change: (inout Layer) -> Void) {
        let edited = controller.freshLayers(ids).map { layer -> Layer in
            var l = layer
            change(&l)
            return l
        }
        guard !edited.isEmpty else { return }
        controller.perform(controller.layerUpdate(edited))
    }

    /// The layers with the drop or inner shadow at `index` changed.
    private func withShadows(_ index: Int, _ change: (inout DropShadow) -> Void) -> [Layer] {
        // The layers as they are now, not as this view was built with: an
        // open picker would otherwise write an old copy of them back.
        controller.freshLayers(ids).map { layer in
            var l = layer
            guard l.effects.indices.contains(index) else { return l }
            switch l.effects[index].kind {
            case .dropShadow(var s):
                change(&s)
                l.effects[index].kind = .dropShadow(s)
            case .innerShadow(var s):
                change(&s)
                l.effects[index].kind = .innerShadow(s)
            default:
                break
            }
            return l
        }
    }
}

extension Effect {
    var title: String {
        switch kind {
        case .dropShadow: return "Drop Shadow"
        case .innerShadow: return "Inner Shadow"
        case .layerBlur: return "Layer Blur"
        case .backgroundBlur: return "Background Blur"
        case .glass: return "Glass"
        case .hatching: return "Charcoal Hatching"
        case .noise: return "Noise"
        case .texture: return "Texture"
        }
    }

    /// The same drawings as the actions that animate each one.
    var icon: Icon {
        switch kind {
        case .dropShadow: return .shadow
        case .innerShadow: return .innerShadow
        case .layerBlur: return .layerBlur
        case .backgroundBlur: return .backgroundBlur
        case .glass: return .glass
        case .hatching, .noise, .texture: return .filter
        }
    }
}
