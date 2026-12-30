import Foundation
import CoreText
import Testing
import MotionModel
@testable import MotionEvaluation

/// The font's own kerning, in Helvetica, which every Mac has and which
/// kerns "AV", "To" and, tabular figures or not, "11".
@Suite struct TextKerningTests {
    private func style(_ spacing: Double = 0, kern: Int? = nil, counting: Bool = false, runs: [TextRun] = []) -> TextStyle {
        var extras = TextExtras()
        extras.runs = runs
        return TextStyle(fontFamily: "Helvetica", fontWeight: 400, fontSize: 100, alignment: .left, letterSpacing: spacing,
                         lineHeight: nil, tabularDigits: counting, features: kern.map { ["kern": $0] } ?? [:],
                         more: TextMore(extras))
    }

    /// The width as set, before the box is rounded up to whole pixels, with
    /// the spacing after the last letter.
    private func width(_ text: String, _ style: TextStyle) -> Double {
        TextLayout.layout(text, style: style, width: nil).lines.reduce(0) { $0 + CTLineGetTypographicBounds($1.line, nil, nil, nil) }
    }

    /// What the letters take up side by side, with no kerning.
    private func apart(_ text: String) -> Double {
        text.reduce(0) { $0 + width(String($1), style()) }
    }

    @Test func noLetterSpacingKeepsTheFontsKerning() {
        #expect(width("AVATAR", style()) < apart("AVATAR") - 10)
        // As good as no spacing sets the same: nothing jumps at 0, as a
        // Letter Spacing action passes it.
        for near in [0.001, -0.001] {
            #expect(abs(width("AVATAR", style()) - width("AVATAR", style(near))) < 0.1)
        }
        #expect(abs(width("AVATAR", style(5)) - width("AVATAR", style()) - 30) < 0.01)
    }

    @Test func theKernFeatureTurnsKerningOnAndOff() {
        #expect(width("AVATAR", style(kern: 1)) == width("AVATAR", style()))
        #expect(abs(width("AVATAR", style(kern: 0)) - apart("AVATAR")) < 0.01)
        // Off, the letters keep their spacing.
        for spacing in [5.0, -5] {
            #expect(abs(width("AVATAR", style(spacing, kern: 0)) - apart("AVATAR") - spacing * 6) < 0.01)
        }
    }

    @Test func aRunWithoutSpacingInASpacedTextIsKerned() {
        let tight = TextRun(start: 0, length: 6, letterSpacing: 0)
        #expect(abs(width("AVATAR", style(10, runs: [tight])) - width("AVATAR", style())) < 0.01)
        #expect(abs(width("AVATAR", style(10, kern: 0, runs: [tight])) - apart("AVATAR")) < 0.01)
        // And a spaced run in a text without.
        let loose = TextRun(start: 0, length: 6, letterSpacing: 10)
        #expect(abs(width("AVATAR", style(runs: [loose])) - width("AVATAR", style(10))) < 0.01)
    }

    /// A counter holds its width while it counts, and its words are kerned
    /// as the rest of the text is.
    @Test(arguments: [0.0, 4]) func aCountersFiguresAreNotKerned(spacing: Double) {
        #expect(width("1111", style()) < apart("1111") - 5)
        for (a, b) in [("1111", "2222"), ("$11.11", "$20.28"), ("11%", "28%"), ("1,711", "2,828")] {
            #expect(abs(width(a, style(spacing, counting: true)) - width(b, style(spacing, counting: true))) < 0.01, "\(a) \(b)")
        }
        #expect(abs(width("AVATAR 28", style(spacing, counting: true)) - width("AVATAR 28", style(spacing))) < 0.01)
        // An emoji beside a figure stays whole.
        #expect(abs(width("\u{1F525}28", style(spacing, counting: true)) - width("\u{1F525}28", style(spacing))) < 0.01)
        // A run's own spacing holds on its figures.
        let run = TextRun(start: 0, length: 4, letterSpacing: 10)
        #expect(abs(width("2828", style(spacing, counting: true, runs: [run])) - apart("2828") - 40) < 0.01)
    }

    /// A box saved while kerning was off is measured again as it is drawn,
    /// and keeps its place by its alignment.
    @Test(arguments: [(TextAlignment.left, 0.0), (.center, 0.5), (.right, 1)])
    func anOlderBoxKeepsItsPlace(alignment: TextAlignment, share: Double) throws {
        let text = TextContent(text: "AVATAR", fontFamily: "Helvetica", fontSize: 100, alignment: alignment)
        let old = Size2(TextLayout.size(of: "AVATAR", style: style(kern: 0), width: nil).width, 100)
        var layer = Layer(name: "T", content: .text(text), size: old, position: Vec2(500, 300))
        layer.transform.anchor = Vec2(old.width / 2, 50)
        let scene = evaluate(Project(layers: [layer]), at: 0)
        #expect(scene.layers[0].size.width < old.width - 10)
        let corners = try #require(scene.worldCorners(of: layer.id))
        let before = 500 - old.width / 2 + old.width * share
        #expect(abs(corners[0].x + (corners[1].x - corners[0].x) * share - before) < 1e-6)
    }
}
