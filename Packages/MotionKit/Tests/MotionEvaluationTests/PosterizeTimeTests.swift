import Foundation
import Testing
import MotionModel
@testable import MotionEvaluation

/// Posterize Time in files and in the scene: while its bar runs, the layer,
/// and all inside it, holds each pose for a step of the bar's rate, counted
/// from 0 s, while layers without one, and this one outside the bar, move
/// every frame.
@Suite struct PosterizeTimeTests {
    private func square(_ name: String = "S") -> Layer {
        var l = Layer(name: name, content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                               fills: [Fill(paint: .color(.white))])),
                      size: Size2(10, 10), position: .zero)
        l.transform.anchor = .zero
        return l
    }

    /// A Posterize Time bar on `layer`, over the first ten seconds unless told.
    private func posterize(_ layer: Layer, _ rate: Double, start: Double = 0, duration: Double = 10,
                           on: Bool = true, row: Int = 0) -> Action {
        Action(target: layer.id, start: start, duration: duration, easing: .linear, isEnabled: on, rowOrder: row,
               spec: .posterizeTime(PosterizeTime(rate: rate)))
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
        let stepped = square("Stepped")
        let smooth = square("Smooth")
        let p = project([stepped, smooth], [slide(stepped), slide(smooth), posterize(stepped, 12)])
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

    @Test func onlyWhileTheBarRuns() {
        let layer = square()
        // From frame 13 (0.2167 s) to frame 40, at 12 fps: smooth before,
        // stepped from the bar's own start (not the step before it), on
        // the 0 s grid after that, and smooth again from its end.
        let p = project([layer], [slide(layer), posterize(layer, 12, start: 13.0 / 60, duration: 27.0 / 60)])
        #expect(near(x(p, layer.id, frame: 12), 120))
        for frame in 13...14 { #expect(near(x(p, layer.id, frame: frame), 130)) }
        for frame in 15...19 { #expect(near(x(p, layer.id, frame: frame), 150)) }
        for frame in 35...39 { #expect(near(x(p, layer.id, frame: frame), 350)) }
        #expect(near(x(p, layer.id, frame: 40), 400))
        #expect(near(x(p, layer.id, frame: 41), 410))
        // An instant one does nothing.
        let q = project([layer], [slide(layer), posterize(layer, 12, duration: 0)])
        #expect(near(x(q, layer.id, frame: 3), 30))
    }

    @Test func theLatestBarToStartWins() {
        let layer = square()
        // 6 fps all along, 12 fps over it from 0.5 s.
        let p = project([layer], [slide(layer), posterize(layer, 6), posterize(layer, 12, start: 0.5, duration: 0.5)])
        #expect(near(x(p, layer.id, frame: 9), 0))
        #expect(near(x(p, layer.id, frame: 35), 350))
        #expect(near(x(p, layer.id, frame: 61), 600))
    }

    @Test func anUnevenRateHoldsPosesForUnevenCounts() {
        let stepped = square()
        let p = project([stepped], [slide(stepped), posterize(stepped, 24)])
        // 24 fps in 60: poses at 0, 1/24, 2/24 s held 3, 2, 3 frames.
        let xs = (0..<8).map { x(p, stepped.id, frame: $0) ?? -1 }
        #expect(xs.map { ($0 * 1000).rounded() / 1000 } == [0, 0, 0, 25, 25, 50, 50, 50])
    }

    @Test func aSwitchedOffBarChangesNothing() {
        let layer = square()
        let p = project([layer], [slide(layer), posterize(layer, 12, on: false)])
        #expect(near(x(p, layer.id, frame: 3), 30))
    }

    @Test func everythingInAPosterisedGroupSteps() {
        let child = square("Child")
        let group = Layer(name: "G", content: .group(GroupContent(children: [child])), size: Size2(10, 10), position: .zero)
        // 10 fps: six frames a pose.
        let p = project([group], [slide(child), posterize(group, 10)])
        #expect(near(x(p, child.id, frame: 5), 0))
        #expect(near(x(p, child.id, frame: 6), 60))
        // Inside a coarser group, the coarser rate wins: 10 fps in 5 fps.
        let r = project([group], [slide(child), posterize(child, 10), posterize(group, 5)])
        #expect(near(x(r, child.id, frame: 6), 0))
        #expect(near(x(r, child.id, frame: 12), 120))
    }

    @Test func aPosterisedMaskSteps() {
        var mask = square("Mask")
        mask.isMask = true
        let masked = square("Masked")
        let p = project([mask, masked], [slide(mask), posterize(mask, 12)])
        #expect(evaluate(p, at: 3.0 / 60).layers[0].mask?.transform == .identity)
        #expect(near(evaluate(p, at: 7.0 / 60).layers[0].mask?.transform.tx, 50))
    }

    @Test func videoStepsToo() {
        let clip = Layer(name: "Clip", content: .video(VideoContent(mediaID: UUID())), size: Size2(10, 10), position: .zero)
        let play = Action(target: clip.id, start: 0, duration: 2, spec: .play(PlayAction()))
        func source(_ frame: Int) -> Double? {
            guard case .video(_, let s, _) = evaluate(project([clip], [play, posterize(clip, 12)]), at: Double(frame) / 60)
                .layers[0].content else { return nil }
            return s
        }
        #expect(near(source(4), 0))
        #expect(near(source(5), 5.0 / 60))
        #expect(near(source(9), 5.0 / 60))
    }

    @Test func aLayerWithOnlyABarIsAsDesigned() {
        let layer = square()
        let p = project([layer], [posterize(layer, 12)])
        let cache = EvaluationCache()
        #expect(evaluate(p, at: 0.3, cache: cache).layer(layer.id)?.position == .zero)
        #expect(ActionTracks(p.actions).isStill(layer.id))
    }

    @Test func motionBlurSpreadsAcrossEachJump() throws {
        let layer = square()
        // A whole frame's shutter at 12 fps is open a twelfth of a second,
        // centred on the held pose: 25 px either side of x 50.
        let p = project([layer], [slide(layer, blur: 1), posterize(layer, 12)])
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
        let layer = square()
        let natural = Easing.preset(.natural, intensity: Easing.standardIntensity)
        var move = Action(target: layer.id, start: 0.4, duration: 1.8, easing: natural,
                          spec: .move(MoveAction(mode: .to, initial: .zero, end: Vec2(1000, 0))))
        var turn = Action(target: layer.id, start: 0.4, duration: 1.8, easing: natural, spec: .rotate(RotateAction(mode: .by, end: 180)))
        move.motionBlur = 1
        turn.motionBlur = 1
        let p = project([layer], [move, turn, posterize(layer, 6)])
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
        // move without the bar, over its own short shutter, is steady.
        let plain = square()
        var plainMove = move
        plainMove.targetLayerID = plain.id
        #expect(evaluate(project([plain], [plainMove]), at: t).layer(plain.id)?.motion != MotionSpread.none)
    }

    @Test func savesAndOpens() throws {
        let layer = square()
        let action = posterize(layer, 8)
        let opened = try JSONDecoder().decode(Action.self, from: JSONEncoder().encode(action))
        #expect(opened.spec == .posterizeTime(PosterizeTime(rate: 8)))
        // A rate left out is 12; one out of range is held to 1 to 120.
        let json = #"{"type":"posterizeTime","posterizeTime":{}}"#
        #expect(try JSONDecoder().decode(ActionSpec.self, from: Data(json.utf8)) == .posterizeTime(PosterizeTime(rate: 12)))
        #expect(PosterizeTime(rate: 500).held.rate == 120)
        #expect(PosterizeTime(rate: 0).held.rate == 1)
    }

    /// Format 13 kept it as a layer effect: each becomes a bar over the
    /// whole composition, switched on or off as it was, and the effect goes.
    @Test func theOldEffectBecomesABar() throws {
        let child = square("Child")
        let group = Layer(name: "G", content: .group(GroupContent(children: [child])), size: Size2(10, 10), position: .zero)
        let shadow = Effect(kind: .dropShadow(DropShadow()))
        var data = try ProjectFormat.encode(Project(composition: Composition(duration: 4), layers: [group], actions: [slide(child)]))
        // Written as format 13 wrote it: the effect on the child, beside a shadow.
        var document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        document["formatVersion"] = 13
        var project = try #require(document["project"] as? [String: Any])
        var layers = try #require(project["layers"] as? [[String: Any]])
        var content = try #require(layers[0]["content"] as? [String: Any])
        var groupJSON = try #require(content["group"] as? [String: Any])
        var children = try #require(groupJSON["children"] as? [[String: Any]])
        let shadowJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(shadow)) as? [String: Any])
        children[0]["effects"] = [shadowJSON, ["id": UUID().uuidString, "isEnabled": true,
                                               "kind": ["type": "posterizeTime", "posterizeTime": ["rate": 6]]]]
        groupJSON["children"] = children
        content["group"] = groupJSON
        layers[0]["content"] = content
        project["layers"] = layers
        document["project"] = project
        data = try JSONSerialization.data(withJSONObject: document)

        let opened = try ProjectFormat.decode(data)
        let bars = opened.actions.filter { $0.spec.kind == .posterizeTime }
        #expect(bars.count == 1)
        #expect(bars.first?.targetLayerID == child.id && bars.first?.start == 0 && bars.first?.duration == 4)
        #expect(bars.first?.spec == .posterizeTime(PosterizeTime(rate: 6)))
        #expect(bars.first?.rowOrder == 1)
        #expect(opened.layers[0].children[0].effects == [shadow])
        #expect(near(x(opened, child.id, frame: 9), 0) && near(x(opened, child.id, frame: 10), 100))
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
