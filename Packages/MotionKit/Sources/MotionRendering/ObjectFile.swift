import CoreGraphics
import Foundation
import ImageIO
import ModelIO
import MetalKit
import MotionModel
import simd

/// Reads a 3D object's file. The system reads USD, OBJ and STL; GLB, which
/// it does not, is read here. Every part of it is read, in its place, into
/// one mesh, with its colours and pictures.
public enum ObjectFile {
    public static let extensions = ["glb", "usdz", "usdc", "usda", "usd", "obj", "stl"]
    /// The largest file read, in bytes.
    static let largest = 500_000_000

    public static func reads(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    public static func read(_ url: URL) throws -> ObjectMesh {
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ObjectFileError.unreadable }
        guard bytes <= largest else { throw ObjectFileError.tooLarge }
        var parts = Parts()
        if url.pathExtension.lowercased() == "glb" {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ObjectFileError.unreadable }
            try GLB(data).gather(into: &parts)
        } else {
            try gather(url, into: &parts)
        }
        return try ObjectMesh(places: parts.places, normals: parts.normals, indices: parts.indices, spots: parts.spots, colors: parts.colors,
                              parts: parts.runs, materials: parts.materials, pictures: parts.pictures,
                              movers: parts.movers, motion: parts.motion)
    }

    /// Everything read so far, in the object's own space.
    struct Parts {
        var places: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        /// Empty until a part has any, and then one for each place.
        var spots: [SIMD2<Float>] = []
        var colors: [SIMD4<UInt8>] = []
        /// Which material each part's indices are of; -1 for none.
        var runs: [(material: Int, count: Int)] = []
        /// Which moving part (`ObjectMotion.parts`) each run is on, its
        /// corners placed from there; -1 for what stands still.
        var movers: [Int] = []
        var motion: ObjectMotion?
        var materials: [ObjectMaterial] = []
        var pictures: [CGImage] = []

        /// Adds a part placed by `m`. `normals`, `spots` and `colors` may be
        /// empty. `runs` splits `indices` by material, in order.
        mutating func add(_ p: [SIMD3<Float>], normals n: [SIMD3<Float>], spots s: [SIMD2<Float>] = [], colors c: [SIMD4<UInt8>] = [],
                          indices i: [UInt32], runs r: [(material: Int, count: Int)], placed m: simd_float4x4, on mover: Int = -1) throws {
            guard indices.count + i.count <= ObjectMesh.mostTriangles * 3,
                  places.count + p.count <= ObjectMesh.mostTriangles * 3 else { throw ObjectFileError.tooLarge }
            guard i.allSatisfy({ Int($0) < p.count }) else { throw ObjectFileError.damaged }
            let base = UInt32(places.count)
            places += p.map { let v = m * SIMD4($0, 1); return SIMD3(v.x, v.y, v.z) }
            // Normals keep square to their surfaces when a part is squashed.
            let linear = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                       SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                       SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
            let turn = abs(linear.determinant) > 1e-20 ? linear.inverse.transpose : linear
            normals += p.indices.map { $0 < n.count ? turn * n[$0] : .zero }
            if !s.isEmpty || !spots.isEmpty {
                spots += Array(repeating: .zero, count: Int(base) - spots.count)
                spots += p.indices.map { $0 < s.count && s[$0].x.isFinite && s[$0].y.isFinite ? s[$0] : .zero }
            }
            if !c.isEmpty || !colors.isEmpty {
                colors += Array(repeating: SIMD4(repeating: 255), count: Int(base) - colors.count)
                colors += p.indices.map { $0 < c.count ? c[$0] : SIMD4(repeating: 255) }
            }
            indices += i.map { base + $0 }
            runs += r
            movers += Array(repeating: mover, count: r.count)
        }
    }

    // MARK: The system's formats

    private static func gather(_ url: URL, into parts: inout Parts) throws {
        guard MDLAsset.canImportFileExtension(url.pathExtension) else { throw ObjectFileError.unreadable }
        let layout = MDLVertexDescriptor()
        layout.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
        layout.attributes[1] = MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 12, bufferIndex: 0)
        layout.attributes[2] = MDLVertexAttribute(name: MDLVertexAttributeTextureCoordinate, format: .float2, offset: 24, bufferIndex: 0)
        layout.attributes[3] = MDLVertexAttribute(name: MDLVertexAttributeColor, format: .float3, offset: 32, bufferIndex: 0)
        layout.layouts[0] = MDLVertexBufferLayout(stride: 44)
        // An OBJ's colours are in a file beside it, which a project does not
        // take along; an STL has none.
        let hasLook = url.pathExtension.lowercased().hasPrefix("usd")
        let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
        // Only a USDZ holds its pictures. The others would name files of
        // their own choosing, anywhere on the Mac.
        let hasPictures = url.pathExtension.lowercased() == "usdz"
        if hasPictures { asset.loadTextures() }
        var known: [ObjectIdentifier: Int] = [:], drawn: [ObjectIdentifier: Int] = [:], kept: [MDLMaterial] = []
        func look(_ material: MDLMaterial?) -> Int {
            guard hasLook, let material else { return -1 }
            if let i = known[ObjectIdentifier(material)] { return i }
            guard var made = Self.look(material, picture: { texture in
                guard hasPictures else { return nil }
                if let i = drawn[ObjectIdentifier(texture)] { return i }
                guard parts.pictures.count < Self.mostPictures, let image = texture.imageFromTexture()?.takeUnretainedValue() else { return nil }
                parts.pictures.append(image)
                drawn[ObjectIdentifier(texture)] = parts.pictures.count - 1
                return parts.pictures.count - 1
            }) else { return -1 }
            made.name = ObjectMaterial.name(material.name, place: parts.materials.count)
            parts.materials.append(made)
            // Held, or another could be made in its place in memory.
            kept.append(material)
            known[ObjectIdentifier(material)] = parts.materials.count - 1
            return parts.materials.count - 1
        }
        // Files with z up (many from CAD and Blender) stand up here too.
        let upright = asset.upAxis.z > 0.5
            ? simd_float4x4([1, 0, 0, 0], [0, 0, -1, 0], [0, 1, 0, 0], [0, 0, 0, 1]) : matrix_identity_float4x4
        func visit(_ object: MDLObject, _ outer: simd_float4x4, _ depth: Int) throws {
            guard depth < 64 else { throw ObjectFileError.damaged }
            let place = outer * (object.transform?.matrix ?? matrix_identity_float4x4)
            if let mesh = object as? MDLMesh { try add(mesh, placed: place) }
            for child in object.children.objects { try visit(child, place, depth + 1) }
            if let instance = object.instance { try visit(instance, place, depth + 1) }
        }
        func add(_ mesh: MDLMesh, placed m: simd_float4x4) throws {
            let count = mesh.vertexCount
            guard count > 0, count <= ObjectMesh.mostTriangles * 3 else {
                if count > 0 { throw ObjectFileError.tooLarge }
                return
            }
            // Asked before the layout is set, which gives every mesh all four.
            let hasSpots = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate) != nil
            let hasColors = hasLook && mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeColor) != nil
            mesh.vertexDescriptor = layout
            guard let buffer = mesh.vertexBuffers.first, buffer.length >= count * 44 else { throw ObjectFileError.damaged }
            let map = buffer.map()
            var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], s: [SIMD2<Float>] = [], c: [SIMD4<UInt8>] = []
            p.reserveCapacity(count)
            n.reserveCapacity(count)
            for i in 0..<count {
                let v = map.bytes + i * 44
                func number(_ k: Int) -> Float { v.loadUnaligned(fromByteOffset: k * 4, as: Float.self) }
                p.append(SIMD3(number(0), number(1), number(2)))
                n.append(SIMD3(number(3), number(4), number(5)))
                // USD counts a picture's height from its foot, Twine from its top.
                if hasSpots { s.append(SIMD2(number(6), 1 - number(7))) }
                if hasColors { c.append(byte(SIMD4(number(8), number(9), number(10), 1))) }
            }
            var indices: [UInt32] = [], runs: [(material: Int, count: Int)] = []
            for case let part as MDLSubmesh in mesh.submeshes ?? [] {
                let triangles = part.geometryType == .triangles ? part
                    : MDLSubmesh(mdlSubmesh: part, indexType: .uInt32, geometryType: .triangles)
                guard let triangles else { continue }
                let count = triangles.indexCount / 3 * 3
                guard count > 0 else { continue }
                guard indices.count + count <= ObjectMesh.mostTriangles * 3 else { throw ObjectFileError.tooLarge }
                let list = triangles.indexBuffer(asIndexType: .uInt32)
                guard list.length >= count * 4 else { throw ObjectFileError.damaged }
                let map = list.map()
                for i in 0..<count { indices.append(map.bytes.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)) }
                runs.append((look(part.material), count))
            }
            try parts.add(p, normals: n, spots: s, colors: c, indices: indices, runs: runs, placed: m)
        }
        for i in 0..<asset.count {
            if let object = asset[i] { try visit(object, upright, 0) }
        }
    }

    /// A material's colour, opacity and picture, as the system read them.
    private static func look(_ material: MDLMaterial, picture: (MDLTexture) -> Int?) -> ObjectMaterial? {
        var look = ObjectMaterial(color: SIMD4(1, 1, 1, 1))
        var found = false
        if let base = material.property(with: .baseColor) {
            switch base.type {
            case .float3:
                let v = base.float3Value
                look.color = held(SIMD4(v.x, v.y, v.z, 1))
                found = true
            case .float4:
                look.color = held(base.float4Value)
                found = true
            case .color:
                if let linear = CGColorSpace(name: CGColorSpace.linearSRGB), let color = base.color?.converted(to: linear, intent: .defaultIntent, options: nil),
                   let c = color.components, c.count == 4 {
                    look.color = held(SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), Float(c[3])))
                    found = true
                }
            case .texture:
                if let sampler = base.textureSamplerValue, let texture = sampler.texture, let i = picture(texture) {
                    look.picture = i
                    if let filter = sampler.hardwareFilter { look.edges = (edge(filter.sWrapMode), edge(filter.tWrapMode)) }
                    found = true
                }
            default: break
            }
        }
        if let opacity = material.property(with: .opacity), opacity.type == .float, opacity.floatValue.isFinite, opacity.floatValue < 1 {
            look.color.w *= max(opacity.floatValue, 0)
        }
        look.blends = look.color.w < 1
        return found ? look : nil
    }

    private static func edge(_ mode: MDLMaterialTextureWrapMode) -> ObjectMaterial.Edge {
        switch mode {
        case .clamp: .holds
        case .mirror: .mirrors
        default: .repeats
        }
    }

    // MARK: Colours and pictures

    /// The most pictures one object's file is read with; past it, the parts
    /// that use the rest show their plain colour.
    static let mostPictures = 256

    /// A colour from a file, each part a number from 0 to 1.
    static func held(_ c: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4((0..<4).map { c[$0].isFinite ? min(max(c[$0], 0), 1) : 1 })
    }

    /// A linear colour as sRGB bytes.
    static func byte(_ c: SIMD4<Float>) -> SIMD4<UInt8> {
        let c = held(c)
        func srgb(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return SIMD4(UInt8(srgb(c.x) * 255 + 0.5), UInt8(srgb(c.y) * 255 + 0.5), UInt8(srgb(c.z) * 255 + 0.5), UInt8(c.w * 255 + 0.5))
    }

    /// A picture's bytes read no larger than `most` on its longer side.
    static func picture(_ data: Data, most: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: most,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}

/// A GLB file: glTF's JSON and the numbers it speaks of, in one. Every
/// count and place in it is checked against what is there before it is
/// read, as a file can come from anyone.
struct GLB {
    private let json: [String: Any]
    /// The numbers' chunk.
    private let bin: Data

    init(_ data: Data) throws {
        func word(_ at: Int) throws -> Int {
            guard at >= 0, at + 4 <= data.count else { throw ObjectFileError.damaged }
            return data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        }
        guard data.count > 20, try word(0) == 0x46546C67 else { throw ObjectFileError.unreadable }
        var at = 12
        var text: Data?, numbers: Data?
        while at + 8 <= data.count {
            let length = try word(at), kind = try word(at + 4), start = at + 8
            guard length <= data.count - start else { throw ObjectFileError.damaged }
            let chunk = data.subdata(in: data.startIndex + start..<data.startIndex + start + length)
            if kind == 0x4E4F534A, text == nil { text = chunk }
            if kind == 0x004E4942, numbers == nil { numbers = chunk }
            // Chunks start on whole steps of four bytes.
            at = start + (length + 3) / 4 * 4
        }
        guard let text, let object = try? JSONSerialization.jsonObject(with: text) as? [String: Any] else { throw ObjectFileError.damaged }
        json = object
        bin = numbers ?? Data()
    }

    private func list(_ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }

    /// A whole number from the file: nothing negative, broken or huge.
    private static func whole(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, n.doubleValue >= 0, n.doubleValue < 1e15 else { return nil }
        return n.intValue
    }

    private static func floats(_ value: Any?, _ count: Int) -> [Float]? {
        guard let list = value as? [NSNumber], list.count == count else { return nil }
        return list.map(\.floatValue)
    }

    func gather(into parts: inout ObjectFile.Parts) throws {
        let needed = json["extensionsRequired"] as? [String] ?? []
        if needed.contains(where: { $0.contains("draco") || $0.contains("meshopt") }) { throw ObjectFileError.compressed }
        let nodes = list("nodes")
        var roots: [Int] = []
        let scenes = list("scenes")
        let shown = Self.whole(json["scene"]) ?? 0
        if scenes.indices.contains(shown) {
            roots = (scenes[shown]["nodes"] as? [Any] ?? []).compactMap(Self.whole)
        } else {
            // No scene: every node that is in no other.
            let held = Set(nodes.flatMap { ($0["children"] as? [Any] ?? []).compactMap(Self.whole) })
            roots = nodes.indices.filter { !held.contains($0) }
        }
        readLooks(into: &parts)
        let moves = movements(of: nodes)
        var moving: [ObjectMotion.Part] = []
        // Each node is in one place, so none is met twice in a sound file.
        var met = Set<Int>()
        // Each with where it is from the moving part it is on, or from the
        // middle of the file when it is on none.
        var waiting = roots.map { ($0, matrix_identity_float4x4, -1) }
        while let (i, outer, on) = waiting.popLast() {
            guard nodes.indices.contains(i), met.insert(i).inserted else { throw ObjectFileError.damaged }
            var place = outer * Self.place(of: nodes[i]), mover = on
            if var part = moves[i] {
                part.parent = on < 0 ? nil : on
                part.outer = outer
                moving.append(part)
                mover = moving.count - 1
                place = matrix_identity_float4x4
            }
            if let mesh = Self.whole(nodes[i]["mesh"]) { try add(mesh: mesh, placed: place, on: mover, into: &parts) }
            waiting += (nodes[i]["children"] as? [Any] ?? []).compactMap(Self.whole).map { ($0, place, mover) }
        }
        if !moving.isEmpty { parts.motion = ObjectMotion(parts: moving, drawn: Set(parts.movers.filter { $0 >= 0 })) }
    }

    /// What the file's animations do to its nodes, all of them at once:
    /// Blender writes one for each object that moves. Where two move the
    /// same node the same way, the first does. Shapes that change (shape
    /// keys) and bones are not read. One that cannot be read is left out,
    /// never a refusal: the shape is whole.
    private func movements(of nodes: [[String: Any]]) -> [Int: ObjectMotion.Part] {
        var made: [Int: ObjectMotion.Part] = [:], values = 0
        for animation in list("animations") {
            let samplers = animation["samplers"] as? [[String: Any]] ?? []
            for channel in animation["channels"] as? [[String: Any]] ?? [] {
                guard let s = Self.whole(channel["sampler"]), samplers.indices.contains(s), let target = channel["target"] as? [String: Any],
                      let node = Self.whole(target["node"]), nodes.indices.contains(node), nodes[node]["matrix"] == nil,
                      let path = target["path"] as? String, ["translation", "rotation", "scale"].contains(path),
                      let input = Self.whole(samplers[s]["input"]), let output = Self.whole(samplers[s]["output"]) else { continue }
                var part = made[node] ?? ObjectMotion.Part(place: Self.parts(of: nodes[node]))
                guard (path == "translation" ? part.move : path == "rotation" ? part.turn : part.scale) == nil else { continue }
                let across = path == "rotation" ? 4 : 3
                let between: ObjectMotion.Channel.Between = switch samplers[s]["interpolation"] as? String {
                case "STEP": .steps
                case "CUBICSPLINE": .curves
                default: .linear
                }
                guard let times = try? numbers(input, across: 1, fractions: true), let n = try? numbers(output, across: across),
                      let read = ObjectMotion.Channel(between, times: times.map { Float($0) }, values: stride(from: 0, to: n.count, by: across).map {
                          SIMD4(Float(n[$0]), Float(n[$0 + 1]), Float(n[$0 + 2]), across == 4 ? Float(n[$0 + 3]) : 0)
                      }) else { continue }
                // Many channels can be of the same few numbers in the file.
                values += read.values.count
                guard values <= ObjectMotion.mostValues, made[node] != nil || made.count < ObjectMotion.mostParts else { return [:] }
                switch path {
                case "translation": part.move = read
                case "rotation": part.turn = read
                default: part.scale = read
                }
                made[node] = part
            }
        }
        return made
    }

    private static func place(of node: [String: Any]) -> simd_float4x4 {
        if let m = floats(node["matrix"], 16) {
            return simd_float4x4([m[0], m[1], m[2], m[3]], [m[4], m[5], m[6], m[7]], [m[8], m[9], m[10], m[11]], [m[12], m[13], m[14], m[15]])
        }
        return parts(of: node).matrix
    }

    private static func parts(of node: [String: Any]) -> ObjectMotion.Place {
        let s = floats(node["scale"], 3) ?? [1, 1, 1], r = floats(node["rotation"], 4) ?? [0, 0, 0, 1]
        let t = floats(node["translation"], 3) ?? [0, 0, 0]
        return ObjectMotion.Place(move: SIMD3(t[0], t[1], t[2]), turn: SIMD4(r[0], r[1], r[2], r[3]), scale: SIMD3(s[0], s[1], s[2]))
    }

    private func add(mesh: Int, placed: simd_float4x4, on mover: Int, into parts: inout ObjectFile.Parts) throws {
        let meshes = list("meshes")
        guard meshes.indices.contains(mesh) else { throw ObjectFileError.damaged }
        for part in meshes[mesh]["primitives"] as? [[String: Any]] ?? [] {
            // 4, 5 and 6 are triangles, one by one, in a strip and in a fan;
            // points and lines have no surface to draw.
            let mode = part["mode"] == nil ? 4 : Self.whole(part["mode"]) ?? 4
            guard (4...6).contains(mode), let attributes = part["attributes"] as? [String: Any],
                  let position = Self.whole(attributes["POSITION"]) else { continue }
            let places = try vectors(position)
            let normals = try Self.whole(attributes["NORMAL"]).map(vectors) ?? []
            let material = Self.whole(part["material"]).flatMap { parts.materials.indices.contains($0) ? $0 : nil } ?? -1
            let spots = try material >= 0 ? spots(attributes, material: material) : []
            let colors = try Self.whole(attributes["COLOR_0"]).map(colors) ?? []
            var order: [UInt32]
            if let indices = Self.whole(part["indices"]) {
                order = try numbers(indices, across: 1).map { UInt32($0) }
            } else {
                order = Array(0..<UInt32(places.count))
            }
            if mode != 4 {
                guard order.count >= 3 else { continue }
                order = (0..<order.count - 2).flatMap { i -> [UInt32] in
                    mode == 6 ? [order[0], order[i + 1], order[i + 2]]
                        : i % 2 == 0 ? [order[i], order[i + 1], order[i + 2]] : [order[i + 1], order[i], order[i + 2]]
                }
            }
            order.removeLast(order.count % 3)
            try parts.add(places, normals: normals, spots: spots, colors: colors, indices: order, runs: [(material, order.count)], placed: placed, on: mover)
        }
    }

    // MARK: Colours and pictures

    /// The file's materials, one for one, with the pictures they use. One
    /// that cannot be read is plain, never a refusal: the shape is whole.
    private func readLooks(into parts: inout ObjectFile.Parts) {
        let textures = list("textures"), images = list("images"), samplers = list("samplers")
        var read: [Int: Int?] = [:]
        let most = ObjectPicture.longestSide(of: images.count)
        func edge(_ value: Any?) -> ObjectMaterial.Edge {
            switch Self.whole(value) {
            case 33071: .holds
            case 33648: .mirrors
            default: .repeats
            }
        }
        for material in list("materials").prefix(65_536) {
            let surface = material["pbrMetallicRoughness"] as? [String: Any] ?? [:]
            let factor = Self.floats(surface["baseColorFactor"], 4) ?? [1, 1, 1, 1]
            var look = ObjectMaterial(color: ObjectFile.held(SIMD4(factor[0], factor[1], factor[2], factor[3])))
            switch material["alphaMode"] as? String {
            case "BLEND": look.blends = true
            case "MASK": look.cutoff = min(max((material["alphaCutoff"] as? NSNumber)?.floatValue ?? 0.5, 0.001), 1)
            default: look.color.w = 1
            }
            if let used = surface["baseColorTexture"] as? [String: Any], let t = Self.whole(used["index"]), textures.indices.contains(t) {
                let other = (textures[t]["extensions"] as? [String: Any])?["EXT_texture_webp"] as? [String: Any]
                if let i = Self.whole(textures[t]["source"]) ?? Self.whole(other?["source"]), images.indices.contains(i) {
                    if read[i] == nil {
                        let picture = parts.pictures.count < ObjectFile.mostPictures ? bytes(of: images[i]).flatMap { ObjectFile.picture($0, most: most) } : nil
                        if let picture { parts.pictures.append(picture) }
                        read[i] = .some(picture == nil ? nil : parts.pictures.count - 1)
                    }
                    look.picture = read[i] ?? nil
                }
                if let s = Self.whole(textures[t]["sampler"]), samplers.indices.contains(s) {
                    look.edges = (edge(samplers[s]["wrapS"]), edge(samplers[s]["wrapT"]))
                }
            }
            look.name = ObjectMaterial.name(material["name"] as? String, place: parts.materials.count)
            parts.materials.append(look)
        }
    }

    /// A picture's own bytes, from the file's numbers or written into its
    /// JSON. One that names another file is left out: a GLB comes alone.
    private func bytes(of image: [String: Any]) -> Data? {
        let views = list("bufferViews")
        if let v = Self.whole(image["bufferView"]), views.indices.contains(v), Self.whole(views[v]["buffer"]) ?? 0 == 0,
           let length = Self.whole(views[v]["byteLength"]) {
            let start = Self.whole(views[v]["byteOffset"]) ?? 0
            guard length > 0, start <= bin.count, length <= bin.count - start else { return nil }
            return bin.subdata(in: bin.startIndex + start..<bin.startIndex + start + length)
        }
        guard let uri = image["uri"] as? String, uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(uri[uri.index(after: comma)...]))
    }

    /// Where each corner is on its material's picture.
    private func spots(_ attributes: [String: Any], material: Int) throws -> [SIMD2<Float>] {
        let materials = list("materials")
        guard materials.indices.contains(material), let surface = materials[material]["pbrMetallicRoughness"] as? [String: Any],
              let used = surface["baseColorTexture"] as? [String: Any] else { return [] }
        let moved = (used["extensions"] as? [String: Any])?["KHR_texture_transform"] as? [String: Any] ?? [:]
        let set = Self.whole(moved["texCoord"]) ?? Self.whole(used["texCoord"]) ?? 0
        guard let accessor = Self.whole(attributes["TEXCOORD_\(set)"]) else { return [] }
        let n = try numbers(accessor, across: 2)
        let offset = Self.floats(moved["offset"], 2) ?? [0, 0], scale = Self.floats(moved["scale"], 2) ?? [1, 1]
        let r = (moved["rotation"] as? NSNumber)?.floatValue ?? 0, c = cos(r), s = sin(r)
        return stride(from: 0, to: n.count, by: 2).map {
            let u = Float(n[$0]) * scale[0], v = Float(n[$0 + 1]) * scale[1]
            return SIMD2(c * u + s * v + offset[0], c * v - s * u + offset[1])
        }
    }

    private func colors(_ accessor: Int) throws -> [SIMD4<UInt8>] {
        let accessors = list("accessors")
        guard accessors.indices.contains(accessor) else { throw ObjectFileError.damaged }
        let across = accessors[accessor]["type"] as? String == "VEC3" ? 3 : 4
        let n = try numbers(accessor, across: across)
        return stride(from: 0, to: n.count, by: across).map {
            ObjectFile.byte(SIMD4(Float(n[$0]), Float(n[$0 + 1]), Float(n[$0 + 2]), across == 4 ? Float(n[$0 + 3]) : 1))
        }
    }

    private func vectors(_ accessor: Int) throws -> [SIMD3<Float>] {
        let n = try numbers(accessor, across: 3)
        return stride(from: 0, to: n.count, by: 3).map { SIMD3(Float(n[$0]), Float(n[$0 + 1]), Float(n[$0 + 2])) }
    }

    /// An accessor's numbers in order, `across` for each entry. Single ones
    /// are places in a list, never `fractions`, unless asked for.
    private func numbers(_ accessor: Int, across: Int, fractions: Bool = false) throws -> [Double] {
        let accessors = list("accessors"), views = list("bufferViews")
        guard accessors.indices.contains(accessor) else { throw ObjectFileError.damaged }
        let a = accessors[accessor]
        guard a["sparse"] == nil, let count = Self.whole(a["count"]), a["type"] as? String == (across == 1 ? "SCALAR" : "VEC\(across)"),
              let type = Self.whole(a["componentType"]), let view = Self.whole(a["bufferView"]), views.indices.contains(view),
              Self.whole(views[view]["buffer"]) ?? 0 == 0 else { throw ObjectFileError.damaged }
        guard count <= ObjectMesh.mostTriangles * 3 else { throw ObjectFileError.tooLarge }
        let wide: Int
        switch type {
        case 5120, 5121: wide = 1
        case 5122, 5123: wide = 2
        case 5125, 5126: wide = 4
        default: throw ObjectFileError.damaged
        }
        guard across > 1 || fractions || [5121, 5123, 5125].contains(type) else { throw ObjectFileError.damaged }
        if (views[view]["extensions"] as? [String: Any])?.keys.contains(where: { $0.contains("meshopt") }) == true { throw ObjectFileError.compressed }
        let step = Self.whole(views[view]["byteStride"]) ?? wide * across
        let start = (Self.whole(views[view]["byteOffset"]) ?? 0) + (Self.whole(a["byteOffset"]) ?? 0)
        guard count > 0 else { return [] }
        guard step >= wide * across, step <= 4096, start + step * (count - 1) + wide * across <= bin.count else { throw ObjectFileError.damaged }
        let normalized = a["normalized"] as? Bool ?? false
        return bin.withUnsafeBytes { bytes in
            var out: [Double] = []
            out.reserveCapacity(count * across)
            for i in 0..<count {
                for k in 0..<across {
                    let at = start + i * step + k * wide
                    switch type {
                    case 5120: let v = Double(bytes.loadUnaligned(fromByteOffset: at, as: Int8.self)); out.append(normalized ? max(v / 127, -1) : v)
                    case 5121: let v = Double(bytes[at]); out.append(normalized ? v / 255 : v)
                    case 5122: let v = Double(bytes.loadUnaligned(fromByteOffset: at, as: Int16.self)); out.append(normalized ? max(v / 32767, -1) : v)
                    case 5123: let v = Double(bytes.loadUnaligned(fromByteOffset: at, as: UInt16.self)); out.append(normalized ? v / 65535 : v)
                    case 5125: out.append(Double(bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                    default: out.append(Double(bytes.loadUnaligned(fromByteOffset: at, as: Float.self)))
                    }
                }
            }
            return out
        }
    }
}
