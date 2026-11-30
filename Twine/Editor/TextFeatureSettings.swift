import SwiftUI
import AppKit
import CoreText
import MotionModel
import MotionEvaluation
import Theme

/// The Text settings card's Details: the OpenType features the text's font
/// has (`FontFeatures`), and only those, as Figma's type details show them,
/// under a preview of the words. Ligatures, letters, stylistic sets and
/// character variants are switches; numbers' style, spacing and position
/// are menus, as only one of each can be on.
///
/// The preview shows the text's first line as it is set. With the pointer
/// on a feature it shows that feature on, in the text's own words where it
/// changes them or else in letters it does change, with the letters it
/// changes bright and the rest dim (`FeaturePreview`).
///
/// For several texts it offers what every one's font has, a feature on in
/// some and off in others reads Mixed, and the preview follows the first.
/// It reads the layers afresh, so it follows every edit while it is up, and
/// every change is one undo step for all of them.
struct TextFeatureSettings: View {
    let layerIDs: [UUID]
    let controller: EditorController

    @State private var listHeight: CGFloat = 0
    /// The feature under the pointer, which the preview shows.
    @State private var hovered: String?

    private var texts: [TextContent] { layerIDs.compactMap { controller.project.layer(withID: $0)?.textContent } }

    var body: some View {
        let texts = texts
        let offered = FontFeatures.shared(by: texts.map(TextStyle.init))
        if let first = texts.first {
            if offered.isEmpty {
                Text("No OpenType features")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.panelRow * 2)
                    .help(texts.count == 1 ? "This font has no OpenType features to choose from"
                                           : "These fonts have no OpenType features in common")
            } else {
                preview(first)
                ScrollView {
                    list(texts, offered)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(listHeight, Theme.featureListHeight))
            }
        }
    }

    /// The first text's words as set, or with the hovered feature on.
    private func preview(_ text: TextContent) -> some View {
        var style = TextStyle(text)
        let size = Double(Theme.featurePreviewType)
        style.letterSpacing *= size / max(style.fontSize, 1)
        style.fontSize = size
        style.lineHeight = nil
        style.alignment = .left
        guard let tag = hovered else {
            return FeaturePreviewBox(text: FeaturePreview.shortLine(text.text), style: style, changed: nil)
        }
        let words = FeaturePreview.sample(for: tag, own: text.text, style: style)
        let (on, off) = FeaturePreview.styles(style, tag: tag)
        return FeaturePreviewBox(text: words, style: on, changed: FeaturePreview.changes(in: words, on: on, off: off))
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
                        ForEach(features) { toggle($0, texts) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Figures' style, spacing and position, each a menu of the choices the
    /// font has, then fractions and the slashed zero as switches.
    @ViewBuilder private func numbers(_ texts: [TextContent], _ features: [FontFeature]) -> some View {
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
        ForEach(choices(["frac", "afrc", "zero"])) { toggle($0, texts) }
    }

    /// A switch for one feature.
    private func toggle(_ feature: FontFeature, _ texts: [TextContent]) -> some View {
        let on = texts.filter { $0.feature(feature.tag) != 0 }.count
        let allOn = on == texts.count
        return ToggleRow(label: feature.name, isOn: allOn, mixed: on > 0 && !allOn) {
            edit { $0.setFeature(feature.tag, allOn ? 0 : 1) }
        }
        .contentShape(Rectangle())
        .onHover { hover(feature.tag, $0) }
        .help("OpenType feature \(feature.tag)")
    }

    /// A menu of features of which only one is on: Default, which turns them
    /// all off, then each the font has. The pointer on it previews the one
    /// chosen, or the first while none is.
    private func menu(_ label: String, _ choices: [FontFeature], _ texts: [TextContent]) -> some View {
        let chosen: [String?] = texts.map { t in choices.first { t.feature($0.tag) != 0 }?.tag }
        let shared: String?? = chosen.allSatisfy { $0 == chosen[0] } ? .some(chosen[0]) : .none
        let value: String
        switch shared {
        case .none: value = UnitField.mixedText
        case .some(.none): value = "Default"
        case .some(.some(let tag)): value = choices.first { $0.tag == tag }?.name ?? tag
        }
        let previewed = (chosen[0] ?? choices[0].tag)
        return LabeledRow(label: label) {
            MenuField(value: value, entries: {
                [.item("Default", checked: shared == .some(nil)) {
                    edit { t in choices.forEach { t.setFeature($0.tag, 0) } }
                }] + choices.map { c in
                    .item(c.name, checked: shared == .some(c.tag)) { edit { $0.setFeature(c.tag, 1) } }
                }
            })
        }
        .frame(height: Theme.panelRow + Theme.space4)
        .contentShape(Rectangle())
        .onHover { hover(previewed, $0) }
    }

    private func hover(_ tag: String, _ inside: Bool) {
        if inside {
            hovered = tag
        } else if hovered == tag {
            hovered = nil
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

/// Words drawn in a text's own font, with its features, by the same layout
/// that draws the canvas, shrunk to fit the box when they are too wide.
/// The letters in `changed` are bright and the rest dim; all are bright
/// when it is nil.
private struct FeaturePreviewBox: View {
    let text: String
    let style: TextStyle
    let changed: IndexSet?

    var body: some View {
        Canvas { context, size in
            let set = TextLayout.layout(text, style: style, width: nil)
            let inset = Theme.panelPad
            let scale = min(1, (size.width - inset * 2) / max(set.size.width, 1),
                            (size.height - inset) / max(set.size.height, 1))
            let bright = NSColor(Theme.textPrimary).cgColor
            let dim = NSColor(Theme.textTertiary).cgColor
            context.withCGContext { cg in
                cg.translateBy(x: (size.width - set.size.width * scale) / 2, y: (size.height - set.size.height * scale) / 2)
                cg.scaleBy(x: scale, y: scale)
                for line in set.lines {
                    cg.saveGState()
                    cg.translateBy(x: line.origin.x, y: line.origin.y)
                    cg.scaleBy(x: 1, y: -1)
                    for run in (CTLineGetGlyphRuns(line.line) as? [CTRun]) ?? [] {
                        let attributes = CTRunGetAttributes(run) as NSDictionary
                        guard let value = attributes[kCTFontAttributeName as String] else { continue }
                        let font = value as! CTFont
                        let count = CTRunGetGlyphCount(run)
                        var glyphs = [CGGlyph](repeating: 0, count: count)
                        var positions = [CGPoint](repeating: .zero, count: count)
                        var indices = [CFIndex](repeating: 0, count: count)
                        CTRunGetGlyphs(run, CFRange(), &glyphs)
                        CTRunGetPositions(run, CFRange(), &positions)
                        CTRunGetStringIndices(run, CFRange(), &indices)
                        for i in 0..<count {
                            let lit = changed.map { $0.contains(line.paragraphStart + indices[i]) } ?? true
                            cg.setFillColor(lit ? bright : dim)
                            CTFontDrawGlyphs(font, [glyphs[i]], [positions[i]], 1, cg)
                        }
                    }
                    cg.restoreGState()
                }
            }
        }
        .frame(height: Theme.featurePreviewHeight)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(Theme.panelRaised))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusControl))
        .accessibilityLabel(text)
    }
}
