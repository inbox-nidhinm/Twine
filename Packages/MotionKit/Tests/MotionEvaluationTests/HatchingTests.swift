import Foundation
import Testing
import MotionModel
@testable import MotionEvaluation

/// The Charcoal Hatching effect in files and in the scene: it saves and
/// opens, a file with settings left out or out of range still opens, held
/// to Figma's ranges, and the first one switched on is what a layer shows.
@Suite struct HatchingTests {
    private func layer(_ effects: [Effect]) -> Layer {
        var l = Layer(name: "Photo", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                 fills: [Fill(paint: .solid(.black))])),
                      size: Size2(200, 100), position: Vec2(100, 50))
        l.effects = effects
        return l
    }

    @Test func savesAndOpens() throws {
        var h = Hatching(gap: 4, weight: 1.4, invert: true)
        h.paper = RGBA(0.98, 0.96, 0.94)
        let project = Project(composition: Composition(width: 200, height: 100), layers: [layer([Effect(kind: .hatching(h))])])
        let opened = try ProjectFormat.decode(ProjectFormat.encode(project))
        #expect(opened.layers[0].effects[0].kind == .hatching(h))
    }

    @Test func settingsLeftOutTakeFigmasStart() throws {
        let json = #"{"type":"hatching","hatching":{"gap":3}}"#
        let kind = try JSONDecoder().decode(EffectKind.self, from: Data(json.utf8))
        var expected = Hatching()
        expected.gap = 3
        #expect(kind == .hatching(expected))
    }

    @Test func heldToFigmasRanges() {
        let h = Hatching(gap: 5000, weight: -1, angle: .nan, soft: 1, amount: 3).held
        #expect(h.gap == 40)
        #expect(h.weight == 0.25)
        #expect(h.angle == 58)
        #expect(h.soft == 0.04)
        #expect(h.amount == 1)
    }

    @Test func theFirstSwitchedOnCounts() {
        let off = Effect(isEnabled: false, kind: .hatching(Hatching(gap: 10)))
        let first = Effect(kind: .hatching(Hatching(gap: 20)))
        let second = Effect(kind: .hatching(Hatching(gap: 30)))
        let project = Project(composition: Composition(width: 200, height: 100), layers: [layer([off, first, second])])
        #expect(evaluate(project, at: 0).layers[0].hatching.hatching?.gap == 20)
        let none = Project(composition: Composition(width: 200, height: 100),
                           layers: [layer([Effect(kind: .hatching(Hatching(amount: 0)))])])
        #expect(evaluate(none, at: 0).layers[0].hatching == .none)
    }
}
