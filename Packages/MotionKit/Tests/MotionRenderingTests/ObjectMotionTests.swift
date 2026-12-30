import CoreGraphics
import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionRendering
import simd

/// Parts of a 3D object that move as its file says (30 December 2026).
@Suite(.serialized) struct ObjectMotionTests {
    private typealias P = Space3DRenderingTests

    /// A channel of an animation: the node, what of it, and its keys.
    struct Keys {
        var node = 1
        var path = "rotation"
        var times: [Float] = [1, 3]
        var values: [[Float]] = [[0, 0, 0, 1], [0, 0, 0.70710678, 0.70710678]]
        var between: String?
    }

    /// Two slabs, each two wide, two tall and one deep: one in the middle,
    /// which stands still, and one four to its right on an arm, which by
    /// itself turns a quarter up over the first from 1 to 3 seconds.
    static func arm(_ keys: [Keys] = [Keys()], apart: Bool = false, change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var numbers = Data(), json: [String: Any] = [:]
        // The slab's own numbers, then the keys'.
        let slab = try ObjectTests.glb { json = $0 }
        numbers = slab.suffix(168)
        var accessors = json["accessors"] as! [[String: Any]], views = json["bufferViews"] as! [[String: Any]]
        func add(_ list: [Float], _ type: String, _ count: Int) -> Int {
            views.append(["buffer": 0, "byteOffset": numbers.count, "byteLength": list.count * 4])
            for f in list { withUnsafeBytes(of: f.bitPattern.littleEndian) { numbers.append(contentsOf: $0) } }
            accessors.append(["bufferView": views.count - 1, "componentType": 5126, "count": count, "type": type])
            return accessors.count - 1
        }
        var animations: [(channels: [[String: Any]], samplers: [[String: Any]])] = [([], [])]
        for (i, key) in keys.enumerated() {
            if apart, i > 0 { animations.append(([], [])) }
            var sampler: [String: Any] = ["input": add(key.times, "SCALAR", key.times.count),
                                          "output": add(key.values.flatMap { $0 }, key.path == "rotation" ? "VEC4" : "VEC3", key.values.count)]
            if let between = key.between { sampler["interpolation"] = between }
            let last = animations.count - 1
            animations[last].channels.append(["sampler": animations[last].samplers.count, "target": ["node": key.node, "path": key.path]])
            animations[last].samplers.append(sampler)
        }
        json["nodes"] = [["mesh": 0], ["children": [2]], ["mesh": 0, "translation": [4, 0, 0]], ["name": "Camera"]]
        json["scenes"] = [["nodes": [0, 1, 3]]]
        json["accessors"] = accessors
        json["bufferViews"] = views
        json["buffers"] = [["byteLength": numbers.count]]
        json["animations"] = animations.map { ["channels": $0.channels, "samplers": $0.samplers] }
        change(&json)
        return try ObjectTests.file(json, numbers)
    }

    private func written(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).glb")
        try data.write(to: url)
        return url
    }

    private func read(_ data: Data) throws -> ObjectMesh { try ObjectFile.read(try written(data)) }

    /// Where the middle of the slab on the arm is, from the middle of the box.
    private func slab(_ mesh: ObjectMesh, at time: Double) -> SIMD3<Float> {
        let v = mesh.pose(at: time).moves[0] * SIMD4<Float>(4, 0, 0, 1)
        return SIMD3(v.x, v.y, v.z)
    }

    private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { simd_distance(a, b) < 1e-3 }

    // MARK: Reading

    @Test func aPartMovesAsItsFileSaysFromItsFirstKey() throws {
        let mesh = try read(Self.arm())
        // It begins at its first key, a second into the file, and its box is
        // round it as it stands there: from -1 to 5 across.
        #expect(mesh.duration == 2 && mesh.size == SIMD3(6, 2, 1) && mesh.triangles == 24)
        #expect(near(slab(mesh, at: 0), SIMD3(2, 0, 0)) && near(slab(mesh, at: 2), SIMD3(-2, 4, 0)))
        let half = Float(8).squareRoot()
        #expect(near(slab(mesh, at: 1), SIMD3(half - 2, half, 0)), "round, not straight across")
        // Held past either end.
        #expect(near(slab(mesh, at: -5), slab(mesh, at: 0)) && near(slab(mesh, at: 99), slab(mesh, at: 2)) && near(slab(mesh, at: .nan), slab(mesh, at: 0)))
        #expect(mesh.moment(99) == 2 && mesh.moment(.nan) == 0)
    }

    @Test func partsHangFromPartsAndSeveralAnimationsPlayTogether() throws {
        let slide = Keys(node: 2, path: "translation", times: [0, 3], values: [[4, 0, 0], [7, 0, 0]])
        for apart in [false, true] {
            let mesh = try read(Self.arm([Keys(), slide], apart: apart))
            #expect(mesh.duration == 3)
            // The slab slides out along the arm as the arm goes up.
            let moves = mesh.pose(at: 3).moves
            #expect(moves.count == 2)
            let v = moves[1] * SIMD4<Float>(0, 0, 0, 1)
            #expect(near(SIMD3(v.x, v.y, v.z), SIMD3(-2, 7, 0)))
        }
        // Two that move one thing the same way: the first does.
        let mesh = try read(Self.arm([Keys(), Keys(values: [[0, 0, 0, 1], [0, 0, 1, 0]])], apart: true))
        #expect(near(slab(mesh, at: 2), SIMD3(-2, 4, 0)))
    }

    @Test func keysGoInStepsStraightOrInCurves() throws {
        func channel(_ between: ObjectMotion.Channel.Between, _ values: [Float]) throws -> (Float) -> Float {
            let c = try #require(ObjectMotion.Channel(between, times: [0, 2], values: values.map { SIMD4($0, 0, 0, 0) }))
            return { c.value(at: $0, turns: false).x }
        }
        let steps = try channel(.steps, [1, 5]), linear = try channel(.linear, [1, 5]), curves = try channel(.curves, [0, 1, 0, 0, 5, 0])
        #expect(steps(1.9) == 1 && steps(2) == 5 && linear(0.5) == 2 && linear(9) == 5 && linear(-1) == 1)
        #expect(curves(1) == 3 && curves(0.5) < linear(0.5) && curves(1.5) > linear(1.5), "eased in and out")
        // Out and back to where it began still moves; standing still does not.
        #expect(try #require(ObjectMotion.Channel(.curves, times: [0, 1], values: [0, 1, 3, 3, 1, 0].map { SIMD4($0, 0, 0, 0) })).moves)
        #expect(try !#require(ObjectMotion.Channel(.curves, times: [0, 1], values: [0, 1, 0, 0, 1, 0].map { SIMD4($0, 0, 0, 0) })).moves)
        #expect(ObjectMotion.Channel(.linear, times: [2, 1], values: [.zero, .zero]) == nil && ObjectMotion.Channel(.linear, times: [0, 1], values: [.zero]) == nil)
        #expect(ObjectMotion.Channel(.linear, times: [0, .nan], values: [.zero, .zero]) == nil)
    }

    @Test func whatMovesNothingDrawnDoesNotCount() throws {
        let still = try ObjectFile.read(written(Self.arm([])))
        #expect(still.duration == nil && still.moment(1) == nil && still.pose(at: 1).moves.isEmpty)
        // A camera's keys, and an arm whose keys are all the same.
        #expect(try read(Self.arm([Keys(node: 3)])).duration == nil)
        let same = try read(Self.arm([Keys(values: [[0, 0, 0, 1], [0, 0, 0, 1]])]))
        #expect(same.duration == nil && same.size == still.size)
        // The camera's do not make the arm's movement longer.
        #expect(try read(Self.arm([Keys(), Keys(node: 3, path: "translation", times: [0, 50], values: [[0, 0, 0], [1, 0, 0]])])).duration == 2)
    }

    @Test func aPartThatBeginsAtNoSizeIsMeasuredAsItEnds() throws {
        let grows = try read(Self.arm([Keys(path: "scale", values: [[0, 0, 0], [1, 1, 1]])]))
        #expect(grows.size == SIMD3(6, 2, 1) && grows.duration == 2)
    }

    @Test func aBrokenAnimationLeavesTheShape() throws {
        func broken(_ change: @escaping (inout [String: Any]) -> Void) throws -> ObjectMesh { try read(Self.arm(change: change)) }
        for animations: Any in [[["channels": [["sampler": 9, "target": ["node": 1, "path": "rotation"]]], "samplers": []]],
                                [["channels": [["sampler": 0, "target": ["node": 77, "path": "rotation"]]], "samplers": [["input": 2, "output": 3]]]],
                                [["channels": [["sampler": 0, "target": ["node": 1, "path": "rotation"]]], "samplers": [["input": 3, "output": 2]]]],
                                [["channels": [["sampler": 0, "target": ["node": 1, "path": "weights"]]], "samplers": [["input": 2, "output": 3]]]],
                                "nonsense", [["channels": 3]]] {
            let mesh = try broken { $0["animations"] = animations }
            #expect(mesh.duration == nil && mesh.size == SIMD3(6, 2, 1))
        }
        // Any byte wrong: refused or read, never a stop.
        let good = try Self.arm()
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var bad = good
            for _ in 0..<3 { bad[Int.random(in: 0..<bad.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            if let mesh = try? read(bad) { _ = mesh.pose(at: 1) }
        }
    }

    // MARK: Drawing

    /// The two slabs in a box 300 by 100 in the middle of a 400 square, 50
    /// points a unit; or, as a mask, over a red square.
    private func project(_ id: UUID, plays: [Action.Play] = [], masking: Bool = false) -> Project {
        var object = Layer(name: "Arm", content: .model(ModelContent(mediaID: id)), size: Size2(300, 100), position: Vec2(200, 200))
        object.isMask = masking
        let red = Layer(name: "Red", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .solid(RGBA(hex: "FF0000")!))])),
                        size: Size2(400, 400), position: Vec2(200, 200))
        return Project(composition: Composition(width: 400, height: 400, background: Background(isTransparent: true)), layers: masking ? [object, red] : [object],
                       actions: plays.map { Action(target: object.id, start: $0.start, duration: $0.duration, spec: .play(PlayAction(trimStart: $0.trim))) })
    }

    @Test func itPlaysFromItsBarAsItselfAndAsAMask() throws {
        let id = UUID(), url = try written(Self.arm())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        let renderer = try #require(OffscreenRenderer(pixelWidth: 400, pixelHeight: 400))
        renderer.media = library
        for masking in [false, true] {
            func alpha(_ time: Double, _ plays: [Action.Play]) throws -> (Int, Int) -> Bool {
                let bytes = P.pixels(try #require(renderer.image(of: evaluate(project(id, plays: plays, masking: masking), at: time))), width: 400, height: 400)
                return { x, y in P.pixel(bytes, width: 400, x, y).a > 250 }
            }
            let bar = [Action.Play(start: 1, duration: 2)]
            // The still slab is always round (100, 200). The other begins
            // round (300, 200), and ends round (100, 0).
            for time in [0.0, 1] {
                let at = try alpha(time, bar)
                #expect(at(100, 200) && at(300, 200) && !at(100, 30) && !at(200, 200))
            }
            let half = try alpha(2, bar)
            #expect(half(100, 200) && half(241, 59) && !half(300, 200) && !half(100, 30), "halfway, round the middle of the arm")
            for time in [3.0, 9] {
                let at = try alpha(time, bar)
                #expect(at(100, 200) && at(100, 30) && !at(300, 200))
            }
            // Begun halfway in, and stopped there.
            let trimmed = try alpha(0, [Action.Play(start: 1, duration: 0.5, trim: 1)])
            #expect(trimmed(241, 59))
            // With no bar it stands as it begins.
            let none = try alpha(5, [])
            #expect(none(300, 200) && !none(100, 30))
        }
    }

    @Test func itIsDrawnAgainOnlyWhileItMoves() throws {
        let id = UUID(), url = try written(Self.arm())
        let renderer = CoreAnimationRenderer()
        renderer.media = MediaLibrary(locate: { $0 == id ? url : nil })
        let playing = project(id, plays: [Action.Play(start: 1, duration: 2)], masking: true)
        func drawings(_ time: Double) -> Int { renderer.render(evaluate(playing, at: time)); return renderer.objects.drawings }
        #expect(drawings(0) == 1 && drawings(0.5) == 1 && drawings(1) == 1)
        #expect(drawings(1.5) == 2 && drawings(2) == 3 && drawings(3) == 4 && drawings(5) == 4)
    }

    /// A part that flies far towards the viewer is still seen, whole.
    @Test func aPartThatFliesOutIsNeverAtTheEye() throws {
        let mesh = try read(Self.arm([Keys(path: "translation", values: [[0, 0, 0], [0, 0, 60]])]))
        for perspective in [0.0, 1] {
            for turn in [Turn3D.none, Turn3D(x: 20, y: 40)] {
                var object = ResolvedObject(ModelContent(mediaID: UUID(), turn: turn, perspective: perspective))
                for time in [0.0, 1, 2] {
                    object.time = time
                    #expect(ObjectPass().picture(mesh, as: object, box: Size2(300, 100), pixels: 1) != nil)
                }
            }
        }
        // The eye stays where it is while it moves, and where it is for one
        // that stands still when nothing on it goes far.
        let near = try read(Self.arm([Keys(path: "translation", values: [[0, 0, 0], [0, 0.4, 0]])])), still = try read(Self.arm([]))
        for (moving, same) in [(mesh, false), (near, true)] {
            let eyes = Set((0...10).map { moving.narrowing(1, reach: moving.pose(at: Double($0) / 5).reach) })
            #expect(eyes.count == 1 && (eyes.first == still.narrowing(1)) == same)
        }
    }
}

private extension Action {
    /// A Play bar, as these tests write one.
    struct Play {
        var start: Double
        var duration: Double
        var trim = 0.0
    }
}
