import Foundation
import ModelIO
import MetalKit
import MotionModel
import simd

/// Reads a 3D object's file. The system reads USD, OBJ and STL; GLB, which
/// it does not, is read here. Only the shape is read: every part of it, in
/// its place, in one mesh.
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
        return try ObjectMesh(places: parts.places, normals: parts.normals, indices: parts.indices)
    }

    /// Everything read so far, in the object's own space.
    struct Parts {
        var places: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        /// Adds a part placed by `m`. `normals` may be empty.
        mutating func add(_ p: [SIMD3<Float>], normals n: [SIMD3<Float>], indices i: [UInt32], placed m: simd_float4x4) throws {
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
            indices += i.map { base + $0 }
        }
    }

    // MARK: The system's formats

    private static func gather(_ url: URL, into parts: inout Parts) throws {
        guard MDLAsset.canImportFileExtension(url.pathExtension) else { throw ObjectFileError.unreadable }
        let layout = MDLVertexDescriptor()
        layout.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
        layout.attributes[1] = MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 12, bufferIndex: 0)
        layout.layouts[0] = MDLVertexBufferLayout(stride: 24)
        let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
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
            mesh.vertexDescriptor = layout
            guard let buffer = mesh.vertexBuffers.first, buffer.length >= count * 24 else { throw ObjectFileError.damaged }
            let map = buffer.map()
            var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = []
            p.reserveCapacity(count)
            n.reserveCapacity(count)
            for i in 0..<count {
                let v = map.bytes + i * 24
                func number(_ k: Int) -> Float { v.loadUnaligned(fromByteOffset: k * 4, as: Float.self) }
                p.append(SIMD3(number(0), number(1), number(2)))
                n.append(SIMD3(number(3), number(4), number(5)))
            }
            var indices: [UInt32] = []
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
            }
            try parts.add(p, normals: n, indices: indices, placed: m)
        }
        for i in 0..<asset.count {
            if let object = asset[i] { try visit(object, upright, 0) }
        }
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
        // Each node is in one place, so none is met twice in a sound file.
        var met = Set<Int>()
        var waiting = roots.map { ($0, matrix_identity_float4x4) }
        while let (i, outer) = waiting.popLast() {
            guard nodes.indices.contains(i), met.insert(i).inserted else { throw ObjectFileError.damaged }
            let place = outer * Self.place(of: nodes[i])
            if let mesh = Self.whole(nodes[i]["mesh"]) { try add(mesh: mesh, placed: place, into: &parts) }
            waiting += (nodes[i]["children"] as? [Any] ?? []).compactMap(Self.whole).map { ($0, place) }
        }
    }

    private static func place(of node: [String: Any]) -> simd_float4x4 {
        if let m = floats(node["matrix"], 16) {
            return simd_float4x4([m[0], m[1], m[2], m[3]], [m[4], m[5], m[6], m[7]], [m[8], m[9], m[10], m[11]], [m[12], m[13], m[14], m[15]])
        }
        let s = floats(node["scale"], 3) ?? [1, 1, 1], r = floats(node["rotation"], 4) ?? [0, 0, 0, 1]
        let t = floats(node["translation"], 3) ?? [0, 0, 0]
        var turn = matrix_identity_float4x4
        let q = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3])
        if q.length > 0 { turn = simd_float4x4(q.normalized) }
        var m = turn * simd_float4x4(diagonal: [s[0], s[1], s[2], 1])
        m.columns.3 = [t[0], t[1], t[2], 1]
        return m
    }

    private func add(mesh: Int, placed: simd_float4x4, into parts: inout ObjectFile.Parts) throws {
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
            try parts.add(places, normals: normals, indices: order, placed: placed)
        }
    }

    private func vectors(_ accessor: Int) throws -> [SIMD3<Float>] {
        let n = try numbers(accessor, across: 3)
        return stride(from: 0, to: n.count, by: 3).map { SIMD3(Float(n[$0]), Float(n[$0 + 1]), Float(n[$0 + 2])) }
    }

    /// An accessor's numbers in order, `across` for each entry.
    private func numbers(_ accessor: Int, across: Int) throws -> [Double] {
        let accessors = list("accessors"), views = list("bufferViews")
        guard accessors.indices.contains(accessor) else { throw ObjectFileError.damaged }
        let a = accessors[accessor]
        guard a["sparse"] == nil, let count = Self.whole(a["count"]), a["type"] as? String == (across == 1 ? "SCALAR" : "VEC3"),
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
        guard across == 3 || [5121, 5123, 5125].contains(type) else { throw ObjectFileError.damaged }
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
