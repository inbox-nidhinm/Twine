import Foundation
import Testing
import CoreGraphics
import IOSurface
import QuartzCore
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// The canvas keeps the drawing of a layer that leaves the scene, for when
/// a Show brings it back, and makes texts' pictures as surfaces
/// (11 December 2026). These hold both against the plain way: everything
/// made anew, texts as images.
@Suite(.serialized) struct HiddenLayersTests {
    private func square(_ fill: RGBA, at origin: Vec2, size: Size2) -> Layer {
        var layer = Layer(name: "S", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero),
                                                                  fills: [Fill(paint: .color(fill))])),
                          size: size, position: origin)
        layer.transform.anchor = .zero
        return layer
    }

    private func words(_ string: String, at origin: Vec2) -> Layer {
        let content = TextContent(text: string, fontFamily: "SF Pro", fontWeight: 900, fontSize: 20, color: RGBA(1, 1, 1))
        var layer = Layer(name: "T", content: .text(content),
                          size: TextLayout.size(of: string, style: TextStyle(content), width: nil), position: origin)
        layer.transform.anchor = .zero
        return layer
    }

    private func visibility(_ layer: Layer, _ shown: Bool, at time: Double) -> Action {
        Action(target: layer.id, start: time, duration: 0, spec: .visibility(VisibilityAction(isVisible: shown)))
    }

    private var composition: Composition {
        Composition(width: 96, height: 64, frameRate: FrameRate(frames: 10), background: Background(color: RGBA(0.2, 0.3, 0.4)))
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        [UInt8]((image.dataProvider?.data ?? Data() as CFData) as Data)
    }

    private func value(_ bytes: [UInt8], _ x: Int, _ y: Int, width: Int = 96) -> [Int] {
        let i = (y * width + x) * 4
        return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]), Int(bytes[i + 3])]
    }

    private func renderer(keeping: Bool = false, surfaces: Bool = false) throws -> OffscreenRenderer {
        let made = try #require(OffscreenRenderer(pixelWidth: 96, pixelHeight: 64))
        made.renderer.keepsHiddenLayers = keeping
        made.renderer.showsTextAsSurfaces = surfaces
        return made
    }

    /// The most any value differs between two drawings.
    private func apart(_ a: [UInt8], _ b: [UInt8]) -> Int {
        #expect(a.count == b.count && !a.isEmpty)
        return zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    /// A card (a square, a text, and a square masked by a circle) that
    /// slides the whole time, hidden from 1 s to 2 s.
    private func card() -> (project: Project, card: Layer) {
        var circle = Layer(name: "M", content: .shape(ShapeContent(geometry: .ellipse(arc: .full), fills: [Fill(paint: .color(RGBA(1, 1, 1)))])),
                           size: Size2(16, 16), position: Vec2(44, 24))
        circle.transform.anchor = .zero
        circle.isMask = true
        let children = [square(RGBA(1, 0, 0), at: .zero, size: Size2(60, 48)), words("Hi", at: Vec2(4, 4)),
                        circle, square(RGBA(0, 1, 0), at: Vec2(40, 20), size: Size2(20, 20))]
        var group = Layer(name: "Card", content: .group(GroupContent(children: children)), size: Size2(60, 48), position: Vec2(4, 8))
        group.transform.anchor = .zero
        let move = Action(target: group.id, start: 0, duration: 3, easing: .linear, spec: .move(MoveAction(mode: .by, end: Vec2(24, 0))))
        return (Project(composition: composition, layers: [group],
                        actions: [move, visibility(group, false, at: 1), visibility(group, true, at: 2)]), group)
    }

    @Test func aLayerBackFromHidingIsDrawnAsOneMadeAnew() throws {
        let project = card().project
        let kept = try renderer(keeping: true), anew = try renderer()
        let before = pixels(try #require(kept.image(of: evaluate(project, at: 0.5))))
        // The card's red, where it is at half a second.
        #expect(value(before, 12, 40)[2] > 200)
        #expect(kept.renderer.layersKeptAside == 0)
        let hidden = pixels(try #require(kept.image(of: evaluate(project, at: 1.5))))
        // Hidden: only the background, and the card with all inside it
        // aside (a mask is not a layer of the scene: its drawing is made
        // again).
        #expect(value(hidden, 30, 40)[2] < 80)
        #expect(kept.renderer.layersKeptAside == 4)
        let back = pixels(try #require(kept.image(of: evaluate(project, at: 2.5))))
        #expect(kept.renderer.layersKeptAside == 0)
        #expect(value(back, 30, 40)[2] > 200)
        // Where it has slid to since, text, mask and all.
        #expect(apart(back, pixels(try #require(anew.image(of: evaluate(project, at: 2.5))))) <= 2)
    }

    @Test func aLayerBackWithoutItsMaskIsWhole() throws {
        var circle = Layer(name: "M", content: .shape(ShapeContent(geometry: .ellipse(arc: .full), fills: [Fill(paint: .color(RGBA(1, 1, 1)))])),
                           size: Size2(32, 32), position: Vec2(16, 16))
        circle.transform.anchor = .zero
        circle.isMask = true
        let red = square(RGBA(1, 0, 0), at: .zero, size: Size2(64, 64))
        let actions = [visibility(red, false, at: 1), visibility(red, true, at: 2)]
        let masked = Project(composition: composition, layers: [circle, red], actions: actions)
        let bare = Project(composition: composition, layers: [red], actions: actions)
        let kept = try renderer(keeping: true), anew = try renderer()
        let first = pixels(try #require(kept.image(of: evaluate(masked, at: 0.5))))
        // Masked: red in the middle, the background in the corner.
        #expect(value(first, 32, 32)[2] > 200 && value(first, 3, 3)[2] < 80)
        _ = kept.image(of: evaluate(masked, at: 1.5))
        #expect(kept.renderer.layersKeptAside == 1)
        // Its mask deleted while it was hidden.
        let back = pixels(try #require(kept.image(of: evaluate(bare, at: 2.5))))
        #expect(value(back, 3, 3)[2] > 200)
        #expect(apart(back, pixels(try #require(anew.image(of: evaluate(bare, at: 2.5))))) <= 2)
    }

    @Test func whatIsAsideForADeletedLayerIsForgotten() throws {
        let made = card()
        let kept = try renderer(keeping: true)
        _ = kept.image(of: evaluate(made.project, at: 0.5))
        _ = kept.image(of: evaluate(made.project, at: 1.5))
        #expect(kept.renderer.layersKeptAside == 4)
        let ids = made.project.layerIDs
        kept.renderer.forgetLayers(ids.contains)
        #expect(kept.renderer.layersKeptAside == 4)
        // The text deleted: its drawing goes, the rest stays.
        var without = made.project
        without.removeLayer(ids.first { id in made.project.layer(withID: id)?.name == "T" }!)
        let left = without.layerIDs
        kept.renderer.forgetLayers(left.contains)
        #expect(kept.renderer.layersKeptAside == 3)
        kept.renderer.keepsHiddenLayers = false
        #expect(kept.renderer.layersKeptAside == 0)
    }

    @Test func anExportKeepsNothingAside() throws {
        let project = card().project
        let plain = try renderer()
        _ = plain.image(of: evaluate(project, at: 0.5))
        _ = plain.image(of: evaluate(project, at: 1.5))
        #expect(plain.renderer.layersKeptAside == 0)
    }

    /// Every layer's contents under `layer`.
    private func contents(in layer: CALayer) -> [AnyObject] {
        (layer.contents.map { [$0 as AnyObject] } ?? []) + (layer.sublayers ?? []).flatMap(contents(in:))
    }

    @Test func aTextAsASurfaceLooksAsItDoesAsAnImage() throws {
        // A whole text, and one a preset brings in letter by letter.
        let whole = words("Twine", at: Vec2(6, 4))
        let lettered = words("Hi", at: Vec2(6, 34))
        let rise = Action(target: lettered.id, start: 0, duration: 1, easing: .preset(.none, intensity: 0),
                          spec: .preset(PresetAction(preset: .fadeIn, unit: .letters, delay: 0.5)))
        let project = Project(composition: composition, layers: [whole, lettered], actions: [rise])
        let held = TextSurface.held
        let surfaces = try renderer(surfaces: true), images = try renderer()
        for time in [0.4, 2.0] {
            let scene = evaluate(project, at: time)
            let a = pixels(try #require(surfaces.image(of: scene))), b = pixels(try #require(images.image(of: scene)))
            #expect(apart(a, b) <= 1)
            // The text's white is there at all.
            #expect(a.contains { $0 > 250 })
        }
        let shown = contents(in: surfaces.renderer.rootLayer)
        #expect(!shown.isEmpty && shown.allSatisfy { CFGetTypeID($0) == IOSurfaceGetTypeID() })
        #expect(contents(in: images.renderer.rootLayer).allSatisfy { CFGetTypeID($0) == CGImage.typeID })
        #expect(TextSurface.held > held)
    }

    @Test func textsPastTheirShareOfSurfacesAreImages() throws {
        let before = TextSurface.held
        var taken: [TextSurface] = []
        while let one = TextSurface(width: 8, height: 8) { taken.append(one) }
        #expect(TextSurface.held == TextSurface.most)
        let content = TextContent(text: "Hi", fontSize: 20)
        let key = TextImage.Key(text: content.text, style: TextStyle(content), color: RGBA(1, 1, 1), width: nil, scale: 2)
        let over = TextImage(key, asSurface: true)
        #expect(over.image != nil && over.contents === over.image)
        taken = []
        #expect(TextSurface.held == before)
        let under = TextImage(key, asSurface: true)
        #expect(under.image == nil && under.contents != nil)
    }
}
