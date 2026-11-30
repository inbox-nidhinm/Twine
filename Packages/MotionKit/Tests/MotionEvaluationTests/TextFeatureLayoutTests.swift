import Foundation
import CoreText
import Testing
import MotionModel
@testable import MotionEvaluation

/// OpenType features reach the set text, in fonts every Mac has: SF Pro
/// (the system font) and Avenir Next.
@Suite struct TextFeatureLayoutTests {
    private func style(_ family: String, _ features: [String: Int] = [:]) -> TextStyle {
        TextStyle(fontFamily: family, fontWeight: 400, fontSize: 40, alignment: .left, letterSpacing: 0, lineHeight: nil,
                  features: features)
    }

    private func glyphs(_ text: String, _ style: TextStyle) -> [CGGlyph] {
        TextLayout.layout(text, style: style, width: nil).lines.flatMap { line in
            ((CTLineGetGlyphRuns(line.line) as? [CTRun]) ?? []).flatMap { run in
                var g = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(), &g)
                return g
            }
        }
    }

    @Test func aStylisticSetChangesTheGlyphs() {
        let plain = glyphs("6969", style("SF Pro"))
        let set = glyphs("6969", style("SF Pro", ["ss01": 1]))
        #expect(plain.count == 4)
        #expect(plain != set)
    }

    @Test func tabularFiguresWidenOnes() {
        let plain = TextLayout.size(of: "1111", style: style("SF Pro"), width: nil)
        let tabular = TextLayout.size(of: "1111", style: style("SF Pro", ["tnum": 1]), width: nil)
        #expect(tabular.width > plain.width)
    }

    @Test func turningLigaturesOffSplitsThem() {
        let joined = glyphs("fifl", style("Avenir Next"))
        let apart = glyphs("fifl", style("Avenir Next", ["liga": 0]))
        #expect(joined.count < apart.count)
        #expect(apart.count == 4)
    }

    @Test func fontsListTheFeaturesTheyHave() {
        let system = FontFeatures.of(style("SF Pro")).map(\.tag)
        #expect(system.contains("ss01"))
        #expect(system.contains("tnum"))
        #expect(system.contains("frac"))
        #expect(!system.contains("ccmp"))
        let avenir = FontFeatures.of(style("Avenir Next"))
        #expect(avenir.map(\.tag).contains("dlig"))
        #expect(avenir.map(\.tag).contains("onum"))
        #expect(!avenir.contains { $0.group == .stylisticSets })
        // The font's own name for a set.
        #expect(FontFeatures.of(style("SF Pro")).first { $0.tag == "ss02" }?.name == "Open four")
        // Only what both fonts have.
        let both = FontFeatures.shared(by: [style("SF Pro"), style("Avenir Next")]).map(\.tag)
        #expect(both.contains("liga") && both.contains("frac") && !both.contains("ss01") && !both.contains("dlig"))
    }

    @Test func aResolvedTextCarriesItsFeatures() {
        var content = TextContent(text: "1111", fontFamily: "SF Pro", fontSize: 40)
        content.setFeature("tnum", 1)
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        let layer = Layer(name: "Label", content: .text(content), size: size, position: Vec2(200, 200))
        let resolved = evaluate(Project(layers: [layer]), at: 0).layers[0]
        guard case .text(let t) = resolved.content else { Issue.record("not a text"); return }
        #expect(t.style.features == ["tnum": 1])
        #expect(resolved.size.width == size.width)
        #expect(size.width > TextLayout.size(of: "1111", style: style("SF Pro"), width: nil).width)
    }

    @Test func thePreviewFindsTheLettersAFeatureChanges() {
        let sf = style("SF Pro")
        let (on, off) = FeaturePreview.styles(sf, tag: "ss01")
        // Straight-sided six and nine: only the 6 and the 9 change.
        #expect(FeaturePreview.changes(in: "a69b", on: on, off: off) == IndexSet([1, 2]))
        // A ligature changes both letters it joins.
        let avenir = FeaturePreview.styles(style("Avenir Next"), tag: "liga")
        #expect(FeaturePreview.changes(in: "xfiy", on: avenir.on, off: avenir.off) == IndexSet([1, 2]))
        // Turning one on turns off what it excludes, and leaves the rest.
        let both = FeaturePreview.styles(style("SF Pro", ["tnum": 1, "ss01": 1]), tag: "pnum")
        #expect(both.on.features == ["pnum": 1, "ss01": 1])
        #expect(both.off.features == ["tnum": 1, "ss01": 1])
    }

    @Test func thePreviewShowsTheTextsOwnWordsWhenTheyChange() {
        let sf = style("SF Pro")
        #expect(FeaturePreview.sample(for: "ss01", own: "Call 699\nnow", style: sf) == "Call 699")
        // Nothing in the words changes, so the letters the set changes.
        #expect(FeaturePreview.sample(for: "ss01", own: "Hello", style: sf) == "69")
        #expect(FeaturePreview.sample(for: "ss02", own: "Hello", style: sf) == "4")
        #expect(FeaturePreview.sample(for: "frac", own: "Hello", style: sf) == "1/2 3/4 7/8")
    }
}
