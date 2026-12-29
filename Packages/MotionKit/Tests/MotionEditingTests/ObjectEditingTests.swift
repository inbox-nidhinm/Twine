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
        guard case .model(_, let turn)? = evaluate(project, at: time).layers.first?.content else { return nil }
        return turn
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
