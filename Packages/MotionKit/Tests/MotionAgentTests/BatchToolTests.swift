import Testing
import Foundation
import MotionModel
import MotionEditing
import MotionEvaluation
@testable import MotionAgent

/// Lists in add_layer, add_action and add_preset: one call, one undo step,
/// and the same result as the items sent one by one.
@MainActor
struct BatchToolTests {
    private let tests = TwineAgentTests()

    /// A layer's file JSON without its ids (its own and its fills'), to
    /// compare two made apart.
    private func shape(_ layer: Layer) throws -> JSONValue {
        func idless(_ v: JSONValue) -> JSONValue {
            switch v {
            case .object(var o): o["id"] = nil; return .object(o.mapValues(idless))
            case .array(let a): return .array(a.map(idless))
            default: return v
            }
        }
        return idless(try JSONValue.encoding(layer))
    }

    /// What an action does, without its id and row.
    private func shape(_ a: Action) -> String {
        "\(a.targetLayerID) \(a.start) \(a.duration) \(a.easing) \(a.spec) \(a.name)"
    }

    @Test func aListOfLayersIsTheSameAsAddingThemOneByOneAndUndoesInOneStep() async throws {
        let items: [JSONValue] = [
            ["x": 0, "y": 0],
            ["x": 60, "y": 0, "fill": "#00FF00"],
            ["type": "ellipse", "x": 120, "y": 0, "name": "Dot"],
            ["type": "text", "text": "Hello", "x": 0, "y": 100],
        ]
        let shared: [String: JSONValue] = ["type": "rectangle", "width": 50, "height": 50, "fill": "#FF0000"]

        let batchHost = TestHost(), oneHost = TestHost()
        let batch = TwineAgent(host: batchHost), one = TwineAgent(host: oneHost)
        var call = shared
        call["layers"] = .array(items)
        let reply = try await tests.call(batch, "add_layer", .object(call))
        for item in items {
            var args = shared
            for (k, v) in item.object ?? [:] { args[k] = v }
            _ = try await tests.call(one, "add_layer", .object(args))
        }
        let made = try #require(batchHost.store?.project.layers)
        let apart = try #require(oneHost.store?.project.layers)
        #expect(reply["ids"]?.array?.compactMap(\.string) == made.map(\.id.uuidString))
        #expect(made.count == 4)
        #expect(try made.map(shape) == apart.map(shape))

        #expect(batchHost.undo(redo: false) == "Add 4 Layers")
        #expect(batchHost.store?.project.layers.isEmpty == true)
    }

    @Test func nullInAnItemLeavesOutASharedSetting() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        _ = try await tests.call(agent, "add_layer", ["width": 30, "height": 30, "layers": [
            ["type": "rectangle"],
            ["type": "text", "text": "A title that is wider than thirty", "width": .null, "height": .null],
        ]])
        let p = try #require(host.store?.project)
        #expect(p.layers[0].size == Size2(30, 30))
        #expect(p.layers[1].size.width > 100)
    }

    @Test func aRefLetsALaterLayerGoInsideAFrameMadeInTheSameCall() async throws {
        let host = TestHost()
        let agent = TwineAgent(host: host)
        let reply = try await tests.call(agent, "add_layer", ["layers": [
            ["type": "frame", "ref": "card", "x": 0, "y": 0, "width": 400, "height": 300],
            ["type": "rectangle", "parent_id": "card", "x": 10, "y": 10, "width": 20, "height": 20],
            ["type": "text", "parent_id": "card", "text": "Hi"],
        ]])
        let ids = reply["ids"]?.array?.compactMap(\.string) ?? []
        #expect(reply["refs"]?["card"]?.string == ids.first)
        let p = try #require(host.store?.project)
        #expect(p.layers.count == 1)
        #expect(p.layers[0].children.map(\.id.uuidString) == Array(ids.dropFirst()))
    }

    @Test func aListOfActionsIsTheSameAsAddingThemOneByOne() async throws {
        let layers = (0..<3).map { i in
            LayerFactory.shape(.rectangle, in: Box(origin: Vec2(Double(i) * 100, 0), size: Size2(50, 50)), name: "Tile \(i)")
        }
        let ids = layers.map { JSONValue.string($0.id.uuidString) }
        // A stagger with its settings shared, then two moves chained on one
        // layer, the second picking up where the first left it.
        let shared: [String: JSONValue] = ["kind": "opacity", "duration": 0.5, "easing": "slowDown",
                                           "values": ["initial": 0, "end": 1]]
        let items: [JSONValue] = [
            ["layer_ids": [ids[0]], "start": 0],
            ["layer_ids": [ids[1]], "start": 0.1],
            ["layer_ids": [ids[2]], "start": 0.2, "easing": [0.42, 0, 0.58, 1]],
            ["layer_ids": [ids[0]], "kind": "move", "start": 1, "values": ["mode": "to", "end": ["x": 500, "y": 25]]],
            ["layer_ids": [ids[0]], "kind": "scale", "start": 1.5, "values": ["mode": "by", "end": ["x": 2, "y": 2]]],
            ["layer_ids": [ids[1], ids[2]], "kind": "rotate", "start": 2, "values": ["mode": "by", "end": 90], "name": "Turn"],
        ]

        let batchHost = TestHost(Project(layers: layers)), oneHost = TestHost(Project(layers: layers))
        let batch = TwineAgent(host: batchHost), one = TwineAgent(host: oneHost)
        var call = shared
        call["actions"] = .array(items)
        let reply = try await tests.call(batch, "add_action", .object(call))
        for item in items {
            var args = shared
            for (k, v) in item.object ?? [:] { args[k] = v }
            _ = try await tests.call(one, "add_action", .object(args))
        }
        let made = try #require(batchHost.store?.project.actions)
        let apart = try #require(oneHost.store?.project.actions)
        #expect(made.count == 7)
        #expect(made.map(shape) == apart.map(shape))
        #expect(made.map(\.rowOrder) == apart.map(\.rowOrder))
        #expect(reply["ids"]?.array?.map { $0.array?.count ?? 0 } == [1, 1, 1, 1, 1, 2])

        #expect(batchHost.undo(redo: false) == "Add 7 Actions")
        #expect(batchHost.store?.project.actions.isEmpty == true)
    }

    @Test func aListOfPresetsGoesInAsOneStep() async throws {
        let layers = (0..<2).map { i in
            LayerFactory.shape(.ellipse, in: Box(origin: Vec2(Double(i) * 100, 0), size: Size2(50, 50)), name: "Dot \(i)")
        }
        let host = TestHost(Project(layers: layers))
        let agent = TwineAgent(host: host)
        _ = try await tests.call(agent, "add_preset", ["preset": "Fade In", "duration": 0.4, "presets": [
            ["layer_ids": [.string(layers[0].id.uuidString)], "start": 0],
            ["layer_ids": [.string(layers[1].id.uuidString)], "start": 0.2],
        ]])
        let actions = try #require(host.store?.project.actions)
        #expect(actions.map(\.targetLayerID) == layers.map(\.id))
        #expect(actions.map(\.start) == [0, 0.2])
        #expect(host.undo(redo: false) == "Add 2 Actions")
    }

    @Test func aWrongItemNamesItsPlaceAndAddsNothing() async throws {
        let layer = LayerFactory.shape(.rectangle, in: Box(origin: .zero, size: Size2(50, 50)), name: "Card")
        let host = TestHost(Project(layers: [layer]))
        let agent = TwineAgent(host: host)
        let id = JSONValue.string(layer.id.uuidString)
        let actions = await tests.refusal(agent, "add_action", ["actions": [
            ["layer_ids": [id], "kind": "opacity"],
            ["layer_ids": [id], "kind": "nonsense"],
        ]])
        #expect(actions.hasPrefix("actions[1]: "))
        #expect(host.store?.project.actions.isEmpty == true)

        let layers = await tests.refusal(agent, "add_layer", ["layers": [["type": "rectangle"], ["parent_id": "nowhere"]]])
        #expect(layers.hasPrefix("layers[1]: "))
        #expect(host.store?.project.layers.count == 1)
    }
}
