import CoreGraphics
import Foundation
import ImageIO
import QuartzCore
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
        return try file(json, numbers)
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

    // MARK: One surface of a mask

    /// The slab with its front one material and the rest of it another.
    private static func painted() throws -> Data {
        try glb { json in
            json["materials"] = [["name": " Inside\n"], ["name": "Front"], ["name": "Not Used"], [String: Any]()]
            var accessors = json["accessors"] as! [[String: Any]]
            func part(_ from: Int, _ count: Int) { accessors.append(["bufferView": 1, "byteOffset": from * 2, "componentType": 5123, "count": count, "type": "SCALAR"]) }
            part(0, 6); part(6, 6); part(12, 24)
            json["accessors"] = accessors
            json["meshes"] = [["primitives": [["attributes": ["POSITION": 0], "indices": 2, "material": 0], ["attributes": ["POSITION": 0], "indices": 3, "material": 1],
                                              ["attributes": ["POSITION": 0], "indices": 4, "material": 0]]]]
        }
    }

    /// The slab over a red layer and, in front of it, a blue one, both whole.
    private func twoSurfaces(_ turn: Turn3D, _ behind: String?, _ front: String?, id: UUID) -> Project {
        var p = project(turn, masking: true, id: id)
        for i in 1...2 {
            p.layers[i].size = Size2(400, 400)
            p.layers[i].transform = Transform(position: Vec2(200, 200), anchor: Vec2(200, 200))
        }
        p.layers[1].maskSurface = behind
        p.layers[2].maskSurface = front
        return p
    }

    @Test func aFilesMaterialsAreItsSurfacesByName() throws {
        #expect(try ObjectFile.read(try written(Self.painted())).surfaces == ["Inside", "Front"])
        #expect(try ObjectFile.read(try written(Self.glb())).surfaces == ["No Material"])
        #expect(ObjectMaterial.name(nil, place: 1) == "Material 2" && ObjectMaterial.name("  ", place: 0) == "Material 1")
        #expect(ObjectMaterial.name(String(repeating: "x", count: 5000), place: 0).count == 80)
        let usd = """
            #usda 1.0
            ( upAxis = "Y" )
            def Material "Outside" {
                token outputs:surface.connect = </Outside/S.outputs:surface>
                def Shader "S" {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor = (1, 0, 0)
                    token outputs:surface
                }
            }
            def Mesh "M" (prepend apiSchemas = ["MaterialBindingAPI"]) {
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 3, 0)]
                rel material:binding = </Outside>
            }
            """
        #expect(try ObjectFile.read(try written(Data(usd.utf8), as: "m.usda")).surfaces == ["Outside"])
    }

    @Test func eachLayerShowsOnItsOwnSurface() throws {
        let id = UUID(), url = try written(Self.painted())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        let red = RGBA(hex: "FF0000")!, blue = RGBA(hex: "0000FF")!
        // Seen 111.6 each way: the front 173 wide and then the side 50.
        let turn = Turn3D(y: 30)
        let at = try drawn(twoSurfaces(turn, "Inside", "Front", id: id), library).1
        let side = try drawn(twoSurfaces(turn, "Inside", "Inside", id: id), library).1
        #expect(at(200, 200).near(blue))
        let ends = [at(100, 200), at(300, 200)]
        #expect(ends.contains { $0.near(red) } && ends.contains { $0.near(blue) })
        // Alone, a surface leaves the rest empty: what is in front hides it.
        #expect(side(200, 200).a == 0 && [side(100, 200), side(300, 200)].contains { $0.near(blue) })
        // The far side is never seen through the near one.
        #expect(try drawn(twoSurfaces(.none, nil, "Inside", id: id), library).1(200, 200).near(red))
        // A name the object has not got is all of it, as is none.
        #expect(try drawn(twoSurfaces(turn, "Inside", "Roof", id: id), library).1(100, 200).near(blue))
        #expect(try drawn(twoSurfaces(turn, "Inside", "Roof", id: id), library).1(300, 200).near(blue))
        // By Luminance the surface shows by how bright it is and the rest not at all.
        var bright = twoSurfaces(turn, "Not Used", "Front", id: id)
        bright.layers[0].masksByLuminance = true
        bright.layers.remove(at: 1)
        let lit = try drawn(bright, library).1
        #expect(lit(200, 200).a > 100 && min(lit(100, 200).a, lit(300, 200).a) < 3)
    }

    /// Two surfaces with a picture on each cover what the whole object does,
    /// to the pixel, leaving no line where they meet, still or blurred.
    @Test func surfacesMeetWithNoGap() throws {
        let id = UUID(), url = try written(Self.painted())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        func alphas(_ project: Project) throws -> [Int] {
            let renderer = try #require(OffscreenRenderer(pixelWidth: 400, pixelHeight: 400))
            renderer.media = library
            let bytes = P.pixels(try #require(renderer.image(of: evaluate(project, at: 1, motionBlur: .export))), width: 400, height: 400)
            return (0..<160_000).map { Int(P.pixel(bytes, width: 400, $0 % 400, $0 / 400).a) }
        }
        for (turn, speed) in [(Turn3D(x: 13, y: 30, z: 7), 0.0), (Turn3D(x: 13, y: 30, z: 7), 720)] {
            func made(_ behind: String?, _ front: String?, one: Bool = false) -> Project {
                var p = twoSurfaces(turn, behind, front, id: id)
                if one { p.layers.remove(at: 1) }
                if speed > 0 {
                    p.layers[0].model!.turn.y -= speed
                    var spin = Action(target: p.layers[0].id, start: 0, duration: 2, easing: .linear, spec: .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: speed * 2))))
                    spin.motionBlur = 1
                    p.actions = [spin]
                }
                return p
            }
            let whole = try alphas(made(nil, nil, one: true))
            for (a, b) in [("Inside", "Front"), ("Front", "Inside")] {
                let both = try alphas(made(a, b))
                let worst = whole.indices.map { abs(whole[$0] - both[$0]) }.max() ?? 0
                #expect(worst <= 4, "\(a) behind \(b) at \(speed): off by \(worst)")
            }
        }
    }

    // MARK: Motion blur

    /// How many pixels along the middle row are part seen, and the picture.
    private func soft(_ project: Project, _ library: MediaLibrary, _ quality: MotionBlurQuality) throws -> (soft: Int, at: (Int, Int) -> P.Pixel) {
        let renderer = try #require(OffscreenRenderer(pixelWidth: 400, pixelHeight: 400))
        renderer.media = library
        let bytes = P.pixels(try #require(renderer.image(of: evaluate(project, at: 1, motionBlur: quality))), width: 400, height: 400)
        let at = { (x: Int, y: Int) in P.pixel(bytes, width: 400, x, y) }
        return ((0..<400).filter { (8...247).contains(at($0, 200).a) }.count, at)
    }

    /// A slab turning past 60 degrees at 6 degrees a frame, its sides then
    /// moving about 6 and a half pixels a frame.
    private func turning(_ id: UUID, masking: Bool = false, speed: Double = 360, blur: Double? = 1) -> Project {
        var p = project(Turn3D(y: 60 - speed), masking: masking, id: id)
        var turn = Action(target: p.layers[0].id, start: 0, duration: 2, easing: .linear,
                          spec: .rotate3D(Rotate3DAction(mode: .by, end: Turn3D(y: speed * 2))))
        turn.motionBlur = blur
        p.actions = [turn]
        return p
    }

    @Test func aTurnBlursAsEveryAngleItPasses() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        for masking in [false, true] {
            let sharp = try soft(turning(id, masking: masking, blur: nil), library, .export)
            #expect(sharp.soft <= 4)
            for quality in [MotionBlurQuality.preview, .export] {
                let blurred = try soft(turning(id, masking: masking), library, quality)
                #expect((11...18).contains(blurred.soft), "\(blurred.soft) masking \(masking)")
                // Half seen where the sharp one's side is, whole inside.
                let side = (0..<200).first { sharp.at($0, 200).a > 127 }!
                #expect((90...165).contains(blurred.at(side, 200).a) && blurred.at(200, 200).a > 252)
                // What it masks stays as sharp as it was.
                if masking { #expect(blurred.at(197, 200).near(RGBA(hex: "FF0000")!) && blurred.at(203, 200).near(RGBA(hex: "0000FF")!)) }
            }
            #expect(try soft(turning(id, masking: masking), library, .off).soft <= 4)
        }
    }

    @Test func aTurnTooSlowToSeeIsDrawnOnceAndSharp() throws {
        let id = UUID(), url = try written(Self.glb()), mesh = try ObjectFile.read(url)
        func turns(_ speed: Double) throws -> Int {
            guard case .model(let object) = evaluate(turning(id, speed: speed), at: 1, motionBlur: .export).layers[0].content else { throw ObjectFileError.empty }
            return ObjectPass.turns(of: mesh, as: object, pose: mesh.pose(at: 0), box: Size2(200, 200), pixels: 1).count
        }
        #expect(try turns(5) == 1)
        // As many as the way it goes needs, up to all of them.
        let slow = try turns(60)
        #expect((3...6).contains(slow), "\(slow)")
        #expect(try turns(720) == MotionBlurQuality.export.samples)
    }

    // MARK: In a 3D frame

    /// A frame filling the 400 square, in 3D, with the slab in it.
    private func framed(_ space: Space3D, _ slab: Layer, more: [Layer] = []) -> Project {
        let frame = Layer(name: "Frame", content: .group(GroupContent(children: [slab] + more, frame: FrameStyle(space: space))),
                          size: Size2(400, 400), position: Vec2(200, 200))
        return Project(composition: Composition(width: 400, height: 400, background: Background(isTransparent: true)), layers: [frame])
    }

    /// Every corner of the object is drawn where the frame's camera sees it,
    /// worked out here point by point.
    @Test func aFramesCameraSeesItAsASolid() throws {
        let mesh = try ObjectFile.read(try written(Self.glb()))
        var slab = project(Turn3D(x: 10, y: 35, z: -20), id: UUID()).layers[0]
        slab.transform.position = Vec2(290, 120)
        slab.transform.z = 60
        slab.transform.rotation = 25
        slab.transform.scale = Vec2(1.4, 0.8)
        for isometric in [false, true] {
            var space = Space3D()
            space.distance = 700
            space.isIsometric = isometric
            space.vanishingPoint = Vec2(0.4, 0.6)
            space.orbit = Vec2(-15, 40)
            let seen = try #require(evaluateDesign(framed(space, slab)).layers.first { $0.id == slab.id })
            guard case .model(let object) = seen.content else { Issue.record("not an object"); return }
            let fit = mesh.fit(in: seen.size), half = SIMD3<Double>(mesh.size) / 2
            let stance = mesh.stance(object.turn, perspective: 0.8, view: object.view, fit: fit)
            let corners = try #require(stance.reach(mesh.pose(at: 0).corners)).corners
            // The same, one step after another.
            let own = Pose3D.turnY(degrees: 35).then(.turnX(degrees: 10)).then(.turnZ(degrees: -20))
            var deep = Pose3D.layer(position: slab.transform.position, z: 60, anchor: slab.transform.anchor, scale: slab.transform.scale, rotation: 25, tilt: .zero)
            deep.w = deep.w * (1.4 * 0.8).squareRoot()
            let middle = Vec3(200, 200, 0)
            let camera = Camera3D(distance: isometric ? nil : 700, vanishingPoint: Vec2(160, 240))
            for i in 0..<8 {
                let corner = Vec3((i & 1 == 0 ? -half.x : half.x) * fit, (i & 2 == 0 ? -half.y : half.y) * fit, (i & 4 == 0 ? -half.z : half.z) * fit)
                let placed = deep.apply(own.apply(corner) + Vec3(100, 100, 0))
                let turned = Pose3D.turnY(degrees: 40).then(.turnX(degrees: -15)).apply(placed - middle) + middle
                let expected = try #require(camera.project(turned))
                let got = try #require(seen.projection.apply(Vec2(100 + corners[i].x * fit, 100 + corners[i].y * fit)))
                #expect(abs(got.x - expected.x) < 0.01 && abs(got.y - expected.y) < 0.01, "\(i) \(got) \(expected)")
            }
        }
    }

    @Test func aFramesOrbitShowsItsOtherSides() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        let slab = project(.none, id: id).layers[0]
        func width(_ orbit: Double, isometric: Bool = true) throws -> Int {
            var space = Space3D()
            space.isIsometric = isometric
            space.orbit = Vec2(0, orbit)
            let at = try drawn(framed(space, slab), library).1
            return (0..<400).filter { at($0, 200).a > 127 }.count
        }
        #expect(try abs(width(0) - 200) <= 1)
        // Side on it is half as wide, where a card would be gone.
        #expect(try abs(width(90) - 100) <= 1 && abs(width(180) - 200) <= 1)
        #expect(try width(0, isometric: false) > 204, "its front is nearer than its middle")
    }

    @Test func depthOrdersItAmongCards() throws {
        let id = UUID(), url = try written(Self.glb())
        let library = MediaLibrary(locate: { $0 == id ? url : nil })
        var card = Layer(name: "Card", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .solid(RGBA(hex: "FF0000")!))])),
                         size: Size2(100, 100), position: Vec2(200, 200))
        var space = Space3D()
        space.isIsometric = true
        for (z, front) in [(-80.0, false), (80, true)] {
            card.transform.z = z
            let at = try drawn(framed(space, project(.none, id: id).layers[0], more: [card]), library).1
            #expect(at(200, 200).near(RGBA(hex: "FF0000")!) == front)
        }
        // And it masks a card there, through the same camera.
        var mask = project(.none, id: id).layers[0]
        mask.isMask = true
        card.size = Size2(400, 400)
        card.transform.anchor = Vec2(200, 200)
        card.transform.z = 0
        space.orbit = Vec2(0, 90)
        space.isIsometric = false
        space.distance = 2000
        // The card is seen edge on, so turned back to face the camera.
        card.transform.tilt = Tilt(x: 0, y: -90)
        let at = try drawn(framed(space, mask, more: [card]), library).1
        #expect(at(200, 200).near(RGBA(hex: "FF0000")!) && at(140, 200).a == 0 && at(260, 200).a == 0)
    }

    // MARK: Colours, light, perspective and shading

    /// A picture in quarters: red, green, blue and see-through white, from
    /// the top left across and down.
    static func quarters() throws -> Data {
        var bytes = [UInt8]()
        for y in 0..<64 { for x in 0..<64 { bytes += y < 32 ? (x < 32 ? [255, 0, 0, 255] : [0, 255, 0, 255]) : (x < 32 ? [0, 0, 255, 255] : [64, 64, 64, 64]) } }
        let image = try #require(bytes.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        })
        let data = NSMutableData()
        let to = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(to, image, nil)
        try #require(CGImageDestinationFinalize(to))
        return data as Data
    }

    /// The slab with a material, and with its places read as colours too
    /// when `colors` is given.
    static func card(material: [String: Any], colored: Bool = false) throws -> Data {
        let png = try quarters()
        return try glb { json in
            json["materials"] = [material]
            json["textures"] = [["source": 0]]
            json["images"] = [["uri": "data:image/png;base64," + png.base64EncodedString()]]
            var primitive: [String: Any] = ["attributes": ["POSITION": 0], "indices": 1, "material": 0]
            if colored { primitive["attributes"] = ["POSITION": 0, "COLOR_0": 0] }
            json["meshes"] = [["primitives": [primitive]]]
        }
    }

    private func look(_ change: (inout ModelContent) -> Void = { _ in }, file: URL, masking: Bool = false) throws -> (Int, Int) -> P.Pixel {
        let id = UUID()
        var p = project(.none, masking: masking, id: id)
        change(&p.layers[0].model!)
        return try drawn(p, MediaLibrary(locate: { $0 == id ? file : nil })).1
    }

    @Test func itsMaterialsColourIsShownUnlessAnotherIsSet() throws {
        let red = try written(Self.card(material: ["pbrMetallicRoughness": ["baseColorFactor": [1, 0, 0, 1]]]))
        let own = try look(file: red)(200, 200)
        #expect(own.r > 180 && own.g < 5 && own.b < 5 && own.a == 255)
        let blue = try look({ $0.color = RGBA(hex: "0000FF") }, file: red)(200, 200)
        #expect(blue.b > 180 && blue.r < 5)
        // With no material, plain grey.
        let grey = try look(file: try written(Self.glb()))(200, 200)
        #expect(grey.r == grey.g && grey.g == grey.b && grey.r > 150)
    }

    @Test func seeThroughPartsAreSeenThroughAndSolidInAMask() throws {
        let glass = try written(Self.card(material: ["alphaMode": "BLEND", "pbrMetallicRoughness": ["baseColorFactor": [1, 1, 1, 0.25]]]))
        // The slab's front and back, each a quarter solid.
        let seen = try look(file: glass)(200, 200)
        #expect(abs(Double(seen.a) / 255 - 0.4375) < 0.02)
        let masked = try look(file: glass, masking: true)(150, 200)
        #expect(masked.a == 255 && masked.r > 250)
        // Opaque unless it says otherwise, whatever its colour's fourth number.
        #expect(try look(file: try written(Self.card(material: ["pbrMetallicRoughness": ["baseColorFactor": [1, 1, 1, 0.25]]])))(200, 200).a == 255)
        // Leaves: gone where the opacity is under the line.
        #expect(try look(file: try written(Self.card(material: ["alphaMode": "MASK", "pbrMetallicRoughness": ["baseColorFactor": [1, 1, 1, 0.25]]])))(200, 200).a == 0)
    }

    @Test func picturesFromAGLBAndAUSDZAreTheRightWayUp() throws {
        let png = try Self.quarters()
        // GLB counts a picture down from its top, USD up from its foot.
        var numbers = Data()
        for v: Float in [-1, 1, 0, 1, 1, 0, -1, -1, 0, 1, -1, 0, 0, 0, 1, 0, 0, 1, 1, 1] { withUnsafeBytes(of: v.bitPattern.littleEndian) { numbers.append(contentsOf: $0) } }
        for v: UInt16 in [0, 2, 1, 1, 2, 3] { withUnsafeBytes(of: v.littleEndian) { numbers.append(contentsOf: $0) } }
        let start = numbers.count
        numbers.append(png)
        while numbers.count % 4 != 0 { numbers.append(0) }
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0, "TEXCOORD_0": 1], "indices": 2, "material": 0]]]],
            "materials": [["alphaMode": "BLEND", "pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]],
            "textures": [["source": 0]], "images": [["bufferView": 3, "mimeType": "image/png"]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"], ["bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC2"],
                          ["bufferView": 2, "componentType": 5123, "count": 6, "type": "SCALAR"]],
            "bufferViews": [["buffer": 0, "byteLength": 48], ["buffer": 0, "byteOffset": 48, "byteLength": 32], ["buffer": 0, "byteOffset": 80, "byteLength": 12],
                            ["buffer": 0, "byteOffset": start, "byteLength": png.count]],
            "buffers": [["byteLength": numbers.count]],
        ]
        let glb = try written(Self.file(json, numbers))
        let usda = """
        #usda 1.0
        ( upAxis = "Y" )
        def Mesh "Card" ( prepend apiSchemas = ["MaterialBindingAPI"] ) {
            int[] faceVertexCounts = [3, 3]
            int[] faceVertexIndices = [0, 2, 1, 1, 2, 3]
            point3f[] points = [(-1, 1, 0), (1, 1, 0), (-1, -1, 0), (1, -1, 0)]
            texCoord2f[] primvars:st = [(0, 1), (1, 1), (0, 0), (1, 0)] ( interpolation = "vertex" )
            rel material:binding = </Look>
        }
        def Material "Look" {
            token outputs:surface.connect = </Look/Surface.outputs:surface>
            def Shader "Surface" {
                uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor.connect = </Look/Picture.outputs:rgb>
                token outputs:surface
            }
            def Shader "Spots" {
                uniform token info:id = "UsdPrimvarReader_float2"
                string inputs:varname = "st"
                float2 outputs:result
            }
            def Shader "Picture" {
                uniform token info:id = "UsdUVTexture"
                asset inputs:file = @quarters.png@
                float2 inputs:st.connect = </Look/Spots.outputs:result>
                float3 outputs:rgb
            }
        }
        """
        let usdz = try written(Self.zip([("card.usda", Data(usda.utf8)), ("quarters.png", png)]), as: "card.usdz")
        for file in [glb, usdz] {
            let at = try look(file: file), name = file.pathExtension
            let (tl, tr, bl) = (at(130, 130), at(270, 130), at(130, 270))
            #expect(tl.r > 180 && tl.g < 20 && tl.b < 20, "\(name) top left \(tl)")
            #expect(tr.g > 180 && tr.r < 20 && tr.b < 20, "\(name) top right \(tr)")
            #expect(bl.b > 180 && bl.r < 20 && bl.g < 20, "\(name) bottom left \(bl)")
        }
        let through = try look(file: glb)(270, 270)
        #expect(abs(through.a - 64) < 4)
    }

    /// A GLB of `json` and its numbers.
    static func file(_ json: [String: Any], _ numbers: Data) throws -> Data {
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var file = Data()
        func word(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { file.append(contentsOf: $0) } }
        word(0x46546C67); word(2); word(12 + 8 + text.count + 8 + numbers.count)
        word(text.count); word(0x4E4F534A); file.append(text)
        word(numbers.count); word(0x004E4942); file.append(numbers)
        return file
    }

    /// Files stored whole in a zip, each starting on 64 bytes, as USDZ is.
    static func zip(_ files: [(String, Data)]) -> Data {
        func crc(_ data: Data) -> UInt32 {
            ~data.reduce(~UInt32(0)) { c, b in (0..<8).reduce(c ^ UInt32(b)) { c, _ in c & 1 == 1 ? (c >> 1) ^ 0xEDB88320 : c >> 1 } }
        }
        var out = Data(), list = Data()
        func put(_ v: UInt32, _ bytes: Int, _ to: inout Data) { for i in 0..<bytes { to.append(UInt8(truncatingIfNeeded: v >> UInt32(i * 8))) } }
        for (name, data) in files {
            let at = UInt32(out.count), pad = (64 - (out.count + 30 + name.utf8.count + 4) % 64) % 64
            func head(_ to: inout Data) {
                put(0, 2, &to); put(0, 2, &to); put(0, 2, &to); put(33, 2, &to); put(crc(data), 4, &to)
                put(UInt32(data.count), 4, &to); put(UInt32(data.count), 4, &to); put(UInt32(name.utf8.count), 2, &to)
            }
            put(0x04034b50, 4, &out); put(10, 2, &out); head(&out); put(UInt32(pad + 4), 2, &out)
            out.append(contentsOf: name.utf8)
            put(0x1986, 2, &out); put(UInt32(pad), 2, &out); out.append(Data(count: pad)); out.append(data)
            put(0x02014b50, 4, &list); put(10, 2, &list); put(10, 2, &list); head(&list)
            put(0, 2, &list); put(0, 2, &list); put(0, 2, &list); put(0, 2, &list); put(0, 4, &list); put(at, 4, &list)
            list.append(contentsOf: name.utf8)
        }
        let start = UInt32(out.count)
        out.append(list)
        put(0x06054b50, 4, &out); put(0, 4, &out); put(UInt32(files.count), 2, &out); put(UInt32(files.count), 2, &out)
        put(UInt32(list.count), 4, &out); put(start, 4, &out); put(0, 2, &out)
        return out
    }

    @Test func aBrokenPictureLeavesTheShape() throws {
        for image in [["uri": "data:image/png;base64,AAAA"], ["uri": "../../secret.png"], ["bufferView": 99], ["bufferView": 0]] as [[String: Any]] {
            let file = try Self.glb { json in
                json["materials"] = [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]]
                json["textures"] = [["source": 0]]
                json["images"] = [image]
                json["meshes"] = [["primitives": [["attributes": ["POSITION": 0], "indices": 1, "material": 0]]]]
            }
            #expect(try ObjectFile.read(try written(file)).triangles == 12)
        }
    }

    /// Any byte of a file with materials wrong: refused or read, never a stop.
    @Test func damagedLooksAreNotFollowed() throws {
        let good = try Self.card(material: ["alphaMode": "BLEND", "pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "baseColorFactor": [1, 0.5, 0, 1]]], colored: true)
        for _ in 0..<200 {
            var bad = good
            for _ in 0..<3 { bad[Int.random(in: 0..<bad.count)] = UInt8.random(in: 0...255) }
            _ = try? ObjectFile.read(try written(bad))
        }
    }

    @Test func theLightComesFromWhereItIsSet() throws {
        let slab = try written(Self.glb())
        // Turned to show two faces, each lit when the light is on its side.
        func faces(_ angle: Double) throws -> (left: Int, right: Int) {
            let at = try look({ $0.turn = Turn3D(y: 45); $0.light = ObjectLight(angle: angle, height: 20) }, file: slab)
            return (at(130, 200).r, at(280, 200).r)
        }
        let fromLeft = try faces(-90), fromRight = try faces(90)
        #expect(fromLeft.left > fromLeft.right + 60 && fromRight.right > fromRight.left + 60)
    }

    @Test func perspectiveSpreadsWhatIsNearAndIsNeverCut() throws {
        let slab = try written(Self.glb())
        // The slab's front is nearer than its middle: wider than flat.
        #expect(try look(file: slab)(92, 200).a == 0 && look({ $0.perspective = 1 }, file: slab)(80, 200).a == 255)
        let mesh = try ObjectFile.read(slab)
        for turn in [Turn3D.none, Turn3D(y: 45), Turn3D(x: 50, y: 130, z: 20)] {
            for p in [0.0, 0.5, 1] {
                let pass = ObjectPass()
                let picture = try #require(pass.picture(mesh, as: ResolvedObject(ModelContent(mediaID: UUID(), turn: turn, perspective: p)), box: Size2(100, 100), pixels: 1))
                let s = picture.surface
                s.lock(options: .readOnly, seed: nil)
                defer { s.unlock(options: .readOnly, seed: nil) }
                let bytes = s.baseAddress.assumingMemoryBound(to: UInt8.self)
                func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[y * s.bytesPerRow + x * 4 + 3] }
                #expect((0..<s.width).allSatisfy { alpha($0, 0) == 0 && alpha($0, s.height - 1) == 0 })
                #expect((0..<s.height).allSatisfy { alpha(0, $0) == 0 && alpha(s.width - 1, $0) == 0 })
                #expect(alpha(s.width / 2, s.height / 2) == 255)
            }
        }
    }

    @Test func shadingLiesOverWhatIsMaskedAndNowhereElse() throws {
        let slab = try written(Self.glb())
        func at(_ shading: Double, _ light: Double) throws -> (Int, Int) -> P.Pixel {
            try look({ $0.turn = Turn3D(y: 45); $0.shading = shading; $0.light = ObjectLight(angle: light, height: 10) }, file: slab, masking: true)
        }
        let plain = try at(0, -90), lit = try at(1, 90), half = try at(0.5, 90)
        // The left face is away from a light on the right.
        #expect(plain(130, 200).r > 250)
        #expect(lit(130, 200).r < 200 && lit(130, 200).a == 255 && lit(130, 200).b < 10)
        #expect(half(130, 200).r > lit(130, 200).r + 15 && half(130, 200).r < 245)
        // The same outline, and nothing where nothing was.
        for x in stride(from: 60, to: 340, by: 1) { #expect(abs(lit(x, 200).a - plain(x, 200).a) < 3, "\(x)") }
    }

    /// A picture that covers only part of the mask is shaded only there.
    @Test func shadingKeepsToTheLayerItShades() throws {
        let id = UUID(), url = try written(Self.glb())
        var p = project(Turn3D(y: 45), masking: true, id: id)
        p.layers[0].model?.shading = 1
        p.layers[0].model?.light = ObjectLight(angle: 90, height: 10)
        p.layers.removeLast()
        p.layers[1] = Layer(name: "Small", content: p.layers[1].content, size: Size2(60, 60), position: Vec2(140, 200))
        let at = try drawn(p, MediaLibrary(locate: { $0 == id ? url : nil })).1
        #expect(at(140, 200).a == 255 && at(140, 200).r < 200 && at(140, 150).a == 0 && at(200, 200).a == 0)
    }

    @Test func shadingComesAndGoesWithoutBeingLeftBehind() throws {
        let id = UUID(), url = try written(Self.glb())
        let renderer = CoreAnimationRenderer()
        renderer.media = MediaLibrary(locate: { $0 == id ? url : nil })
        var p = project(Turn3D(y: 45), masking: true, id: id)
        func shades() -> Int {
            func count(_ l: CALayer) -> Int { (l.compositingFilter == nil ? 0 : 1) + (l.sublayers ?? []).reduce(0) { $0 + count($1) } }
            return count(renderer.rootLayer)
        }
        renderer.render(evaluateDesign(p))
        #expect(shades() == 0)
        p.layers[0].model?.shading = 1
        renderer.render(evaluateDesign(p))
        // One over each of the two layers, from one drawing of the light.
        #expect(shades() == 2 && renderer.objects.drawings == 2)
        p.layers[0].model?.shading = 0.4
        renderer.render(evaluateDesign(p))
        #expect(renderer.objects.drawings == 2, "only fainter, so not drawn again")
        p.layers[0].isMask = false
        renderer.render(evaluateDesign(p))
        #expect(shades() == 0)
        p.layers[0].isMask = true
        p.layers[0].model?.shading = 0
        renderer.render(evaluateDesign(p))
        #expect(shades() == 0)
    }

    /// On the canvas a blurred layer is wrapped in copies and unwrapped
    /// again: its shading stays over it, once, all the way through.
    @Test func shadingStaysOverALayerThatBlurs() throws {
        let id = UUID(), url = try written(Self.glb())
        let renderer = CoreAnimationRenderer()
        renderer.media = MediaLibrary(locate: { $0 == id ? url : nil })
        var p = project(Turn3D(y: 45), masking: true, id: id)
        p.layers[0].model?.shading = 1
        var slide = Action(target: p.layers[1].id, start: 0.5, duration: 1, easing: .linear, spec: .move(MoveAction(mode: .to, end: Vec2(300, 200))))
        slide.motionBlur = 1
        p.actions = [slide]
        // The blur's own copies add up with a blend of their own.
        func shades(_ l: CALayer) -> [CALayer] { (l.compositingFilter == nil || l.superlayer is CAReplicatorLayer ? [] : [l]) + (l.sublayers ?? []).flatMap(shades) }
        for t in [0, 0.9, 1.0, 2.0, 0.9, 0] {
            renderer.render(evaluate(p, at: t, motionBlur: .preview))
            let found = shades(renderer.rootLayer)
            #expect(found.count == 2 && found.allSatisfy { $0.contents != nil && $0.zPosition > 0 }, "at \(t)")
        }
    }
}
