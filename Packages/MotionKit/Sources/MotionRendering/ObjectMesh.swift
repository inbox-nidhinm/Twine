import Foundation
import Metal
import MotionModel
import simd

/// A 3D object as it is drawn: its triangles on the GPU, moved so the
/// middle of its box is at zero. In the file's own units, x to the right,
/// y up and z towards the viewer. Never changed once made, so an export's
/// thread and the main thread can share one.
public final class ObjectMesh: @unchecked Sendable {
    /// Each corner's place and the way its surface faces.
    struct Corner {
        var place: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// The box round it: how wide, tall and deep it is, seen from the front.
    public let size: SIMD3<Float>
    public let triangles: Int
    let corners: MTLBuffer
    let indices: MTLBuffer

    /// The most triangles an object may have, all its parts together: past
    /// this a turning object no longer keeps up with playback.
    public static let mostTriangles = 2_000_000

    static let device = MTLCreateSystemDefaultDevice()

    /// `normals` empty, or with none for a corner, has each such corner face
    /// as the triangles round it do.
    init(places: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [UInt32]) throws {
        guard let device = Self.device, !places.isEmpty, indices.count >= 3 else { throw ObjectFileError.empty }
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        // The box round what is drawn: a corner no triangle uses is not seen.
        for i in indices {
            guard Int(i) < places.count else { throw ObjectFileError.damaged }
            let p = places[Int(i)]
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { throw ObjectFileError.damaged }
            low = min(low, p)
            high = max(high, p)
        }
        let size = high - low, middle = low + size / 2
        guard size.max() > 0, size.max().isFinite else { throw ObjectFileError.empty }
        var corners = places.map { Corner(place: $0 - middle, normal: .zero) }
        for i in 0..<Swift.min(normals.count, corners.count) { corners[i].normal = normals[i] }
        let facing = corners.map { let l = simd_length_squared($0.normal); return l.isFinite && l > 1e-12 }
        if facing.contains(false) {
            for i in corners.indices where !facing[i] { corners[i].normal = .zero }
            for t in stride(from: 0, to: indices.count - 2, by: 3) {
                let (a, b, c) = (Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2]))
                // As long as the triangle is large, so large ones count more.
                let n = simd_cross(corners[b].place - corners[a].place, corners[c].place - corners[a].place)
                for i in [a, b, c] where !facing[i] { corners[i].normal += n }
            }
        }
        guard let cornerBuffer = device.makeBuffer(bytes: corners, length: corners.count * MemoryLayout<Corner>.stride),
              let indexBuffer = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride)
        else { throw ObjectFileError.tooLarge }
        self.size = size
        self.corners = cornerBuffer
        self.indices = indexBuffer
        triangles = indices.count / 3
    }

    /// Its front as a picture's size, the longer side a thousand: what the
    /// project keeps, so a new layer's box has its proportions.
    public var front: (width: Int, height: Int) {
        let longest = max(size.x, size.y)
        // One lying flat, seen edge on, still has a box to take hold of.
        guard longest > 0 else { return (1000, 1000) }
        return (max(Int((size.x / longest * 1000).rounded()), 1), max(Int((size.y / longest * 1000).rounded()), 1))
    }

    /// Points a unit of the object, standing whole in a box of `box`.
    func fit(in box: Size2) -> Double {
        let across = size.x > 0 ? box.width / Double(size.x) : .infinity
        let down = size.y > 0 ? box.height / Double(size.y) : .infinity
        let fit = min(across, down)
        return fit.isFinite ? fit : min(box.width, box.height) / Double(max(size.z, .leastNormalMagnitude))
    }

    /// How far from the middle it reaches across and down once turned, in
    /// its own units.
    func reach(_ turn: Turn3D) -> SIMD2<Double> {
        let m = Self.matrix(turn), h = size / 2
        let r = simd_abs(m.columns.0) * h.x + simd_abs(m.columns.1) * h.y + simd_abs(m.columns.2) * h.z
        return SIMD2(Double(r.x), Double(r.y))
    }

    /// The turn, in the layer's own space (y down, z towards the viewer),
    /// each part as `Pose3D` has it: `y` first, then `x`, then `z`.
    static func matrix(_ turn: Turn3D) -> simd_float3x3 {
        func parts(_ degrees: Double) -> (c: Float, s: Float) {
            // Whole turns taken off first: a hundred turns are as exact as none.
            let r = degrees.remainder(dividingBy: 360) * .pi / 180
            return (Float(cos(r)), Float(sin(r)))
        }
        let (x, y, z) = (parts(turn.x), parts(turn.y), parts(turn.z))
        let aboutX = simd_float3x3([1, 0, 0], [0, x.c, x.s], [0, -x.s, x.c])
        let aboutY = simd_float3x3([y.c, 0, -y.s], [0, 1, 0], [y.s, 0, y.c])
        let aboutZ = simd_float3x3([z.c, z.s, 0], [-z.s, z.c, 0], [0, 0, 1])
        return aboutZ * aboutX * aboutY
    }
}

/// Why a 3D object's file was not taken in, in words for a notice.
public enum ObjectFileError: Error, Equatable {
    case unreadable, damaged, empty, tooLarge
    /// Packed in a way Twine does not read (Draco, meshopt).
    case compressed
}
