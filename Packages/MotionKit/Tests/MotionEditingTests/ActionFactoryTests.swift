import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionEditing

@Suite struct ActionFactoryTests {
    private let square = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 100, maxY: 50), name: "S")

    private func make(_ kind: ActionKind, at time: Double = 1, state: LayerState? = nil) -> Action {
        ActionFactory.make(kind, for: square, at: time, state: state ?? LayerState(design: square),
                           frameRate: .fps60, rowOrder: 3)
    }

    @Test func newActionsStartAtThePlayheadAndRunHalfASecond() {
        let a = make(.move, at: 1.004)
        #expect(a.start == 1)          // landed on a frame
        #expect(a.duration == 0.5)
        #expect(a.targetLayerID == square.id)
        #expect(a.rowOrder == 3)
        #expect(a.easing == .default)
        #expect(a.name == "Move")
    }

    @Test func everyKindVisiblyDoesSomething() {
        var stroked = square
        if case .shape(var shape) = stroked.content {
            shape.strokes = [Stroke(paint: .solid(.black), width: 2, dashPattern: [6, 4])]
            stroked.content = .shape(shape)
        }
        let text = LayerFactory.text(at: .zero, name: "T")
        let ellipse = LayerFactory.shape(.ellipse, in: Box(minX: 0, minY: 0, maxX: 100, maxY: 100), name: "E")
        let star = LayerFactory.shape(.star, in: Box(minX: 0, minY: 0, maxX: 100, maxY: 100), name: "S")
        let video = Layer(name: "V", content: .video(VideoContent(mediaID: UUID())), size: Size2(10, 10), position: .zero)
        let pen = PathEditing.reshaped(star, to: PathEditing.path(of: star)!).layer
        // A template, which takes Template Setting.
        let template = Templates.frame(.ringStream, filling: Composition(width: 400, height: 300))
        let object = Layer(name: "O", content: .model(ModelContent(mediaID: UUID())), size: Size2(100, 100), position: .zero)
        let layers = [stroked, text, ellipse, star, video, pen, template, object]
        // A card in a frame in 3D, which takes Depth, and the frame Camera.
        var card = square
        card.transform.position = Vec2(200, 150)
        // Set back, so the camera's distance shows on it.
        card.transform.z = -200
        let deep = Layer(name: "F", content: .group(GroupContent(children: [card], frame: FrameStyle(space: Space3D()))),
                         size: Size2(400, 300), position: Vec2(200, 150))
        let spatial = Project(layers: [deep])
        let in3D = ActionFactory.kinds(for: card, in: spatial) + ActionFactory.kinds(for: deep, in: spatial)
        // Between them, every kind is offered somewhere, but presets, which
        // Add Preset offers instead, and template bars, which come with
        // their templates.
        #expect(Set(layers.flatMap { ActionFactory.kinds(for: $0, hasSound: true) } + in3D)
                == Set(ActionKind.allCases).subtracting([.preset, .template]))
        for (layer, kind) in [(card, ActionKind.depth), (deep, .camera)] {
            let a = ActionFactory.make(kind, for: layer, at: 1, state: LayerState(design: layer), frameRate: .fps60, rowOrder: 0)
            let p = Project(layers: [deep], actions: [a])
            #expect(evaluate(p, at: 0.5).layer(card.id) != evaluate(p, at: 5).layer(card.id), "\(kind) changes nothing")
        }
        for layer in layers {
            // Volume is heard, not seen, and Posterize Time only changes how
            // other actions play; each has a test of its own.
            for kind in ActionFactory.kinds(for: layer) where kind != .volume && kind != .posterizeTime {
                let a = ActionFactory.make(kind, for: layer, at: 1, state: LayerState(design: layer),
                                           frameRate: .fps60, rowOrder: 0)
                let p = Project(layers: [layer], actions: [a])
                let before = evaluate(p, at: 0.5), after = evaluate(p, at: 5)
                #expect(before != after, "\(kind) on \(layer.name) changes nothing")
            }
        }
    }

    /// Posterize Time is offered on everything that draws, at the even rate
    /// nearest 12 fps, and never on a sound.
    @Test func posterizeTimeStartsAtAnEvenRate() {
        let audio = Layer(name: "A", content: .audio(AudioContent(mediaID: UUID())), size: Size2(0, 0), position: .zero)
        #expect(!ActionFactory.kinds(for: audio).contains(.posterizeTime))
        #expect(ActionFactory.kinds(for: LayerFactory.text(at: .zero, name: "T")).contains(.posterizeTime))
        #expect(make(.posterizeTime).spec == .posterizeTime(PosterizeTime(rate: 12)))
        let pal = ActionFactory.make(.posterizeTime, for: square, at: 0, state: LayerState(design: square), frameRate: .fps25, rowOrder: 0)
        #expect(pal.spec == .posterizeTime(PosterizeTime(rate: 12.5)))
        #expect(make(.posterizeTime).name == "Posterize Time" && !make(.posterizeTime).canMotionBlur)
    }

    @Test func resizeGrowsFromTheCurrentSize() {
        var state = LayerState(design: square)
        state.size = Size2(200, 100)
        guard case .resize(let r) = make(.resize, state: state).spec else { Issue.record("not a resize"); return }
        #expect(r.end == Size2(240, 120))
    }

    @Test func hideOrShowIsWhicheverIsNotAlreadySo() {
        let hide = make(.visibility)
        #expect(hide.spec == .visibility(VisibilityAction(isVisible: false)))
        #expect(hide.name == "Hide" && hide.duration == 0)
        var hidden = LayerState(design: square)
        hidden.isShown = false
        let show = make(.visibility, state: hidden)
        #expect(show.spec == .visibility(VisibilityAction(isVisible: true)))
        #expect(show.name == "Show")
    }

    @Test func kindsFollowTheLayer() {
        let group = LayerFactory.group(in: Box(minX: 0, minY: 0, maxX: 1, maxY: 1), children: [], name: "G")
        let audio = Layer(name: "A", content: .audio(AudioContent(mediaID: UUID())), size: Size2(0, 0), position: .zero)
        // A filled rectangle with no stroke: everything but Stroke and Trim.
        #expect(ActionFactory.kinds(for: square) == [.move, .scale, .rotate, .skew, .tilt, .depth, .bend, .opacity, .resize, .visibility,
                                                     .zIndex, .posterizeTime, .color, .cornerRadius, .shadow, .innerShadow, .layerBlur, .backgroundBlur, .glass])
        #expect(!ActionFactory.kinds(for: group).contains(.resize))
        // In a frame in 3D depth orders the layers, so Z-Index is not offered.
        let deep = Layer(name: "F", content: .group(GroupContent(children: [square], frame: FrameStyle(space: Space3D()))),
                         size: Size2(400, 300), position: Vec2(200, 150))
        #expect(ActionFactory.kinds(for: square, in: Project(layers: [square])).contains(.zIndex))
        #expect(!ActionFactory.kinds(for: square, in: Project(layers: [deep])).contains(.zIndex))
        // A new one is instant, in front of the siblings still at 0.
        let z = make(.zIndex)
        #expect(z.duration == 0 && z.isInstant)
        #expect(z.spec == .zIndex(ZIndexAction(index: 1)))
        // Glass bends within an outline: an open line has none to bend in.
        let line = Layer(name: "L", content: .shape(ShapeContent(geometry: .line, fills: [])), size: Size2(100, 0), position: .zero)
        #expect(!ActionFactory.kinds(for: line).contains(.glass))
        #expect(ActionFactory.kinds(for: audio) == [.play, .volume])
        let project = Project(layers: [square, group])
        #expect(ActionFactory.kinds(for: [square, group], in: project) == ActionFactory.kinds(for: group))
        #expect(ActionFactory.kinds(for: [], in: project).isEmpty)
        // A sound selected with layers that draw is left out; alone, it keeps its own.
        #expect(ActionFactory.kinds(for: [square, audio], in: project) == ActionFactory.kinds(for: square))
        #expect(ActionFactory.kinds(for: [audio, audio], in: project) == [.play, .volume])
    }

    @Test func aNewVolumeFadesOutOrIn() {
        let sound = Layer(name: "A", content: .audio(AudioContent(mediaID: UUID())), size: Size2(0, 0), position: .zero)
        var state = LayerState(design: sound)
        let out = ActionFactory.make(.volume, for: sound, at: 0, state: state, frameRate: .fps60, rowOrder: 0)
        #expect(out.spec == .volume(VolumeAction(end: 0)))
        #expect(out.duration == 1)
        state.volume = 0
        let back = ActionFactory.make(.volume, for: sound, at: 0, state: state, frameRate: .fps60, rowOrder: 0)
        #expect(back.spec == .volume(VolumeAction(end: 1)))
    }

    @Test func newRowsGoAfterEveryOther() {
        var project = Project(layers: [square])
        #expect(ActionFactory.nextRowOrder(in: project) == 0)
        project.actions = [make(.move), make(.scale)]
        #expect(ActionFactory.nextRowOrder(in: project) == 4)
    }
}
