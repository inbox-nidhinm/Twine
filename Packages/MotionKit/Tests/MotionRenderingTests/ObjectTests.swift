import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionRendering
import simd

/// 3D objects (29 December 2026): reading their files, drawing them turned,
/// and masking with one while what it masks stays still.
@Suite(.serialized) struct ObjectTests {
    private typealias P = Space3DRenderingTests

    /// A slab two wide, two tall and one deep as a GLB, held in a node that
    /// is turned a quarter about y when `turned`, so its front is one wide.
    static func glb(turned: Bool = false, change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var numbers = Data()
        func append(_ v: [Float]) { for f in v { withUnsafeBytes(of: f.bitPattern.littleEndian) { numbers.append(contentsOf: $0) } } }
        for z in [Float(-0.5), 0.5] { for y in [Float(-1), 1] { for x in [Float(-1), 1] { append([x, y, z]) } } }
        let faces: [UInt16] = [0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5]
        for i in faces { withUnsafeBytes(of: i.littleEndian) { numbers.append(contentsOf: $0) } }
        var node: [String: Any] = ["mesh": 0]
        if turned { node["rotation"] = [0, 0.70710678, 0, 0.70710678] }
        var json: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["children": [1]], node],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1]]]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 8, "type": "VEC3"],
                          ["bufferView": 1, "componentType": 5123, "count": 36, "type": "SCALAR"]],
            "bufferViews": [["buffer": 0, "byteOffset": 0, "byteLength": 96], ["buffer": 0, "byteOffset": 96, "byteLength": 72]],
            "buffers": [["byteLength": 168]],
        ]
        change(&json)
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var file = Data()
        func word(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { file.append(contentsOf: $0) } }
        word(0x46546C67); word(2); word(12 + 8 + text.count + 8 + numbers.count)
        word(text.count); word(0x4E4F534A); file.append(text)
        word(numbers.count); word(0x004E4942); file.append(numbers)
        return file
    }

    private func written(_ data: Data, as name: String = "slab.glb") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    // MARK: Reading

    @Test func aGLBIsReadWithItsPartsInTheirPlaces() throws {
        let slab = try ObjectFile.read(try written(Self.glb()))
        #expect(slab.triangles == 12 && slab.size == SIMD3(2, 2, 1))
        #expect(slab.front == (1000, 1000))
        let turned = try ObjectFile.read(try written(Self.glb(turned: true)))
        #expect(abs(turned.size.x - 1) < 1e-4 && abs(turned.size.z - 2) < 1e-4)
        #expect(turned.front == (500, 1000))
    }

    @Test func objAndSTLAndUSDAreRead() throws {
        let obj = "v 0 0 0\nv 4 0 0\nv 4 2 0\nv 0 2 0\nf 1 2 3 4\n"
        let quad = try ObjectFile.read(try written(Data(obj.utf8), as: "quad.obj"))
        #expect(quad.triangles == 2 && quad.size == SIMD3(4, 2, 0))
        // Several, as the system takes no STL of only a triangle or two.
        let facets = (0..<4).map { "facet normal 0 0 1\nouter loop\nvertex \($0) 0 0\nvertex \($0 + 1) 0 0\nvertex \($0) 3 0\nendloop\nendfacet\n" }
        let stl = "solid s\n" + facets.joined() + "endsolid s\n"
        let four = try ObjectFile.read(try written(Data(stl.utf8), as: "four.stl"))
        #expect(four.triangles == 4 && four.size == SIMD3(4, 3, 0))
        // Placed by its parent, and stood up when the file has z up.
        func usd(_ up: String) -> Data {
            Data("""
            #usda 1.0
            ( upAxis = "\(up)" )
            def Xform "Holder" {
                double3 xformOp:scale = (2, 1, 1)
                uniform token[] xformOpOrder = ["xformOp:scale"]
                def Mesh "M" {
                    int[] faceVertexCounts = [3, 3]
                    int[] faceVertexIndices = [0, 1, 2, 0, 1, 3]
                    point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 3, 0), (0, 0, 5)]
                }
            }
            """.utf8)
        }
        #expect(try ObjectFile.read(try written(usd("Y"), as: "y.usda")).size == SIMD3(2, 3, 5))
        #expect(try ObjectFile.read(try written(usd("Z"), as: "z.usda")).size == SIMD3(2, 5, 3))
    }

    @Test func damagedFilesAreRefusedNotFollowed() throws {
        func refusal(_ data: Data) -> ObjectFileError? {
            do { _ = try ObjectFile.read(try written(data)); return nil } catch { return error as? ObjectFileError }
        }
        let good = try Self.glb()
        #expect(refusal(Data()) == .unreadable && refusal(Data("hello, this is not one".utf8)) == .unreadable)
        for cut in stride(from: 1, to: good.count - 1, by: 7) { #expect(refusal(good.prefix(cut)) != nil) }
        // Counts and places past the end, a corner that is not there, a node inside itself.
        func changed(_ key: String, _ at: Int, _ values: [String: Any]) throws -> ObjectFileError? {
            refusal(try Self.glb { json in
                var list = json[key] as! [[String: Any]]
                list[at].merge(values) { $1 }
                json[key] = list
            })
        }
        #expect(try changed("accessors", 0, ["count": 9_000_000_000]) == .tooLarge)
        #expect(try changed("accessors", 0, ["count": 500]) == .damaged)
        #expect(try changed("accessors", 0, ["count": -4]) == .damaged)
        #expect(try changed("accessors", 0, ["count": 3]) == .damaged)
        #expect(try changed("bufferViews", 0, ["byteOffset": 900_000_000_000]) == .damaged)
        #expect(try changed("bufferViews", 1, ["byteStride": 1]) == .damaged)
        #expect(try changed("nodes", 1, ["children": [0]]) == .damaged)
        #expect(try changed("nodes", 0, ["children": [77]]) == .damaged)
        #expect(refusal(try Self.glb { $0["extensionsRequired"] = ["KHR_draco_mesh_compression"] }) == .compressed)
        #expect(refusal(try Self.glb { $0["meshes"] = [["primitives": []]] }) == .empty)
        // Any byte wrong: refused or read, never a stop.
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var bad = good
            for _ in 0..<3 { bad[Int.random(in: 0..<bad.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = refusal(bad)
        }
    }

    // MARK: Drawing

    /// A slab 200 by 200 (and 100 deep) in the middle of a 400 square, over
    /// nothing, turned; or, as a mask, over a square half red and half blue.
    private func project(_ turn: Turn3D, masking: Bool = false, id: UUID) -> Project {
        var slab = Layer(name: "Slab", content: .model(ModelContent(mediaID: id, turn: turn)), size: Size2(200, 200), position: Vec2(200, 200))
        slab.isMask = masking
        func half(_ c: String, _ x: Double) -> Layer {
            Layer(name: c, content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .solid(RGBA(hex: c)!))])),
                  size: Size2(200, 400), position: Vec2(x, 200))
        }
        return Project(composition: Composition(width: 400, height: 400, background: Background(isTransparent: true)),
                       layers: masking ? [slab, half("FF0000", 100), half("0000FF", 300)] : [slab])
    }

    private func drawn(_ project: Project, _ library: MediaLibrary) throws -> (UUID, (Int, Int) -> P.Pixel) {
        let renderer = try #require(OffscreenRenderer(pixelWidth: 400, pixelHeight: 400))
        renderer.media = library
        let bytes = P.pixels(try #require(renderer.image(of: evaluateDesign(project))), width: 400, height: 400)
        return (UUID(), { x, y in P.pixel(bytes, width: 400, x, y) })
    }

    @Test func itIsDrawnTurnedAndPastItsBox() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        func alpha(_ turn: Turn3D, _ x: Int, _ y: Int = 200) throws -> Int { Int(try drawn(project(turn, id: id), library).1(x, y).a) }
        // Facing: 100 to 300. Side on: half as wide.
        #expect(try alpha(.none, 105) > 250 && alpha(.none, 295) > 250 && alpha(.none, 95) == 0 && alpha(.none, 305) == 0)
        #expect(try alpha(Turn3D(y: 90), 155) > 250 && alpha(Turn3D(y: 90), 145) == 0 && alpha(Turn3D(y: 90), 255) == 0)
        // At 30 degrees 2cos + 1sin = 2.23 wide: 111.6 each way, past the box.
        #expect(try alpha(Turn3D(y: 30), 91) > 250 && alpha(Turn3D(y: 30), 308) > 250 && alpha(Turn3D(y: 30), 85) == 0)
        // Tipped, the same upright; a whole turn is none.
        #expect(try alpha(Turn3D(x: 30), 200, 91) > 250 && alpha(Turn3D(x: 30), 200, 85) == 0)
        #expect(try alpha(Turn3D(y: 720), 105) > 250 && alpha(Turn3D(y: 720), 95) == 0)
        // Leaned 45 degrees, a corner points up.
        #expect(try alpha(Turn3D(z: 45), 200, 65) > 250 && alpha(Turn3D(z: 45), 105, 105) == 0)
    }

    /// The right side goes away for a positive y, as it does for a tilt: seen
    /// from the front, y running down and z towards the viewer.
    @Test func positiveYTurnsTheRightSideAway() throws {
        let m = ObjectMesh.matrix(Turn3D(y: 30)), right = m * SIMD3<Float>(1, 0, 0)
        #expect(right.x > 0 && right.z < 0)
        let top = ObjectMesh.matrix(Turn3D(x: 30)) * SIMD3<Float>(0, -1, 0)
        #expect(top.y < 0 && top.z < 0, "the top goes away for a positive x")
        let lean = ObjectMesh.matrix(Turn3D(z: 30)) * SIMD3<Float>(1, 0, 0)
        #expect(lean.x > 0 && lean.y > 0, "clockwise, y running down")
        // y is innermost: about the object's own upright line, however it leans.
        let own = ObjectMesh.matrix(Turn3D(x: 20, y: 77, z: 15)) * SIMD3<Float>(0, 1, 0)
        let still = ObjectMesh.matrix(Turn3D(x: 20, z: 15)) * SIMD3<Float>(0, 1, 0)
        #expect(abs(own.x - still.x) < 1e-5 && abs(own.y - still.y) < 1e-5 && abs(own.z - still.z) < 1e-5)
    }

    @Test func aMaskTurnsWhileThePictureStaysStill() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        for turn in [Turn3D.none, Turn3D(y: 30), Turn3D(y: 90), Turn3D(x: 40, y: 200, z: 10)] {
            let at = try drawn(project(turn, masking: true, id: id), library).1
            // Red up to the middle and blue after it, at every angle.
            #expect(at(190, 200).near(RGBA(hex: "FF0000")!) && at(210, 200).near(RGBA(hex: "0000FF")!), "\(turn)")
            #expect(at(20, 200).a == 0 && at(380, 200).a == 0)
        }
        let side = try drawn(project(Turn3D(y: 90), masking: true, id: id), library).1
        #expect(side(120, 200).a == 0 && side(160, 200).near(RGBA(hex: "FF0000")!))
    }

    @Test func oneDrawingServesEveryLayerAMaskCovers() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        let renderer = CoreAnimationRenderer()
        renderer.media = library
        renderer.render(evaluateDesign(project(Turn3D(y: 10), masking: true, id: id)))
        #expect(renderer.objects.drawings == 1)
        renderer.render(evaluateDesign(project(Turn3D(y: 10), masking: true, id: id)))
        #expect(renderer.objects.drawings == 1, "still, so not drawn again")
        renderer.render(evaluateDesign(project(Turn3D(y: 11), masking: true, id: id)))
        #expect(renderer.objects.drawings == 2)
    }

    @Test func aMissingFileIsAGreyBoxAsForAVideo() throws {
        let at = try drawn(project(.none, id: UUID()), MediaLibrary(locate: { _ in nil })).1
        #expect(at(200, 200).a > 250 && at(95, 200).a == 0)
    }
}
