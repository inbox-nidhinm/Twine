import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionEditing

/// 3D objects as layers: their Rotate 3D, their files and their masks.
@Suite struct ObjectEditingTests {
    private func object(_ turn: Turn3D = .none) -> Layer {
        Layer(name: "Tower", content: .model(ModelContent(mediaID: UUID(), turn: turn)), size: Size2(200, 400), position: Vec2(300, 300))
    }

    private func turn(_ project: Project, at time: Double) -> Turn3D? {
        guard case .model(let model)? = evaluate(project, at: time).layers.first?.content else { return nil }
        return model.turn
    }

    @Test func rotate3DAddsUpAndChains() throws {
        let tower = object(Turn3D(x: 5))
        let first = Action(target: tower.id, start: 1, duration: 2, easing: .linear, spec: .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: 360))))
        let second = Action(target: tower.id, start: 3, duration: 1, easing: .linear, spec: .rotate3D(Rotate3DAction(mode: .to, end: Turn3D(x: 5, y: 720, z: 10))))
        let project = Project(layers: [tower], actions: [first, second])
        #expect(turn(project, at: 0) == Turn3D(x: 5))
        #expect(turn(project, at: 2) == Turn3D(x: 5, y: 180))
        #expect(turn(project, at: 3.5) == Turn3D(x: 5, y: 540, z: 5))
        #expect(turn(project, at: 9) == Turn3D(x: 5, y: 720, z: 10))
    }

    @Test func objectsTurnIn3DAndNothingElseDoes() {
        let kinds = ActionFactory.kinds(for: object())
        #expect(kinds.starts(with: [.move, .scale, .rotate3D]) && kinds.contains(.opacity) && kinds.contains(.resize))
        #expect(Set(kinds).isDisjoint(with: [.rotate, .skew, .tilt, .bend, .color, .play]))
        let shape = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 10, maxY: 10), name: "R")
        #expect(!ActionFactory.kinds(for: shape).contains(.rotate3D))
        // One aimed at a shape (as a paste might) does nothing.
        let stray = Action(target: shape.id, start: 0, duration: 1, spec: .rotate3D(Rotate3DAction(end: Turn3D(y: 90))))
        #expect(evaluate(Project(layers: [shape], actions: [stray]), at: 1).layers == evaluate(Project(layers: [shape]), at: 1).layers)
    }

    @Test func swappingAndCarryingKeepTheMotion() throws {
        let tower = object(Turn3D(y: 20))
        let action = Action(target: tower.id, start: 0, duration: 1, spec: .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: 90))))
        let swapped = try #require(ActionGeometry.swappingEnds(action, from: LayerState(design: tower)))
        #expect(swapped.spec == .rotate3D(Rotate3DAction(mode: .by, initial: Turn3D(y: 110), end: Turn3D(y: -90))))
        let absolute = ActionGeometry.switchingMode(action, to: .to, from: LayerState(design: tower))
        #expect(absolute.spec == .rotate3D(Rotate3DAction(mode: .to, end: Turn3D(y: 110))))
        #expect(ActionGeometry.switchingMode(absolute, to: .by, from: LayerState(design: tower)) == action)
        let to = Action(target: tower.id, start: 0, duration: 1, spec: .rotate3D(Rotate3DAction(mode: .to, end: Turn3D(y: 90))))
        let carried = ActionEditing.carried(to, from: ActionOrigin(LayerState(design: tower)), to: ActionOrigin(LayerState(design: object(Turn3D(y: 50)))))
        #expect(carried.spec == .rotate3D(Rotate3DAction(mode: .to, end: Turn3D(y: 120))))
    }

    @Test func theFileKeepsObjectsAndSaysItNeedsThem() throws {
        let tower = object(Turn3D(x: 1, y: 2, z: 3))
        var project = Project(layers: [tower])
        project.media = [MediaAsset(id: tower.model!.mediaID, kind: .model, fileName: "a.glb", originalName: "Tower.glb", contentHash: "x")]
        project.actions = [Action(target: tower.id, start: 0, duration: 1, spec: .rotate3D(Rotate3DAction(mode: .by, initial: Turn3D(), end: Turn3D(y: 360))))]
        let data = try ProjectFormat.encode(project)
        #expect(try ProjectFormat.decode(data) == project)
        func version(_ data: Data) throws -> Int? { (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["formatVersion"] as? Int }
        #expect(try version(data) == 17)
        // One with none still opens in the Twine before.
        #expect(try version(ProjectFormat.encode(Project())) == 15)
    }

    @Test func aMaskSurfaceIsKeptAndRaisesTheFormatOnlyWhenUsed() throws {
        var tower = object(), photo = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 600, maxY: 600), name: "Photo")
        tower.isMask = true
        photo.maskSurface = "Inside"
        var project = Project(layers: [tower, photo])
        project.media = [MediaAsset(id: tower.model!.mediaID, kind: .model, fileName: "a.glb", originalName: "Tower.glb", contentHash: "x")]
        func version(_ data: Data) throws -> Int? { (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["formatVersion"] as? Int }
        let data = try ProjectFormat.encode(project)
        #expect(try version(data) == 18 && ProjectFormat.decode(data) == project)
        project.layers[1].maskSurface = nil
        let plain = try ProjectFormat.encode(project)
        #expect(try version(plain) == 17 && !String(decoding: plain, as: UTF8.self).contains("maskSurface"))
    }

    @Test func theMaskOverALayerIsTheNearestBehindIt() {
        func box(_ name: String, mask: Bool = false) -> Layer {
            var l = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 10, maxY: 10), name: name)
            l.isMask = mask
            return l
        }
        let under = box("Under"), first = box("First", mask: true), a = box("A"), second = box("Second", mask: true), b = box("B")
        let project = Project(layers: [under, first, a, second, b])
        #expect(project.mask(over: under.id) == nil && project.mask(over: a.id)?.id == first.id && project.mask(over: b.id)?.id == second.id)
        #expect(project.mask(over: second.id) == nil && project.mask(over: UUID()) == nil)
    }

    /// An object whose file has parts that move plays them from a bar, and is
    /// still there without one.
    @Test func aMovingObjectHasAPlayBar() throws {
        func file(_ duration: Double?) -> MediaAsset {
            MediaAsset(kind: .model, fileName: "a.glb", originalName: "Mill.glb", contentHash: UUID().uuidString, pixelWidth: 500, pixelHeight: 1000, duration: duration)
        }
        let moving = file(2), still = file(nil), short = file(1)
        var mill = object()
        mill.model?.mediaID = moving.id
        let bar = Action(target: mill.id, start: 1, duration: 1.5, spec: .play(PlayAction(trimStart: 0.5)))
        let turn = Action(target: mill.id, start: 0, duration: 1, spec: .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: 90))))
        var project = Project(layers: [mill], actions: [bar, turn], media: [moving, still, short])
        #expect(ActionFactory.kinds(for: mill, in: project).contains(.play) && !ActionFactory.kinds(for: object(), in: project).contains(.play))
        #expect(ActionFactory.kinds(for: [mill, mill], in: project).contains(.play))
        func time(_ at: Double) -> Double? {
            guard case .model(let o)? = evaluate(project, at: at).layers.first?.content else { return nil }
            return o.time
        }
        #expect(time(0) == 0.5 && time(2) == 1.5 && time(9) == 2)

        // Swapped for a shorter one, the bar starts as early as it can; for
        // one that stands still, it goes; for one that moves, one comes.
        let kept = PictureEditing.plays(replacing: mill, with: short, at: 0, in: project)
        guard case .updateActions(let changed)? = kept.first, case .play(let play)? = changed.first?.spec else { Issue.record("no change"); return }
        #expect(kept.count == 1 && changed.map(\.id) == [bar.id] && play.trimStart == 0)
        #expect(PictureEditing.plays(replacing: mill, with: moving, at: 0, in: project).isEmpty)
        for command in PictureEditing.plays(replacing: mill, with: still, at: 0, in: project) { try command.apply(to: &project) }
        #expect(project.actions.map(\.id) == [turn.id])
        for command in PictureEditing.plays(replacing: mill, with: moving, at: 3, in: project) { try command.apply(to: &project) }
        #expect(project.actions.count == 2 && project.actions[1].start == 3 && project.actions[1].duration == 2)

        // Deleting its bar leaves the object, and opening gives none back.
        try MediaPlays.deleting([project.actions[1].id], in: project).apply(to: &project)
        #expect(project.layers.map(\.id) == [mill.id] && MediaPlays.withPlayBars(project).actions == project.actions)
        #expect(time(5) == 0)
    }

    @Test func theLookIsKeptAndLeftOutWhenPlain() throws {
        let look = ModelContent(mediaID: UUID(), turn: Turn3D(y: 3), perspective: 0.4, light: ObjectLight(angle: 90, height: 10), color: RGBA(hex: "E8762D"), shading: 0.5)
        #expect(try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(look)) == look)
        // One from before there was any of it, and one with nothing set.
        let plain = ModelContent(mediaID: UUID()), data = try JSONEncoder().encode(plain)
        #expect((try JSONSerialization.jsonObject(with: data) as? [String: Any])?.keys.sorted() == ["mediaID"])
        #expect(try JSONDecoder().decode(ModelContent.self, from: data) == plain)
        // The light is where its angles say, y running down.
        let above = ObjectLight(angle: 0, height: 0).direction, right = ObjectLight(angle: 90, height: 0).direction, front = ObjectLight(angle: 12, height: 90).direction
        #expect(above.y < -0.999 && right.x > 0.999 && front.z > 0.999)
        let broken = ObjectLight(angle: .nan, height: .infinity).direction
        #expect(broken.x.isFinite && broken.y.isFinite && broken.z.isFinite)
    }

    @Test func itsColourIsOneOfTheSelectionsAndTheDocuments() throws {
        var tower = object()
        #expect(SelectionColors.entries(in: Project(layers: [tower]), under: [tower.id]).isEmpty)
        tower.model?.color = RGBA(hex: "E8762D")
        var project = Project(layers: [tower])
        #expect(project.documentColors(limit: 9).contains(RGBA(hex: "E8762D")!))
        let entry = try #require(SelectionColors.entries(in: project, under: [tower.id]).first)
        try #require(SelectionColors.setting(entry.places, to: RGBA(hex: "112233")!, in: project)).apply(to: &project)
        #expect(project.layers[0].model?.color == RGBA(hex: "112233"))
    }

    @Test func theObjectIsTheMaskWhereverItIs() throws {
        let photo = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 600, maxY: 600), name: "Photo")
        for layers in [[photo, object()], [object(), photo]] {
            var project = Project(layers: layers)
            let tower = try #require(layers.first { $0.model != nil })
            let before = evaluateDesign(project).bounds(of: tower.id)
            try Masking.useAsMask(layers.map(\.id), in: project).apply(to: &project)
            let group = try #require(project.layers.first)
            #expect(project.layers.count == 1 && group.children.map(\.id) == [tower.id, photo.id])
            #expect(group.children.map(\.isMask) == [true, false])
            #expect(evaluateDesign(project).layer(photo.id)?.mask?.layerID == tower.id)
            var unmasked = project
            unmasked.layers[0].children[0].isMask = false
            #expect(evaluateDesign(unmasked).bounds(of: tower.id) == before, "nothing moved")
        }
        // Two objects: the one at the back, as ever.
        let a = object(), b = object()
        #expect(Masking.mask(of: [b.id, a.id], in: Project(layers: [a, b])) == a.id)
    }

    @Test func aNewObjectFitsTheComposition() {
        let asset = MediaAsset(kind: .model, fileName: "a.glb", originalName: "Tower.glb", contentHash: "x", pixelWidth: 426, pixelHeight: 1000)
        let layer = LayerFactory.media(asset, center: Vec2(960, 540), fitting: Size2(1920, 1080), name: "Tower")
        #expect(layer.size == Size2(368, 864) && layer.keepsProportions && layer.model?.mediaID == asset.id)
    }
}
