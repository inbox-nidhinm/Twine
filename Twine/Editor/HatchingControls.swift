import SwiftUI
import MotionModel
import Theme

/// Charcoal Hatching's rows in the Effects section: the gap between lines and
/// how much shows, then the paper and ink, with every other setting in a
/// card behind the settings button, as a stroke's are.
struct HatchingRows<Eye: View>: View {
    let hatching: Hatching
    let controller: EditorController
    /// Every selected layer: each edit goes to the effect at `index` in each.
    let ids: [UUID]
    let index: Int
    @ViewBuilder var eye: () -> Eye

    @Environment(MenuHost.self) private var menus
    @State private var settingsFrame: CGRect = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HStack(spacing: Theme.space8) {
                UnitField(icon: .gap, name: "Line gap", value: hatching.gap, decimals: 1, step: 0.1) { v in
                    HatchingEdit.commit(controller, ids, index) { $0.gap = HatchingEdit.held(v, \.gap) }
                }
                UnitField(value: hatching.amount * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    HatchingEdit.commit(controller, ids, index) { $0.amount = v / 100 }
                }
                .frame(width: Theme.labelWidth)
                .accessibilityLabel("Amount")
            }
            .rowButton(eye)
            HStack(spacing: Theme.space8) {
                HatchingColor(title: "Paper", color: hatching.paper, controller: controller, ids: ids, index: index, key: \.paper)
                HatchingColor(title: "Ink", color: hatching.ink, controller: controller, ids: ids, index: index, key: \.ink)
            }
            .rowButton {
                IconButton(icon: .settings, help: "Hatching settings") {
                    // Beside the inspector, towards the canvas, level with the button.
                    let inspectorLeft = settingsFrame.maxX + Theme.panelPad - Theme.panelWidth
                    let (controller, ids, index) = (controller, ids, index)
                    menus.showPopup(at: CGPoint(x: inspectorLeft - Theme.floatGap - Theme.cardWidth,
                                                y: settingsFrame.minY - 40)) {
                        PopupCard(title: "Charcoal Hatching", width: Theme.cardWidth) {
                            HatchingSettings(controller: controller, ids: ids, index: index)
                        }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { settingsFrame = $0 }
            }
        }
    }
}

/// A colour well and its hex code, for the paper or the ink.
private struct HatchingColor: View {
    let title: String
    let color: RGBA
    let controller: EditorController
    let ids: [UUID]
    let index: Int
    let key: WritableKeyPath<Hatching, RGBA>

    var body: some View {
        HStack(spacing: Theme.space5) {
            ColorWell(color: color, size: Theme.control, title: title,
                      onChange: { c in HatchingEdit.live(controller, ids, index) { $0[keyPath: key] = c } },
                      onBegin: { controller.begin("\(title) Colour") },
                      onEnd: { controller.end() })
            HexField(color: color, showsHash: false) { c in
                HatchingEdit.commit(controller, ids, index) { $0[keyPath: key] = c }
            }
        }
        .tip(title)
    }
}

/// Every setting, read from the project as it is now, so the card follows
/// edits made while it is open. In Figma's order, in four groups.
private struct HatchingSettings: View {
    let controller: EditorController
    let ids: [UUID]
    let index: Int

    private var hatching: Hatching? {
        guard let id = ids.first, let layer = controller.project.layer(withID: id),
              layer.effects.indices.contains(index), case .hatching(let h) = layer.effects[index].kind else { return nil }
        return h
    }

    var body: some View {
        if let h = hatching {
            VStack(alignment: .leading, spacing: Theme.space12) {
                group("Lines", h, [\.gap, \.weight, \.angle, \.crossFrom, \.crossAngle, \.darkest])
                group("Charcoal", h, [\.wobble, \.rough, \.tooth, \.haze])
                group("Tone", h, [\.soft, \.contrast, \.brightness, \.local, \.drag])
                VStack(alignment: .leading, spacing: Theme.space6) {
                    heading("Colour")
                    row("Paper") {
                        HatchingColor(title: "Paper", color: h.paper, controller: controller, ids: ids, index: index, key: \.paper)
                    }
                    row("Ink") {
                        HatchingColor(title: "Ink", color: h.ink, controller: controller, ids: ids, index: index, key: \.ink)
                    }
                    ToggleRow(label: "Chalk on ink", isOn: h.invert) {
                        HatchingEdit.commit(controller, ids, index) { $0.invert.toggle() }
                    }
                    setting(h, \.amount)
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(ThemeFont.labelStrong)
            .foregroundStyle(Theme.inkPrimary)
    }

    private func group(_ title: String, _ h: Hatching, _ keys: [WritableKeyPath<Hatching, Double>]) -> some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            heading(title)
            ForEach(keys, id: \.self) { key in setting(h, key) }
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            content()
        }
        .frame(height: Theme.panelRow)
    }

    @ViewBuilder private func setting(_ h: Hatching, _ key: WritableKeyPath<Hatching, Double>) -> some View {
        if let s = Hatching.settings.first(where: { $0.key == key }) {
            row(s.name) {
                // Amount reads as a percentage, as on the effect's row.
                let percent = key == \Hatching.amount
                UnitField(value: h[keyPath: key] * (percent ? 100 : 1), decimals: percent ? 0 : HatchingEdit.decimals(s.step),
                          suffix: percent ? "%" : s.isAngle ? "°" : "", step: percent ? 1 : s.step) { v in
                    HatchingEdit.commit(controller, ids, index) { $0[keyPath: key] = HatchingEdit.held(percent ? v / 100 : v, key) }
                }
                .frame(width: Theme.labelWidth)
            }
        }
    }
}

/// Changes to the hatching at one place in each selected layer's effects.
enum HatchingEdit {
    /// One undo step.
    @MainActor static func commit(_ controller: EditorController, _ ids: [UUID], _ index: Int, _ change: (inout Hatching) -> Void) {
        let layers = edited(controller, ids, index, change)
        guard !layers.isEmpty else { return }
        controller.perform(controller.layerUpdate(layers))
    }

    /// A step of a drag, between `begin` and `end`.
    @MainActor static func live(_ controller: EditorController, _ ids: [UUID], _ index: Int, _ change: (inout Hatching) -> Void) {
        controller.update(edited(controller, ids, index, change))
    }

    @MainActor private static func edited(_ controller: EditorController, _ ids: [UUID], _ index: Int,
                                          _ change: (inout Hatching) -> Void) -> [Layer] {
        // The layers as they are now, not as the view was built with: an
        // open picker would otherwise write an old copy of them back.
        controller.freshLayers(ids).map { layer in
            var l = layer
            guard l.effects.indices.contains(index), case .hatching(var h) = l.effects[index].kind else { return l }
            change(&h)
            l.effects[index].kind = .hatching(h)
            return l
        }
    }

    /// A typed number held to the setting's range, as Figma's slider holds it.
    static func held(_ v: Double, _ key: WritableKeyPath<Hatching, Double>) -> Double {
        guard let s = Hatching.settings.first(where: { $0.key == key }) else { return v }
        return min(max(v, s.range.lowerBound), s.range.upperBound)
    }

    static func decimals(_ step: Double) -> Int {
        step >= 1 ? 0 : step >= 0.1 ? 1 : step >= 0.01 ? 2 : 3
    }

}
