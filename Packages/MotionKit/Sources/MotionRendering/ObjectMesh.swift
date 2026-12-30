import Accelerate
import CoreGraphics
import Foundation
import Metal
import MotionEvaluation
import MotionModel
import simd

/// A 3D object as it is drawn: its triangles on the GPU, moved so the
/// middle of its box is at zero. In the file's own units, x to the right,
/// y up and z towards the viewer. Never changed once made, so an export's
/// thread and the main thread can share one.
public final class ObjectMesh: @unchecked Sendable {
    /// Each corner's place, the way its surface faces, where it is on its
    /// material's picture and its own colour.
    struct Corner {
        var place: MTLPackedFloat3
        var normal: MTLPackedFloat3
        var spot: SIMD2<Float>
        /// As sRGB, a byte each, red first.
        var color: SIMD4<UInt8>
    }

    /// The triangles of one material on one moving part (-1, what stands
    /// still), together in `indices`.
    struct Run {
        var material: Int
        var mover = -1
        var start: Int
        var count: Int
    }

    /// A material as it is drawn.
    struct Paint {
        var look: ObjectMaterial
        var picture: MTLTexture?
    }

    /// The box round it: how wide, tall and deep it is, seen from the front.
    /// With parts that move, as it stands when they begin.
    public let size: SIMD3<Float>
    public let triangles: Int
    let corners: MTLBuffer
    let indices: MTLBuffer
    let runs: [Run]
    let paints: [Paint]
    /// The names of its materials that have triangles, in the file's order:
    /// the surfaces a masked layer can be shown on, one by one.
    public let surfaces: [String]

    /// The parts of it that move, and what each does; nil when none do.
    private let motion: ObjectMotion?
    /// The middle of its box in the file, for the moving parts, whose
    /// corners are placed from their own.
    private let middle: SIMD3<Float>
    /// The boxes round what stands still, if anything does, and round each
    /// moving part, from its own place: nil for one with nothing to draw.
    private let still: (low: SIMD3<Float>, high: SIMD3<Float>)?
    private let boxes: [(low: SIMD3<Float>, high: SIMD3<Float>)?]

    /// How far from the middle any of it gets while it moves, so the eye is
    /// in one place throughout; 0 when nothing moves.
    private var farthest: Float = 0

    /// How long the movement in its file goes on, in seconds; nil when it
    /// has none.
    public var duration: Double? { motion.flatMap { $0.length > 0 ? $0.length : nil } }

    /// The most triangles an object may have, all its parts together: past
    /// this a turning object no longer keeps up with playback.
    public static let mostTriangles = 2_000_000

    /// The most surfaces offered, more than a menu can be read for.
    static let mostSurfaces = 200

    static let device = MTLCreateSystemDefaultDevice()

    /// `normals` empty, or with none for a corner, has each such corner face
    /// as the triangles round it do.
    ///
    /// `spots` and `colors` may be empty or short: the rest are at zero and
    /// white. `parts` says which triangles are of which material, by place
    /// in `materials`; those in none are Twine's plain grey. `movers` says
    /// which of the `motion`'s parts each of those is on, its corners placed
    /// from there.
    init(places: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [UInt32], spots: [SIMD2<Float>] = [], colors: [SIMD4<UInt8>] = [],
         parts: [(material: Int, count: Int)] = [], materials: [ObjectMaterial] = [], pictures: [CGImage] = [],
         movers: [Int] = [], motion: ObjectMotion? = nil) throws {
        guard let device = Self.device, !places.isEmpty, indices.count >= 3 else { throw ObjectFileError.empty }
        // Which triangles are on which moving part, by their corners.
        let count = motion?.parts.count ?? 0
        func mover(_ part: Int) -> Int { part < movers.count && movers[part] >= 0 && movers[part] < count ? movers[part] : -1 }
        var spans: [(corners: Range<Int>, material: Int, mover: Int)] = [], at = 0
        for (k, part) in parts.enumerated() where at < indices.count {
            let end = Swift.min(at + max(part.count, 0), indices.count)
            if end > at { spans.append((at..<end, materials.indices.contains(part.material) ? part.material : materials.count, mover(k))) }
            at = end
        }
        if at < indices.count { spans.append((at..<indices.count, materials.count, -1)) }
        // The box round what is drawn: a corner no triangle uses is not seen.
        typealias Box = (low: SIMD3<Float>, high: SIMD3<Float>)
        func box(_ made: Box?, with p: SIMD3<Float>) -> Box { made.map { (min($0.low, p), max($0.high, p)) } ?? (p, p) }
        var still: Box?, boxes = [Box?](repeating: nil, count: count)
        for span in spans {
            var round = span.mover < 0 ? still : boxes[span.mover]
            for i in indices[span.corners] {
                guard Int(i) < places.count else { throw ObjectFileError.damaged }
                let p = places[Int(i)]
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { throw ObjectFileError.damaged }
                round = box(round, with: p)
            }
            if span.mover < 0 { still = round } else { boxes[span.mover] = round }
        }
        // As it stands when its parts begin, or as they end when one begins
        // at no size at all.
        var stands = motion?.places(at: 0) ?? []
        func gone(_ all: [simd_float4x4]) -> Bool { all.indices.contains { boxes[$0] != nil && abs(all[$0].determinant) < 1e-12 } }
        if let motion, gone(stands) {
            let end = motion.places(at: motion.length)
            if !gone(end) { stands = end }
        }
        var whole = still
        for span in spans where span.mover >= 0 {
            let m = stands[span.mover]
            for i in indices[span.corners] {
                let v = m * SIMD4(places[Int(i)], 1)
                guard v.x.isFinite, v.y.isFinite, v.z.isFinite else { throw ObjectFileError.damaged }
                whole = box(whole, with: SIMD3(v.x, v.y, v.z))
            }
        }
        guard let (low, high) = whole else { throw ObjectFileError.empty }
        let size = high - low, middle = low + size / 2
        guard size.max() > 0, size.max().isFinite else { throw ObjectFileError.empty }
        var faces = places.indices.map { $0 < normals.count ? normals[$0] : .zero }
        let facing = faces.map { let l = simd_length_squared($0); return l.isFinite && l > 1e-12 }
        if facing.contains(false) {
            for i in faces.indices where !facing[i] { faces[i] = .zero }
            for t in stride(from: 0, to: indices.count - 2, by: 3) {
                let (a, b, c) = (Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2]))
                // As long as the triangle is large, so large ones count more.
                let n = simd_cross(places[b] - places[a], places[c] - places[a])
                for i in [a, b, c] where !facing[i] { faces[i] += n }
            }
        }
        func packed(_ v: SIMD3<Float>) -> MTLPackedFloat3 { MTLPackedFloat3Make(v.x, v.y, v.z) }
        var onMover = [Bool](repeating: false, count: count > 0 ? places.count : 0)
        if count > 0 { for span in spans where span.mover >= 0 { for i in indices[span.corners] { onMover[Int(i)] = true } } }
        let corners = places.indices.map { i in
            Corner(place: packed(count > 0 && onMover[i] ? places[i] : places[i] - middle), normal: packed(faces[i]), spot: i < spots.count ? spots[i] : .zero,
                   color: i < colors.count ? colors[i] : SIMD4(repeating: 255))
        }
        // One material's triangles together, however many parts they came
        // in, so a file of a thousand parts is still a few drawings; the
        // see-through ones last, over the rest.
        var looks = materials
        struct Kind: Hashable { var material, mover: Int }
        var sorted: [Kind: [Range<Int>]] = [:]
        for span in spans { sorted[Kind(material: span.material, mover: span.mover), default: []].append(span.corners) }
        if spans.contains(where: { $0.material == materials.count }) { looks.append(.plain) }
        var order: [UInt32] = [], runs: [Run] = []
        order.reserveCapacity(indices.count)
        for kind in sorted.keys.sorted(by: {
            (looks[$0.material].blends ? 1 : 0, $0.material, $0.mover) < (looks[$1.material].blends ? 1 : 0, $1.material, $1.mover)
        }) {
            let start = order.count
            for range in sorted[kind] ?? [] { order += indices[range] }
            if order.count > start { runs.append(Run(material: kind.material, mover: kind.mover, start: start, count: order.count - start)) }
        }
        guard let cornerBuffer = device.makeBuffer(bytes: corners, length: corners.count * MemoryLayout<Corner>.stride),
              let indexBuffer = device.makeBuffer(bytes: order, length: order.count * MemoryLayout<UInt32>.stride)
        else { throw ObjectFileError.tooLarge }
        self.size = size
        self.middle = middle
        self.motion = motion
        self.still = still.map { ($0.low - middle, $0.high - middle) }
        self.boxes = boxes
        self.corners = cornerBuffer
        self.indices = indexBuffer
        self.runs = runs
        var made: [Int: MTLTexture] = [:]
        paints = looks.map { look in
            guard let i = look.picture, pictures.indices.contains(i) else { return Paint(look: look) }
            if made[i] == nil { made[i] = ObjectPicture.texture(pictures[i], most: ObjectPicture.longestSide(of: pictures.count)) }
            return Paint(look: look, picture: made[i])
        }
        triangles = indices.count / 3
        var named: [String] = []
        for i in runs.map(\.material).sorted() where !named.contains(looks[i].name) && named.count < Self.mostSurfaces { named.append(looks[i].name) }
        surfaces = named
        // Looked at often enough to find about where it is farthest; a pose
        // past that says so itself.
        if let duration { farthest = (0...120).map { pose(at: duration * Double($0) / 120).reach }.max() ?? 0 }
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

    /// Its parts at one moment.
    struct Pose {
        /// Where each moving part is, from the middle of the object's box.
        var moves: [simd_float4x4] = []
        /// The corners of the boxes round all of it, y running down.
        var corners: [SIMD3<Float>]
        /// How far the farthest of them gets from the middle while it moves.
        var reach: Float
    }

    /// The moment it is drawn at `time` seconds into its movement: the same
    /// one past the end as at it, and nil when nothing on it moves.
    func moment(_ time: Double) -> Double? { duration.map { time.isFinite ? min(max(time, 0), $0) : 0 } }

    func pose(at time: Double) -> Pose {
        func corners(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> [SIMD3<Float>] {
            (0..<8).map { SIMD3($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z) }
        }
        guard let motion else { return Pose(corners: corners(-size / 2, size / 2), reach: simd_length(size) / 2) }
        var moves = motion.places(at: time), all = still.map { corners($0.low, $0.high) } ?? []
        for i in moves.indices {
            moves[i].columns.3 -= SIMD4(middle, 0)
            guard let box = boxes[i] else { continue }
            all += corners(box.low, box.high).map { let v = moves[i] * SIMD4($0, 1); return SIMD3(v.x, v.y, v.z) }
        }
        return Pose(moves: moves, corners: all.map { $0 * SIMD3(1, -1, 1) }, reach: max(all.map { simd_length($0) }.max() ?? 0, farthest))
    }

    /// How much nearer, in shares of the way to the eye, a unit towards the
    /// viewer is: 0 with no perspective. At most the eye is half as far
    /// again as the object's farthest corner from its middle, so no part of
    /// it ever reaches the eye, however it is turned. A part that moves out
    /// past that (`reach`) pushes the eye back before it.
    func narrowing(_ perspective: Double, reach: Float = 0) -> Double {
        let p = perspective.isFinite ? min(max(perspective, 0), 1) : 0
        let near = p / (1.5 * Double(max(simd_length(size) / 2, .leastNormalMagnitude)))
        return reach > 0 ? min(near, 0.9 / Double(reach)) : near
    }

    /// How it stands for one drawing, in its own units.
    struct Stance {
        /// Turned as it is, and leant as a 3D frame's camera sees it.
        var turn: simd_float3x3
        /// For the ways its surfaces face, which a lean or a stretch would
        /// otherwise turn.
        var facing: simd_float3x3
        /// For the way a flat piece faces once turned, back to before the lean.
        var upright: simd_float3x3
        /// How much nearer to the eye a unit towards it is.
        var near: Double

        /// How far from the middle what is within `points` (`Pose.corners`)
        /// reaches across, down and in depth, and where they are seen. Nil
        /// when a part of it is at the eye or behind it.
        func reach(_ points: [SIMD3<Float>]) -> (box: SIMD3<Double>, corners: [SIMD2<Double>])? {
            var box = SIMD3<Double>(0, 0, 0), corners: [SIMD2<Double>] = []
            corners.reserveCapacity(points.count)
            for point in points {
                let p = SIMD3<Double>(turn * point)
                let away = 1 - p.z * near
                guard away >= Self.nearest else { return nil }
                let seen = SIMD2(p.x, p.y) / away
                box = max(box, SIMD3(abs(seen.x), abs(seen.y), abs(p.z)))
                corners.append(seen)
            }
            return (box, corners)
        }

        /// As near the eye as a flat layer may come (`SpaceContext.nearest`).
        static let nearest = 0.05
    }

    /// How it stands at `turn`, drawn `fit` pixels a unit: through a 3D
    /// frame's camera when `view` has one, else straight on, with its own
    /// perspective.
    func stance(_ turn: Turn3D, perspective: Double, view: ObjectView?, fit: Double, reach: Float = 0) -> Stance {
        let own = Self.matrix(turn)
        guard let view else {
            return Stance(turn: own, facing: own, upright: matrix_identity_float3x3, near: narrowing(perspective, reach: reach))
        }
        func column(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        let placed = simd_float3x3(column(view.u), column(view.v), column(view.w))
        let lean = simd_float3x3([1, 0, 0], [0, 1, 0], [Float(view.lean.x), Float(view.lean.y), 1])
        let whole = placed * own
        // Squashed flat, it has no way of facing left to keep.
        let facing = abs(whole.determinant) > 1e-6 ? whole.inverse.transpose : own
        return Stance(turn: lean * whole, facing: facing, upright: lean.transpose, near: view.near * fit)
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

/// How a part of an object looks: its colour and picture. How shiny or
/// rough it is is not kept, as nothing is reflected in it.
struct ObjectMaterial: Equatable {
    /// What the file calls it. Those of one name are one surface.
    var name = "No Material"
    /// Red, green and blue as light adds up (linear), and how solid it is.
    var color: SIMD4<Float>
    /// Its picture, by place in the file's list.
    var picture: Int?
    /// See-through where its opacity says; otherwise solid throughout.
    var blends = false
    /// Not drawn at all where its opacity is under this, as leaves are.
    var cutoff: Float = 0
    /// What the picture does past its edges, across and down.
    var edges: (across: Edge, down: Edge) = (.repeats, .repeats)

    enum Edge { case repeats, mirrors, holds }

    /// The name a file gives its `place`th material, on one line and short
    /// enough to show; numbered when it gives none.
    static func name(_ given: String?, place: Int) -> String {
        let words = (given ?? "").components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return words.isEmpty ? "Material \(place + 1)" : String(words.prefix(80))
    }

    /// Light grey, for what has no look of its own.
    static let plain = ObjectMaterial(color: SIMD4(0.827, 0.827, 0.827, 1))

    static func == (a: ObjectMaterial, b: ObjectMaterial) -> Bool {
        a.name == b.name && a.color == b.color && a.picture == b.picture && a.blends == b.blends && a.cutoff == b.cutoff && a.edges == b.edges
    }
}

/// Puts an object's pictures on the GPU.
enum ObjectPicture {
    /// The longest side a picture is kept at, by how many the object has: a
    /// file with a hundred of them would otherwise take gigabytes.
    static func longestSide(of count: Int) -> Int { count <= 4 ? 4096 : count <= 16 ? 2048 : 1024 }

    private static let queue = ObjectMesh.device?.makeCommandQueue()

    /// `image`, its longer side at most `most`, with its smaller copies, for
    /// parts seen small or slanting.
    /// Colour and opacity are kept apart, as the files have them.
    static func texture(_ image: CGImage, most: Int) -> MTLTexture? {
        let longest = max(image.width, image.height, 1), kept = min(longest, most)
        let width = max(image.width * kept / longest, 1), height = max(image.height * kept / longest, 1)
        guard let device = ObjectMesh.device,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: srgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var pixels = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
        vImageUnpremultiplyData_RGBA8888(&pixels, &pixels, vImage_Flags(kvImageNoFlags))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: true)
        d.usage = .shaderRead
        d.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        if texture.mipmapLevelCount > 1, let buffer = queue?.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        return texture
    }
}
