import Testing
import Foundation
import MotionModel
import MotionEditing
import MotionExport
import MotionEvaluation
@testable import MotionAgent

/// A host on a plain store, as the app's is on the open document.
@MainActor
final class TestHost: AgentHost {
    var store: ProjectStore?
    var projectURL: URL? = URL(fileURLWithPath: "/tmp/Test.twine")
    var isAnimating = true
    var playhead = 0.0
    var selectedLayers: Set<UUID> = []
    var selectedActions: Set<UUID> = []
    var newComposition = Composition()
    var newAction: (duration: Double, easing: Easing) = (0.5, .default)
    var opened: URL?
    var exported: AgentExport?
    var surfaces: [String] = []

    init(_ project: Project = Project()) {
        store = ProjectStore(project: project, undoManager: UndoManager())
        store?.undoManager.groupsByEvent = false
    }

    func perform(_ command: EditorCommand) throws { try store?.perform(command) }

    func undo(redo: Bool) -> String? {
        guard let undo = store?.undoManager else { return nil }
        if redo {
            guard undo.canRedo else { return nil }
            let name = undo.redoActionName
            undo.redo()
            return name
        }
        guard undo.canUndo else { return nil }
        let name = undo.undoActionName
        undo.undo()
        return name
    }

    func projects() -> [AgentProject] {
        [AgentProject(name: "Launch", url: URL(fileURLWithPath: "/tmp/Launch.twine"), folder: nil, modified: Date())]
    }
    func openProject(at url: URL) async throws { opened = url }
    func newProject(named name: String?, project: Project) async throws { store = ProjectStore(project: project, undoManager: UndoManager()) }
    func render(at time: Double?, maxSide: Int) async throws -> Data { Data([0x89, 0x50, 0x4E, 0x47]) }
    func importFiles(_ urls: [URL], center: Vec2?) async throws -> [UUID] { [] }
    func objectSurfaces(_ mediaID: UUID) -> [String] { surfaces }
    func fillTemplate(_ frameID: UUID, from slot: Int, with urls: [URL]) async throws {}
    func export(_ request: AgentExport) async throws -> URL {
        exported = request
        return request.url ?? URL(fileURLWithPath: "/tmp/out.mp4")
    }
}

@MainActor
struct TwineAgentTests {
    /// The tool's reply as JSON, failing the test on an error.
    func call(_ agent: TwineAgent, _ name: String, _ args: JSONValue = [:]) async throws -> JSONValue {
        let out = await agent.call(name, args)
        guard case .text(let text)? = out.parts.first else { Issue.record("no text"); return .null }
        #expect(!out.isError, "\(name): \(text)")
        return try JSONValue.parse(Data(text.utf8))
    }

    func refusal(_ agent: TwineAgent, _ name: String, _ args: JSONValue) async -> String {
        let out = await agent.call(name, args)
        #expect(out.isError)
        if case .text(let text)? = out.parts.first { return text }
        return ""
    }

    @Test func aMaskedLayerTakesOneSurface() async throws {
        var tower = Layer(name: "Tower", content: .model(ModelContent(mediaID: UUID())), size: Size2(200, 400), position: Vec2(300, 300))
        tower.isMask = true
        let photo = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 600, maxY: 600), name: "Photo")
        let host = TestHost(Project(layers: [tower, photo])), agent = TwineAgent(host: host)
        host.surfaces = ["Outside", "Inside"]
        func set(_ layer: Layer, _ name: String) -> JSONValue { ["updates": [["id": .string(layer.id.uuidString), "mask_surface": .string(name)]]] }
        _ = try await call(agent, "update_layers", set(photo, "Inside"))
        #expect(host.store?.project.layer(withID: photo.id)?.maskSurface == "Inside")
        #expect(await refusal(agent, "update_layers", set(photo, "Roof")).contains("Outside, Inside"))
        #expect(await refusal(agent, "update_layers", set(tower, "Inside")).contains("3D object masks"))
        _ = try await call(agent, "update_layers", set(photo, "whole"))
        #expect(host.store?.project.layer(withID: photo.id)?.maskSurface == nil)
    }

    @Test func aThreeDObjectIsSetTurnedAndMadeAMask() async throws {
        let tower = Layer(name: "Tower", content: .model(ModelContent(mediaID: UUID())), size: Size2(200, 400), position: Vec2(300, 300))
        let photo = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 600, maxY: 600), name: "Photo")
        // The object in front, as an import leaves it.
        let host = TestHost(Project(layers: [photo, tower])), agent = TwineAgent(host: host)
        let id = JSONValue.string(tower.id.uuidString)
        _ = try await call(agent, "update_layers", ["updates": [["id": id, "object": ["turn": ["y": 30], "depth": 0.4, "light": ["angle": 90],
                                                                                      "color": "#FF8000", "shading": 3]]]])
        let model = try #require(host.store?.project.layer(withID: tower.id)?.model)
        #expect(model.turn == Turn3D(y: 30) && model.perspective == 0.4 && model.light == ObjectLight(angle: 90, height: 40) && model.shading == 1)
        #expect(model.color == RGBA(hex: "FF8000"))
        let back = try await call(agent, "update_layers", ["updates": [["id": id, "object": ["color": "original", "turn": ["x": 5]]]]])
        #expect(host.store?.project.layer(withID: tower.id)?.model?.color == nil)
        let shown = back["layers"]?.array?.first?["object"]
        #expect(shown?["turn"]?["y"]?.number == 30 && shown?["turn"]?["x"]?.number == 5 && shown?["color"]?.string == "original")
        // Refused by name, and nothing changed.
        #expect(await refusal(agent, "update_layers", ["updates": [["id": id, "object": ["spin": 4]]]]).contains("no spin"))
        #expect(await refusal(agent, "update_layers", ["updates": [["id": id, "object": ["turn": ["w": 4]]]]]).contains("no w"))
        #expect(await refusal(agent, "update_layers", ["updates": [["id": .string(photo.id.uuidString), "object": ["depth": 1]]]]).contains("not a 3D object"))
        // The names two presets share go by what they are put on.
        for (name, object, card) in [("Spin", PresetKind.objectSpin, PresetKind.rotateIn), ("Swing", .objectSwing, .swingIn)] {
            for (layer, kind) in [(tower, object), (photo, card)] {
                _ = try await call(agent, "add_preset", ["layer_ids": [.string(layer.id.uuidString)], "preset": .string(name), "motion_blur": 0.5])
                let added = try #require(host.store?.project.actions.last { $0.targetLayerID == layer.id })
                guard case .preset(let settings) = added.spec else { Issue.record("not a preset"); return }
                #expect(settings.preset == kind && added.motionBlur == 0.5)
            }
        }
        _ = try await call(agent, "add_preset", ["layer_ids": [id], "preset": "Turn In", "start": 0])
        #expect(await refusal(agent, "add_preset", ["layer_ids": [.string(photo.id.uuidString)], "preset": "Turn In"]).contains("does not suit"))
        _ = try await call(agent, "add_action", ["layer_ids": [id], "kind": "rotate3D", "values": ["mode": "by", "end": ["x": 0, "y": 720, "z": 0]], "motion_blur": 1])
        #expect(host.store?.project.actions.contains { $0.spec == .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: 720))) && $0.motionBlur == 1 } == true)
        _ = try await call(agent, "arrange_layers", ["operation": "use_as_mask", "layer_ids": [id, .string(photo.id.uuidString)]])
        #expect(host.store?.project.layer(withID: tower.id)?.isMask == true)
        #expect(host.store?.project.layer(withID: photo.id)?.isMask == false)
        // And they are told about.
        let presets = try await call(agent, "describe", ["topic": "presets"])
        #expect(presets["presets"]?["presets"]?.array?.filter { $0["object_only"]?.bool == true }.count == 3)
    }

    @Test func aRectangleGoesInWhereItIsAskedAndUndoesInOneStep() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let reply = try await call(agent, "add_layer", ["type": "rectangle", "x": 100, "y": 50, "width": 300, "height": 200,
                                                        "fill": "#217FD8", "corner_radius": 24, "name": "Card"])
        let id = try #require(UUID(uuidString: reply["id"]?.string ?? ""))
        let layer = try #require(host.store?.project.layer(withID: id))
        #expect(layer.name == "Card")
        #expect(layer.size == Size2(300, 200))
        #expect(ProjectOutline.topLeft(of: layer) == Vec2(100, 50))
        #expect(layer.look?.fills.last?.paint == .solid(RGBA(hex: "217FD8")!))
        #expect(layer.look?.geometry == .rectangle(cornerRadii: CornerRadii(all: 24)))
        #expect(host.undo(redo: false) == "Add Card")
        #expect(host.store?.project.layers.isEmpty == true)
    }

    @Test func textIsPlacedByItsTopLeftAndFitsItsWords() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let reply = try await call(agent, "add_layer", ["type": "text", "text": "Hello there", "x": 40, "y": 60,
                                                        "font_size": 96, "color": "#FF0000"])
        let id = try #require(UUID(uuidString: reply["id"]?.string ?? ""))
        let layer = try #require(host.store?.project.layer(withID: id))
        guard case .text(let t) = layer.content else { Issue.record("not text"); return }
        #expect(t.text == "Hello there")
        #expect(t.fontSize == 96)
        #expect(t.color == RGBA(hex: "FF0000")!)
        #expect(layer.name == "Hello there")
        let corner = ProjectOutline.topLeft(of: layer)
        #expect(abs(corner.x - 40) < 0.001 && abs(corner.y - 60) < 0.001)
        #expect(layer == layer.fittedText())
    }

    @Test func textTakesOpenTypeFeatures() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let id = try await call(agent, "add_layer", ["type": "text", "text": "1111", "opentype_features": ["tnum": true]])["id"]?.string ?? ""
        _ = try await call(agent, "update_layers", ["updates": [["id": .string(id), "opentype_features": ["ss01": 1, "liga": false]]]])
        let layer = try #require(host.store?.project.layer(withID: UUID(uuidString: id)!))
        guard case .text(let t) = layer.content else { Issue.record("not text"); return }
        #expect(t.features == ["tnum": 1, "ss01": 1, "liga": 0])
        #expect(layer == layer.fittedText())
        _ = try await call(agent, "update_layers", ["updates": [["id": .string(id), "opentype_features": ["tnum": .null, "ss01": false, "liga": true]]]])
        guard case .text(let cleared)? = host.store?.project.layer(withID: UUID(uuidString: id)!)?.content else { return }
        #expect(cleared.features == nil)
        #expect(!(await refusal(agent, "update_layers", ["updates": [["id": .string(id), "opentype_features": ["toolong": true]]]])).isEmpty)
    }

    @Test func movingALayerCarriesItsMoveToAlong() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let id = try #require(UUID(uuidString: try await call(agent, "add_layer", ["type": "ellipse", "x": 0, "y": 0])["id"]?.string ?? ""))
        let added = try await call(agent, "add_action", ["layer_ids": [.string(id.uuidString)], "kind": "move", "start": 0.5,
                                                         "duration": 1, "easing": "bounce",
                                                         "values": ["mode": "to", "end": ["x": 500, "y": 400]]])
        let actionID = try #require(UUID(uuidString: added["actions"]?.array?.first?["id"]?.string ?? ""))
        let before = try #require(host.store?.project.actions.first { $0.id == actionID })
        #expect(before.start == 0.5)
        #expect(before.duration == 1)
        #expect(before.easing == .preset(.bounce, intensity: Easing.standardIntensity))
        guard case .move(let move) = before.spec else { Issue.record("not a move"); return }
        #expect(move.mode == .to && move.end == Vec2(500, 400))

        _ = try await call(agent, "update_layers", ["updates": [["id": .string(id.uuidString), "x": 100]]])
        guard case .move(let moved)? = host.store?.project.actions.first(where: { $0.id == actionID })?.spec else { return }
        #expect(moved.end == Vec2(600, 400))
    }

    @Test func aPatchChangesTheFileJSONAndTakesHexColours() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let id = try await call(agent, "add_layer", ["type": "rectangle"])["id"]?.string ?? ""
        _ = try await call(agent, "update_layers", ["updates": [[
            "id": .string(id),
            "patch": ["effects": [["kind": ["type": "dropShadow",
                                            "shadow": ["color": "#000000", "offset": ["x": 0, "y": 8], "blur": 24, "opacity": 0.3]]]],
                      "content": ["shape": ["strokes": [["paint": ["type": "solid", "color": "#00FF00"], "width": 3]]]]],
        ]]])
        let layer = try #require(host.store?.project.layer(withID: UUID(uuidString: id)!))
        #expect(layer.effects.count == 1)
        #expect(layer.look?.strokes.first?.width == 3)
        #expect(layer.look?.strokes.first?.paint == .solid(RGBA(hex: "00FF00")!))
        // The id never changes, whatever the patch says.
        let refused = await agent.call("update_layers", ["updates": [["id": .string(id), "patch": ["opacity": "lots"]]]])
        #expect(refused.isError)
        #expect(host.store?.project.layer(withID: UUID(uuidString: id)!)?.opacity == 1)
    }

    @Test func presetsAreFoundByNameEitherWay() throws {
        #expect(try TwineAgent.preset(named: "Fade").kind == .fadeIn)
        #expect(try TwineAgent.preset(named: "Fade Out").kind == .fadeOut)
        #expect(try TwineAgent.preset(named: "slide-out").kind == .slideOut)
        #expect(try TwineAgent.preset(named: "Letters Rise").isText)
        #expect(throws: AgentError.self) { try TwineAgent.preset(named: "Teleport") }
    }

    @Test func aPresetGoesOnAsOneBarWithItsSettings() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let id = try await call(agent, "add_layer", ["type": "rectangle"])["id"]?.string ?? ""
        let reply = try await call(agent, "add_preset", ["layer_ids": [.string(id)], "preset": "Slide In", "start": 1,
                                                         "settings": ["direction": "left", "distance": 300]])
        let action = try #require(host.store?.project.actions.first)
        #expect(reply["actions"]?.array?.count == 1)
        #expect(action.start == 1)
        guard case .preset(let preset) = action.spec else { Issue.record("not a preset"); return }
        #expect(preset.preset == .slideIn)
        #expect(preset.direction == .left)
        #expect(preset.distance == 300)
    }

    @Test func anActionALayerCannotTakeIsRefusedPlainly() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let id = try await call(agent, "add_layer", ["type": "text", "text": "Hi"])["id"]?.string ?? ""
        let message = await refusal(agent, "add_action", ["layer_ids": [.string(id)], "kind": "resize"])
        #expect(message.contains("cannot take resize"))
        #expect(host.store?.project.actions.isEmpty == true)
    }

    @Test func groupingAndUngroupingKeepTheLayers() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let a = try await call(agent, "add_layer", ["type": "rectangle", "x": 0, "y": 0])["id"]?.string ?? ""
        let b = try await call(agent, "add_layer", ["type": "ellipse", "x": 300, "y": 0])["id"]?.string ?? ""
        let grouped = try await call(agent, "arrange_layers", ["operation": "frame", "layer_ids": [.string(a), .string(b)], "name": "Row"])
        let frameID = try #require(UUID(uuidString: grouped["id"]?.string ?? ""))
        #expect(host.store?.project.layer(withID: frameID)?.isFrame == true)
        #expect(host.store?.project.layer(withID: frameID)?.children.count == 2)
        _ = try await call(agent, "arrange_layers", ["operation": "ungroup", "layer_ids": [.string(frameID.uuidString)]])
        #expect(host.store?.project.layers.count == 2)
    }

    @Test func theOutlineListsLayersFrontFirstWithTheirActions() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        _ = try await call(agent, "add_layer", ["type": "rectangle", "name": "Back"])
        let front = try await call(agent, "add_layer", ["type": "ellipse", "name": "Front"])["id"]?.string ?? ""
        _ = try await call(agent, "add_action", ["layer_ids": [.string(front)], "kind": "opacity", "values": ["initial": 0, "end": 1]])
        let outline = try await call(agent, "get_project")
        #expect(outline["layers"]?.array?.map { $0["name"]?.string } == ["Front", "Back"])
        let action = outline["actions"]?.array?.first
        #expect(action?["kind"]?.string == "opacity")
        #expect(action?["values"]?["initial"]?.number == 0)
        let whole = try await call(agent, "get_project", ["layer_ids": [.string(front)]])
        #expect(whole["layers"]?.array?.first?["id"]?.string == front)
        #expect(whole["actions"]?.array?.count == 1)
    }

    @Test func repliesAreCompact() async throws {
        let agent = TwineAgent(host: TestHost())
        _ = try await call(agent, "add_layer", ["type": "rectangle"])
        let out = await agent.call("get_project", [:])
        guard case .text(let text)? = out.parts.first else { Issue.record("no text"); return }
        #expect(!text.contains("\n"))
        #expect(!text.contains("\" : "))
    }

    /// A project of `groups` groups, each holding `each` rectangles with
    /// `actions` opacity actions apiece.
    func groupedProject(groups: Int, each: Int, actions: Int = 0) -> Project {
        var p = Project()
        for g in 0..<groups {
            let children = (0..<each).map { i in
                LayerFactory.shape(.rectangle, in: Box(origin: Vec2(Double(i), 0), size: Size2(10, 10)), name: "R\(g).\(i)")
            }
            for child in children {
                for n in 0..<actions {
                    p.actions.append(Action(target: child.id, start: Double(n), duration: 0.5, easing: .default,
                                            spec: .opacity(OpacityAction(initial: 0, end: 1))))
                }
            }
            p.layers.append(LayerFactory.group(in: Box(origin: .zero, size: Size2(100, 100)), children: children, name: "G\(g)"))
        }
        return p
    }

    @Test func theOutlineCanBeScopedToAGroupADepthOrAHalf() async throws {
        let p = groupedProject(groups: 3, each: 4, actions: 1)
        let agent = TwineAgent(host: TestHost(p))
        let group = p.layers[1]

        let inside = try await call(agent, "get_project", ["parent_id": .string(group.id.uuidString)])
        #expect(inside["parent_id"]?.string == group.id.uuidString)
        #expect(inside["layers"]?.array?.map { $0["name"]?.string } == ["R1.3", "R1.2", "R1.1", "R1.0"])
        let childIDs = Set(group.children.map(\.id.uuidString))
        #expect(inside["actions"]?.array?.count == 4)
        #expect(inside["actions"]?.array?.allSatisfy { childIDs.contains($0["layer_id"]?.string ?? "") } == true)

        let shallow = try await call(agent, "get_project", ["depth": 1])
        #expect(shallow["layers"]?.array?.count == 3)
        #expect(shallow["layers"]?.array?.first?["child_count"]?.number == 4)
        #expect(shallow["layers"]?.array?.first?["children"] == nil)
        #expect(shallow["actions"]?.array?.isEmpty == true)
        #expect(shallow["depth"] == nil)

        let layersOnly = try await call(agent, "get_project", ["include": "layers"])
        #expect(layersOnly["actions"] == nil)
        #expect(layersOnly["layers"]?.array?.first?["children"]?.array?.first?["action_count"]?.number == 1)
        let actionsOnly = try await call(agent, "get_project", ["include": "actions"])
        #expect(actionsOnly["layers"] == nil)
        #expect(actionsOnly["actions"]?.array?.count == 12)

        #expect(await refusal(agent, "get_project", ["parent_id": .string(group.children[0].id.uuidString)]).contains("group or frame"))
        #expect(await refusal(agent, "get_project", ["include": "everything"]).contains("include"))
    }

    @Test func aLargeProjectsOutlineStopsShortAndSaysSo() async throws {
        // 40 groups of 10: 440 layers, over the limit, so only the groups.
        var big = groupedProject(groups: 40, each: 10)
        big.actions.append(Action(target: big.layers[0].children[0].id, start: 0, duration: 1, easing: .default,
                                  spec: .opacity(OpacityAction(initial: 0, end: 1))))
        let deep = TwineAgent(host: TestHost(big))
        let outline = try await call(deep, "get_project")
        #expect(outline["depth"]?.number == 1)
        #expect(outline["layers"]?.array?.count == 40)
        #expect(outline["layers"]?.array?.first?["child_count"]?.number == 10)
        let asked = try await call(deep, "get_project", ["depth": 2])
        #expect(asked["depth"] == nil)
        #expect(asked["layers"]?.array?.first?["children"]?.array?.count == 10)
        // Asked for only the actions, it lists them all, however deep.
        let actions = try await call(deep, "get_project", ["include": "actions"])
        #expect(actions["depth"] == nil)
        #expect(actions["actions"]?.array?.count == 1)

        // 5 groups of 10 with 5 actions each: 250 actions, over the limit.
        let busy = TwineAgent(host: TestHost(groupedProject(groups: 5, each: 10, actions: 5)))
        let trimmed = try await call(busy, "get_project")
        #expect(trimmed["actions"] == nil)
        #expect(trimmed["actions_left_out"]?.number == 250)
        #expect(trimmed["layers"]?.array?.first?["children"]?.array?.first?["action_count"]?.number == 5)
        let all = try await call(busy, "get_project", ["include": "actions"])
        #expect(all["actions"]?.array?.count == 250)
    }

    @Test func aFlatProjectsOutlineComesInPagesFrontFirst() async throws {
        var p = Project()
        for i in 0..<650 {
            let layer = LayerFactory.shape(.rectangle, in: Box(origin: .zero, size: Size2(10, 10)), name: "L\(i)")
            p.layers.append(layer)
            p.actions.append(Action(target: layer.id, start: 0, duration: 1, easing: .default,
                                    spec: .opacity(OpacityAction(initial: 0, end: 1))))
        }
        let agent = TwineAgent(host: TestHost(p))
        let first = try await call(agent, "get_project", ["include": "layers"])
        #expect(first["layers"]?.array?.count == 300)
        #expect(first["layers"]?.array?.first?["name"]?.string == "L649")
        #expect(first["layers_left_out"]?.number == 350)
        let last = try await call(agent, "get_project", ["offset": 600])
        #expect(last["layers"]?.array?.map { $0["name"]?.string } == (0..<50).reversed().map { "L\($0)" })
        #expect(last["layers_left_out"]?.number == 600)
        // Only the listed layers' actions.
        #expect(last["actions"]?.array?.count == 50)
        // Asked for only the actions, every one comes.
        let actions = try await call(agent, "get_project", ["include": "actions"])
        #expect(actions["actions"]?.array?.count == 650)
        #expect(actions["layers_left_out"] == nil)
    }

    @Test func arrangingGivesBackOnlyTheLayersArranged() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        var ids: [String] = []
        for i in 0..<6 { ids.append(try await call(agent, "add_layer", ["type": "rectangle", "name": .string("L\(i)")])["id"]?.string ?? "") }

        let front = try await call(agent, "arrange_layers", ["operation": "bring_to_front", "layer_ids": [.string(ids[0])]])
        let moved = try #require(front["layers"]?.array)
        #expect(moved.map { $0["id"]?.string } == [ids[0]])
        #expect(moved[0]["index"]?.number == 5)
        #expect(moved[0]["parent_id"] == .null)

        let framed = try await call(agent, "arrange_layers", ["operation": "frame", "layer_ids": [.string(ids[1]), .string(ids[2])], "name": "Pair"])
        let frame = try #require(framed["layers"]?.array?.first)
        #expect(framed["layers"]?.array?.count == 1)
        #expect(frame["id"]?.string == framed["id"]?.string)
        #expect(frame["children"]?.array?.count == 2)

        let freed = try await call(agent, "arrange_layers", ["operation": "ungroup", "layer_ids": [.string(framed["id"]?.string ?? "")]])
        #expect(Set(freed["layers"]?.array?.compactMap { $0["id"]?.string } ?? []) == [ids[1], ids[2]])
    }

    @Test func compositionAndViewChangeAsAsked() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        _ = try await call(agent, "set_composition", ["width": 1080, "height": 1920, "duration": 8, "fps": 30, "background": "#101010"])
        let c = try #require(host.store?.project.composition)
        #expect(c.width == 1080 && c.height == 1920 && c.duration == 8 && c.frameRate == .fps30)
        #expect(c.background.color == RGBA(hex: "101010")!)
        _ = try await call(agent, "set_view", ["mode": "design", "time": 2.5])
        #expect(!host.isAnimating)
        #expect(host.playhead == 2.5)
    }

    @Test func templatesTakeTheirSettings() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let kind = TemplateKind.ringStream
        let control = try #require(TemplateRecipes.controls(kind).first { if case .number = $0.kind { true } else { false } })
        guard case .number(_, let hi, _, _) = control.kind else { return }
        let reply = try await call(agent, "add_template", ["template": "Ring Stream", "settings": [control.key: .number(hi + 1000)]])
        let id = try #require(UUID(uuidString: reply["id"]?.string ?? ""))
        let setup = try #require(host.store?.project.layer(withID: id)?.template)
        #expect(setup.kind == kind)
        #expect(setup.settings[control.key] == .number(hi))
        #expect(host.store?.project.actions.count == 1)
    }

    @Test func undoAndRedoNameTheirSteps() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        _ = try await call(agent, "add_layer", ["type": "star", "name": "Spark"])
        #expect(try await call(agent, "undo")["undone"]?.array == ["Add Spark"])
        #expect(try await call(agent, "undo", ["redo": true])["redone"]?.array == ["Add Spark"])
        #expect(host.store?.project.layers.count == 1)
    }

    @Test func withNothingOpenTheToolsSaySo() async {
        let host = TestHost()
        host.store = nil
        let agent = TwineAgent(host: host)
        #expect(await refusal(agent, "get_project", [:]).contains("No project is open"))
    }

    @Test func exportsAreAskedForPlainly() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let reply = try await call(agent, "export", ["format": "gif", "path": "/tmp/loop.gif", "start": 1, "end": 3, "scale": 0.5])
        #expect(reply["path"]?.string == "/tmp/loop.gif")
        #expect(host.exported?.format == .gif)
        #expect(host.exported?.range == 1...3)
        #expect(host.exported?.scale == 0.5)
    }

    /// Arguments an AI app might well send, which once stopped the app.
    @Test func oddArgumentsAreRefusedNotFatal() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        for fps in [0, -30, 1e12] {
            #expect(await refusal(agent, "export", ["format": "mp4", "fps": .number(fps)]).contains("fps"))
        }
        #expect(host.exported == nil)
        _ = try await call(agent, "export", ["format": "mp4", "fps": 24])
        #expect(host.exported?.frameRate == 24)
        // A text argument given as a number too large to be a whole one.
        #expect(!(await refusal(agent, "add_layer", ["type": 1e30])).isEmpty)
        #expect(!(await refusal(agent, "update_layers", ["layer_ids": [1e30], "name": "X"])).isEmpty)
    }

    @Test func anExportIntoAFolderGoesInsideIt() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("Twine-agent-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        // A folder takes the export inside it, numbered past what is there.
        let first = try AgentExport.destination(for: folder, ending: "mp4", name: "Intro")
        #expect(first == folder.appendingPathComponent("Intro.mp4"))
        try Data().write(to: first)
        #expect(try AgentExport.destination(for: folder, ending: "mp4", name: "Intro") == folder.appendingPathComponent("Intro 2.mp4"))

        // A file of the same kind is the file; any other name gains the ending.
        #expect(try AgentExport.destination(for: first, ending: "mp4", name: "Intro") == first)
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("keep".utf8).write(to: notes)
        #expect(try AgentExport.destination(for: notes, ending: "mp4", name: "Intro") == folder.appendingPathComponent("notes.txt.mp4"))
        #expect(try AgentExport.destination(for: folder.appendingPathComponent("new"), ending: "gif", name: "Intro")
                == folder.appendingPathComponent("new.gif"))

        // A project is a folder too, and never one to export into.
        let project = folder.appendingPathComponent("Intro.twine")
        try files.createDirectory(at: project, withIntermediateDirectories: true)
        #expect(throws: AgentError.self) { try AgentExport.destination(for: project, ending: "mp4", name: "Intro") }
    }

    @Test func theCatalogCoversEveryKindAndPreset() throws {
        let actions = try #require(AgentCatalog.describe("actions")?["actions"]?["kinds"]?.array)
        let kinds = Set(actions.compactMap { $0["kind"]?.string })
        for kind in ActionKind.allCases where kind != .preset && kind != .template {
            #expect(kinds.contains(kind.rawValue), "\(kind) is missing")
        }
        let presets = try #require(AgentCatalog.describe("presets")?["presets"]?["presets"]?.array)
        #expect(presets.count == Presets.library.count)
        #expect(AgentCatalog.describe("templates")?["templates"]?["templates"]?.array?.count == Templates.library.count)
    }
}

@MainActor
struct MCPServerTests {
    func server() -> MCPServer { TwineAgent(host: TestHost()).server(version: "1") }

    func send(_ server: MCPServer, _ message: JSONValue) async throws -> JSONValue? {
        guard let reply = await server.handle(try message.data()) else { return nil }
        #expect(reply.last == 0x0A)
        #expect(!reply.dropLast().contains(0x0A))
        return try JSONValue.parse(reply)
    }

    @Test func theHandshakeAgreesAVersionAndListsTheTools() async throws {
        let server = server()
        let hello = try await send(server, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                            "params": ["protocolVersion": "2025-03-26", "capabilities": [:],
                                                       "clientInfo": ["name": "test", "version": "1"]]])
        #expect(hello?["result"]?["protocolVersion"]?.string == "2025-03-26")
        #expect(hello?["result"]?["serverInfo"]?["name"]?.string == "twine")
        #expect(try await send(server, ["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
        let list = try await send(server, ["jsonrpc": "2.0", "id": "two", "method": "tools/list"])
        #expect(list?["id"]?.string == "two")
        let names = list?["result"]?["tools"]?.array?.compactMap { $0["name"]?.string } ?? []
        #expect(names.count == TwineAgent.tools.count)
        #expect(Set(names).count == names.count)
        for tool in list?["result"]?["tools"]?.array ?? [] {
            #expect(tool["inputSchema"]?["type"]?.string == "object")
        }
    }

    @Test func aCallAnswersWithContentAndErrorsStayInTheResult() async throws {
        let server = server()
        let ok = try await send(server, ["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                                         "params": ["name": "get_status", "arguments": [:]]])
        #expect(ok?["result"]?["isError"]?.bool == false)
        #expect(ok?["result"]?["content"]?.array?.first?["type"]?.string == "text")
        let bad = try await send(server, ["jsonrpc": "2.0", "id": 4, "method": "tools/call",
                                          "params": ["name": "add_layer", "arguments": ["type": "hexagon"]]])
        #expect(bad?["result"]?["isError"]?.bool == true)
        let unknown = try await send(server, ["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "fly"]])
        #expect(unknown?["error"]?["code"]?.number == -32602)
        let garbage = await server.handle(Data("{nope".utf8))
        #expect(garbage.flatMap { try? JSONValue.parse($0) }?["error"]?["code"]?.number == -32700)
    }

    /// The bridge answers everything but tool calls without the project, so
    /// an AI app saying hello never opens Twine.
    @Test func theBridgeAnswersAllButToolCallsWithoutTwine() throws {
        let listing = TwineAgent.listing(version: "1")
        let hello: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]]
        guard case .answered(let reply) = listing.answer(try hello.data()) else { Issue.record("not answered"); return }
        #expect(try JSONValue.parse(reply)["result"]?["serverInfo"]?["name"]?.string == "twine")
        for method in ["tools/list", "ping", "resources/list", "prompts/list"] {
            let message: JSONValue = ["jsonrpc": "2.0", "id": 2, "method": .string(method)]
            guard case .answered = listing.answer(try message.data()) else { Issue.record("\(method) needed Twine"); continue }
        }
        let initialized: JSONValue = ["jsonrpc": "2.0", "method": "notifications/initialized"]
        #expect(listing.answer(try initialized.data()) == .silent)
        let unknown: JSONValue = ["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "fly"]]
        guard case .answered = listing.answer(try unknown.data()) else { Issue.record("an unknown tool needed Twine"); return }
        let call: JSONValue = ["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "get_status", "arguments": [:]]]
        #expect(listing.answer(try call.data()) == .toolCall(id: 4, name: "get_status", arguments: [:]))
    }

    @Test func picturesComeBackAsImages() async throws {
        let server = server()
        let reply = try await send(server, ["jsonrpc": "2.0", "id": 6, "method": "tools/call",
                                            "params": ["name": "render_frame", "arguments": [:]]])
        let image = reply?["result"]?["content"]?.array?.first { $0["type"]?.string == "image" }
        #expect(image?["mimeType"]?.string == "image/png")
        #expect(image?["data"]?.string == Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString())
    }
}

struct JSONValueTests {
    @Test func mergePatchFollowsRFC7386() throws {
        let base: JSONValue = ["a": "b", "c": ["d": "e", "f": "g"], "list": [1, 2]]
        let patch: JSONValue = ["a": "z", "c": ["f": nil], "list": [3]]
        #expect(base.merged(with: patch) == ["a": "z", "c": ["d": "e"], "list": [3]])
        #expect(base.merged(with: "plain") == "plain")
    }

    @Test func numbersRoundTrip() throws {
        let value: JSONValue = ["whole": 3, "part": 0.25, "flag": true, "none": nil]
        #expect(try JSONValue.parse(value.data()) == value)
        #expect(String(data: try JSONValue.number(3).data(), encoding: .utf8) == "3")
    }
}
