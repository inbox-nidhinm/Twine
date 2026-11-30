import SwiftUI
import MotionModel
import MotionEvaluation
import Theme

/// The Text settings card's Details: the OpenType features the text's font
/// has (`FontFeatures`), and only those, as Figma's type details show them.
/// Ligatures, letters, stylistic sets and character variants are switches;
/// numbers' style, spacing and position are menus, as only one of each can
/// be on. For several texts it offers what every one's font has, and a
/// feature on in some and off in others reads Mixed. It reads the layers
/// afresh, so it follows every edit while it is up, and every change is one
/// undo step for all of them.
struct TextFeatureSettings: View {
    let layerIDs: [UUID]
    let controller: EditorController

    @State private var listHeight: CGFloat = 0

    private var texts: [TextContent] { layerIDs.compactMap { controller.project.layer(withID: $0)?.textContent } }

    var body: some View {
        let texts = texts
        let offered = FontFeatures.shared(by: texts.map(TextStyle.init))
        if texts.isEmpty {
            EmptyView()
        } else if offered.isEmpty {
            Text("No OpenType features")
                .font(ThemeFont.label)
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.panelRow * 2)
                .help(texts.count == 1 ? "This font has no OpenType features to choose from"
                                       : "These fonts have no OpenType features in common")
        } else {
            ScrollView {
                list(texts, offered)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollIndicators(.automatic)
            .frame(height: min(listHeight, Theme.control * 16))
        }
    }

    private func list(_ texts: [TextContent], _ offered: [FontFeature]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(FontFeature.Group.allCases, id: \.self) { group in
                let features = offered.filter { $0.group == group }
                if !features.isEmpty {
                    Text(Self.title(group))
                        .font(ThemeFont.labelStrong)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(height: Theme.panelRow, alignment: .bottom)
                        .padding(.top, group == offered[0].group ? 0 : Theme.space8)
                    if group == .numbers {
                        numbers(texts, features)
                    } else {
                        ForEach(features) { check($0, texts) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Figures' style, spacing and position, each a menu of the choices the
    /// font has, then fractions and the slashed zero as switches.
    @ViewBuilder private func numbers(_ texts: [TextContent], _ features: [FontFeature]) -> some View {
        let tags = Set(features.map(\.tag))
        let choices = { (group: [String]) in features.filter { group.contains($0.tag) } }
        let style = choices(["lnum", "onum"])
        if !style.isEmpty {
            menu("Style", style, texts).help("Lining figures sit on the line at capital height; old-style figures rise and fall like lower case")
        }
        let spacing = choices(["pnum", "tnum"])
        if !spacing.isEmpty {
            menu("Spacing", spacing, texts).help("Tabular figures are all one width, so columns of numbers line up")
        }
        let position = choices(["sups", "subs", "sinf", "ordn", "numr", "dnom"])
        if !position.isEmpty {
            menu("Position", position, texts).help("Raised or lowered figures, ordinals, and the parts of a fraction")
        }
        ForEach(features.filter { ["frac", "afrc", "zero"].contains($0.tag) && tags.contains($0.tag) }) { check($0, texts) }
    }

    /// A switch for one feature.
    private func check(_ feature: FontFeature, _ texts: [TextContent]) -> some View {
        let on = texts.filter { $0.feature(feature.tag) != 0 }.count
        let allOn = on == texts.count
        return CheckRow(label: feature.name, isOn: allOn, mixed: on > 0 && !allOn) {
            edit { $0.setFeature(feature.tag, allOn ? 0 : 1) }
        }
        .help("OpenType feature \(feature.tag)")
    }

    /// A menu of features of which only one is on: Default, which turns them
    /// all off, then each the font has.
    private func menu(_ label: String, _ choices: [FontFeature], _ texts: [TextContent]) -> some View {
        let chosen: [String?] = texts.map { t in choices.first { t.feature($0.tag) != 0 }?.tag }
        let shared: String?? = chosen.allSatisfy { $0 == chosen[0] } ? .some(chosen[0]) : .none
        let value: String
        switch shared {
        case .none: value = UnitField.mixedText
        case .some(.none): value = "Default"
        case .some(.some(let tag)): value = choices.first { $0.tag == tag }?.name ?? tag
        }
        return LabeledRow(label: label) {
            MenuField(value: value, entries: {
                [.item("Default", checked: shared == .some(nil)) {
                    edit { t in choices.forEach { t.setFeature($0.tag, 0) } }
                }] + choices.map { c in
                    .item(c.name, checked: shared == .some(c.tag)) { edit { $0.setFeature(c.tag, 1) } }
                }
            })
        }
    }

    private func edit(_ change: (inout TextContent) -> Void) {
        controller.editTexts(layerIDs, change)
    }

    private static func title(_ group: FontFeature.Group) -> String {
        switch group {
        case .ligatures: "Ligatures"
        case .letters: "Letters"
        case .numbers: "Numbers"
        case .stylisticSets: "Stylistic sets"
        case .characterVariants: "Character variants"
        }
    }
}
