import Foundation
import Testing
import MotionModel
@testable import MotionEvaluation

/// Posterize Time in files and in the scene: a posterised layer, and all
/// inside it, holds each pose for a step of its own rate, counted from 0 s,
/// while layers without it move every frame.
@Suite struct PosterizeTimeTests {
    private func square(_ name: String = "S", effects: [Effect] = []) -> Layer {
        var l = Layer(name: name, content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                               fills: [Fill(paint: .color(.white))])),
                      size: Size2(10, 10), position: .zero)
        l.transform.anchor = .zero
        l.effects = effects
        return l
    }

    private func posterize(_ rate: Double, on: Bool = true) -> Effect {
        Effect(isEnabled: on, kind: .posterizeTime(PosterizeTime(rate: rate)))
    }

    /// A move of 600 px a second, from x 0.
    private func slide(_ layer: Layer, blur: Double? = nil) -> Action {
        var a = Action(target: layer.id, start: 0, duration: 1, easing: .linear,
                       spec: .move(MoveAction(mode: .to, initial: .zero, end: Vec2(600, 0))))
        a.motionBlur = blur
        return a
    }

    /// 60 fps, the default.
    private func project(_ layers: [Layer], _ actions: [Action]) -> Project {
        Project(composition: Composition(width: 400, height: 400, frameRate: .fps60), layers: layers, actions: actions)
    }

    private func x(_ project: Project, _ id: UUID, frame: Int) -> Double? {
        evaluate(project, at: Double(frame) / 60).layer(id)?.position.x
    }

    private func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }

    @Test func aPosterisedLayerHoldsEachPoseWhileOthersMove() {
        let stepped = square("Stepped", effects: [posterize(12)])
        let smooth = square("Smooth")
        let p = project([stepped, smooth], [slide(stepped), slide(smooth)])
        // 12 fps in 60: each pose holds five frames, and the frame a step
        // starts on is that step, not the one before.
        for frame in 0...4 { #expect(near(x(p, stepped.id, frame: frame), 0)) }
        for frame in 5...9 { #expect(near(x(p, stepped.id, frame: frame), 50)) }
        #expect(near(x(p, stepped.id, frame: 10), 100))
        #expect(near(x(p, stepped.id, frame: 59), 550))
        for frame in 0...10 { #expect(near(x(p, smooth.id, frame: frame), Double(frame) * 10)) }
        // Between frames too.
        #expect(near(evaluate(p, at: 0.1666).layer(stepped.id)?.position.x, 50))
    }

    @Test func anUnevenRateHoldsPosesForUnevenCounts() {
        let stepped = square(effects: [posterize(24)])
        let p = project([stepped], [slide(stepped)])
        // 24 fps in 60: poses at 0, 1/24, 2/24 s held 3, 2, 3 frames.
        let xs = (0..<8).map { x(p, stepped.id, frame: $0) ?? -1 }
        #expect(xs.map { ($0 * 1000).rounded() / 1000 } == [0, 0, 0, 25, 25, 50, 50, 50])
    }

    @Test func aSwitchedOffEffectChangesNothing() {
        let layer = square(effects: [posterize(12, on: false)])
        let p = project([layer], [slide(layer)])
        #expect(near(x(p, layer.id, frame: 3), 30))
        #expect(layer.posterizeTime == nil)
    }

    @Test func everythingInAPosterisedGroupSteps() {
        let child = square("Child")
        let group = Layer(name: "G", content: .group(GroupContent(children: [child])), size: Size2(10, 10), position: .zero)
        var stepped = group
        stepped.effects = [posterize(10)]
        // 10 fps: six frames a pose.
        let p = project([stepped], [slide(child)])
        #expect(near(x(p, child.id, frame: 5), 0))
        #expect(near(x(p, child.id, frame: 6), 60))
        // A posterised child of a smooth group steps by itself.
        var inner = square("Inner", effects: [posterize(10)])
        inner.transform.anchor = .zero
        let smoothGroup = Layer(name: "G", content: .group(GroupContent(children: [inner])), size: Size2(10, 10), position: .zero)
        let q = project([smoothGroup], [slide(inner)])
        #expect(near(x(q, inner.id, frame: 5), 0))
        // Inside a coarser group, the coarser rate wins: 10 fps in 5 fps.
        var outer = group
        outer.effects = [posterize(5)]
        outer.children = [inner]
        let r = project([outer], [slide(inner)])
        #expect(near(x(r, inner.id, frame: 6), 0))
        #expect(near(x(r, inner.id, frame: 12), 120))
    }

    @Test func aPosterisedMaskSteps() {
        var mask = square("Mask", effects: [posterize(12)])
        mask.isMask = true
        let masked = square("Masked")
        let p = project([mask, masked], [slide(mask)])
        #expect(evaluate(p, at: 3.0 / 60).layers[0].mask?.transform == .identity)
        #expect(near(evaluate(p, at: 7.0 / 60).layers[0].mask?.transform.tx, 50))
    }

    @Test func videoStepsToo() {
        var clip = Layer(name: "Clip", content: .video(VideoContent(mediaID: UUID())), size: Size2(10, 10), position: .zero)
        clip.effects = [posterize(12)]
        let play = Action(target: clip.id, start: 0, duration: 2, spec: .play(PlayAction()))
        func source(_ frame: Int) -> Double? {
            guard case .video(_, let s, _) = evaluate(project([clip], [play]), at: Double(frame) / 60).layers[0].content else { return nil }
            return s
        }
        #expect(near(source(4), 0))
        #expect(near(source(5), 5.0 / 60))
        #expect(near(source(9), 5.0 / 60))
    }

    @Test func motionBlurSpreadsAcrossEachJump() throws {
        let layer = square(effects: [posterize(12)])
        // A whole frame's shutter at 12 fps is open a twelfth of a second,
        // centred on the held pose: 25 px either side of x 50.
        let p = project([layer], [slide(layer, blur: 1)])
        guard case .exact(let moments) = try #require(evaluate(p, at: 7.0 / 60, motionBlur: .export).layer(layer.id)).motion else {
            Issue.record("not blurred"); return
        }
        #expect(near(moments.first?.tx, 25) && near(moments.last?.tx, 75))
        // Without it, the shutter is a 60th of a second.
        let smooth = square()
        let q = project([smooth], [slide(smooth, blur: 1)])
        guard case .exact(let plain) = try #require(evaluate(q, at: 0.5, motionBlur: .export).layer(smooth.id)).motion else {
            Issue.record("not blurred"); return
        }
        #expect(near(plain.first?.tx, 295) && near(plain.last?.tx, 305))
    }

    /// An eased move that turns too, at 6 fps: across a whole step the
    /// motion speeds up, too uneven for steady copies, so they run evenly
    /// from the first place to the last, and an export draws the real moments.
    @Test func anEasedTurningMoveStillBlurs() throws {
        let layer = square(effects: [posterize(6)])
        let natural = Easing.preset(.natural, intensity: Easing.standardIntensity)
        var move = Action(target: layer.id, start: 0.4, duration: 1.8, easing: natural,
                          spec: .move(MoveAction(mode: .to, initial: .zero, end: Vec2(1000, 0))))
        var turn = Action(target: layer.id, start: 0.4, duration: 1.8, easing: natural, spec: .rotate(RotateAction(mode: .by, end: 180)))
        move.motionBlur = 1
        turn.motionBlur = 1
        let p = project([layer], [move, turn])
        let t = 72.0 / 60
        let resolved = try #require(evaluate(p, at: t).layer(layer.id))
        guard case .spread(let start, let step, let count) = resolved.motion else { Issue.record("no spread"); return }
        var reached = start
        for _ in 1..<count { reached = step.then(reached) }
        // The last copy is the layer as it is a twelfth of a second on.
        let tracks = ActionTracks(p.actions)
        let end = tracks.state(of: layer, at: 7.0 / 6 + 1.0 / 12)
        let corner = try #require(reached.apply(Vec2(10, 10)))
        let truth = Affine.layer(position: end.position, anchor: .zero, scale: end.scale, rotation: end.rotation)
            .apply(Vec2(10, 10))
        #expect(abs(corner.x - truth.x) < 1e-6 && abs(corner.y - truth.y) < 1e-6)
        guard case .exact(let moments) = try #require(evaluate(p, at: t, motionBlur: .export).layer(layer.id)).motion else {
            Issue.record("not exact"); return
        }
        #expect(moments.count == 16)
        // A layer that is not posterised keeps the steady check: the same
        // move without the effect, over its own short shutter, is steady.
        let plain = square()
        var plainMove = move
        plainMove.targetLayerID = plain.id
        #expect(evaluate(project([plain], [plainMove]), at: t).layer(plain.id)?.motion != MotionSpread.none)
    }

    @Test func savesAndOpens() throws {
        let layer = square(effects: [posterize(8)])
        let opened = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(opened.effects[0].kind == .posterizeTime(PosterizeTime(rate: 8)))
        // A rate left out is 12; one out of range is held to 1 to 120.
        let json = #"{"type":"posterizeTime","posterizeTime":{}}"#
        #expect(try JSONDecoder().decode(EffectKind.self, from: Data(json.utf8)) == .posterizeTime(PosterizeTime(rate: 12)))
        #expect(PosterizeTime(rate: 500).held.rate == 120)
        #expect(PosterizeTime(rate: 0).held.rate == 1)
    }

    @Test func evenRatesDivideTheComposition() {
        #expect(PosterizeTime.evenRates(for: .fps60) == [30, 20, 15, 12, 10, 7.5, 6, 5])
        #expect(PosterizeTime.evenRates(for: .fps24) == [12, 8, 6, 4, 3, 2])
        #expect(PosterizeTime.evenRates(for: .fps25) == [12.5, 5, 2.5])
        #expect(PosterizeTime.standard(for: .fps60).rate == 12)
        #expect(PosterizeTime.standard(for: .fps25).rate == 12.5)
        #expect(PosterizeTime.evenRates(for: .fps29_97).count == 8)
        #expect(PosterizeTime.label(7.5) == "7.5" && PosterizeTime.label(12) == "12")
    }
}
