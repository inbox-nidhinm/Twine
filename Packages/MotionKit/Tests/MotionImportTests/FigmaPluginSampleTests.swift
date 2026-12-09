import Foundation
import Testing
import MotionModel
import MotionEvaluation
import MotionEditing
@testable import MotionImport

/// The copy the plugin itself makes (FigmaPlugin/test/run.js writes it from
/// a stand-in for Figma), read as Twine reads a paste: the two halves agree.
@Suite struct FigmaPluginSampleTests {
    private var sample: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../FigmaPlugin/test/sample-payload.json")
            .standardizedFileURL
    }

    @Test func thePluginsOwnCopyPastes() throws {
        let text = try String(contentsOf: sample, encoding: .utf8)
        let r = try FigmaImport.read(text)
        let card = try #require(r.layers.first)
        #expect(card.isFrame && card.name == "Card" && card.size == Size2(320, 200))
        #expect(r.bounds == Box(minX: 100, minY: 50, maxX: 420, maxY: 250))
        let names = card.children.map(\.name)
        #expect(names == ["Photo", "Title", "Mixed", "Leaning", "Slanted", "Sheared", "Icon", "Painted Regions", "Masked", "Dial", "Rule", "Note", "Rounded Polygon", "Stacked"])
        let photo = card.children[0]
        #expect(photo.picture?.paint.mode == .fill && photo.transform.position == Vec2(76, 56))
        guard case .text(let title) = card.children[1].content else { Issue.record("title is not text"); return }
        #expect(title.fontFamily == "Inter" && title.fontWeight == 600 && abs(title.letterSpacing + 0.48) < 1e-9)
        guard case .text(let mixed) = card.children[2].content, case .text(let leaning) = card.children[3].content else {
            Issue.record("mixed and italic text are not texts")
            return
        }
        // The first stretch sets the text's own style; the second differs from it.
        #expect(mixed.fontWeight == 700 && mixed.color == RGBA(1, 0, 0, 1) && mixed.more.underline)
        #expect(mixed.more.runs == [TextRun(start: 2, length: 3, fontWeight: 600, color: RGBA(0.1, 0.1, 0.1, 1), underline: false)])
        #expect(leaning.more.italic && leaning.more.runs.isEmpty)
        // Skewed in Figma, and still a shape and text, slanted as Figma has them.
        let slanted = card.children[4], sheared = card.children[5]
        #expect(slanted.look != nil && abs(slanted.transform.skew.x - atan(0.4) * 180 / .pi) < 1e-9)
        guard case .text = sheared.content else { Issue.record("sheared is not text"); return }
        #expect(abs(sheared.transform.skew.x - atan(0.3) * 180 / .pi) < 1e-9)
        #expect(card.children[6].look?.fillRule == .evenOdd)
        // Figma keeps a vector's rounded points on its network: the one at
        // the top right comes in carrying its radius, the rest sharp.
        guard case .path(let icon)? = card.children[6].look?.geometry else { Issue.record("icon is not a path"); return }
        #expect(icon.subpaths[0].points.map(\.cornerRadius) == [0, 4, 0, 0])
        #expect(icon.subpaths[1].points.allSatisfy { $0.cornerRadius == 0 })
        #expect(card.children[12].look?.geometry == .polygon(sides: 6, cornerRadius: 5), "a rounded polygon stays one")
        #expect(card.children[7].isGroup, "Figma's SVG, read into a group")
        let masked = card.children[8]
        #expect(masked.children[0].isMask && !masked.children[1].isMask, "Figma's mask comes in as a mask")
        // Turned a quarter in Figma: it starts pointing down.
        guard case .angularGradient(let dial)? = card.children[9].look?.fills.first?.paint else { Issue.record("no angular gradient"); return }
        #expect(close(dial.start, Vec2(0.5, 0.5)) && close(dial.end, Vec2(0.5, 1)) && dial.stops.map(\.position) == [0, 1])
        #expect(card.effects.count == 2, "the shadow and the noise")
        // The stand-in gives the photo and every drawing the same bytes,
        // which are kept once.
        #expect(r.media.count == 1)
    }

    private func close(_ a: Vec2, _ b: Vec2) -> Bool { abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 }
}
