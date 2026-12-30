import Foundation
import simd

/// The movement stored in an object's file: its parts that move, turn or
/// scale, and what each does over time. A part is a node of the file with
/// something animated on it, taking along all that hangs from it.
struct ObjectMotion {
    /// What one of a node's three values does over time.
    struct Channel {
        enum Between { case steps, linear, curves }

        let between: Between
        let times: [Float]
        /// One for each time; for curves three, the value between the slopes
        /// into it and out of it.
        let values: [SIMD4<Float>]

        /// Nil unless there is a value for every time, all of them numbers
        /// and the times in order.
        init?(_ between: Between, times: [Float], values: [SIMD4<Float>]) {
            guard let first = times.first, first >= 0, values.count == times.count * (between == .curves ? 3 : 1),
                  times.allSatisfy(\.isFinite), zip(times, times.dropFirst()).allSatisfy({ $0 <= $1 }),
                  values.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }) else { return nil }
            (self.between, self.times, self.values) = (between, times, values)
        }

        /// Whether it ever changes.
        var moves: Bool {
            guard between == .curves else { return values.contains { $0 != values[0] } }
            // One that ends where it began can still go out and back between.
            return times.count > 1 && values.indices.contains { $0 % 3 == 1 ? values[$0] != values[1] : values[$0] != .zero }
        }

        /// Its value at `time`, held before the first and after the last.
        /// Turns go the short way round, as the format has it.
        func value(at time: Float, turns: Bool) -> SIMD4<Float> {
            func key(_ i: Int) -> SIMD4<Float> { values[between == .curves ? i * 3 + 1 : i] }
            guard time > times[0] else { return key(0) }
            guard time < times[times.count - 1] else { return key(times.count - 1) }
            // The last key at or before it.
            var low = 0, high = times.count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if times[middle] <= time { low = middle } else { high = middle }
            }
            let span = times[high] - times[low]
            guard span > 0, between != .steps else { return key(low) }
            let t = (time - times[low]) / span, a = key(low), b = key(high)
            if between == .curves {
                let t2 = t * t, t3 = t2 * t
                let out = values[low * 3 + 2] * span, into = values[high * 3] * span
                return a * (2 * t3 - 3 * t2 + 1) + out * (t3 - 2 * t2 + t) + b * (3 * t2 - 2 * t3) + into * (t3 - t2)
            }
            guard turns else { return a + (b - a) * t }
            return simd_slerp(Self.turn(a), Self.turn(b), t).vector
        }

        static func turn(_ v: SIMD4<Float>) -> simd_quatf {
            let l = simd_length(v)
            return l > 1e-12 ? simd_quatf(vector: v / l) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
    }

    /// Where a node is in the one it hangs from.
    struct Place {
        var move = SIMD3<Float>(0, 0, 0)
        var turn = SIMD4<Float>(0, 0, 0, 1)
        var scale = SIMD3<Float>(1, 1, 1)

        var matrix: simd_float4x4 {
            var m = simd_float4x4(ObjectMotion.Channel.turn(turn)) * simd_float4x4(diagonal: SIMD4(scale, 1))
            m.columns.3 = SIMD4(move, 1)
            return m
        }
    }

    /// A node that moves.
    struct Part {
        /// The moving part it hangs from, always an earlier one, and where
        /// what is between the two, which is still, puts it.
        var parent: Int?
        var outer = matrix_identity_float4x4
        /// Where it is but for what its channels say.
        var place: Place
        var move: Channel?
        var turn: Channel?
        var scale: Channel?

        var channels: [Channel] { [move, turn, scale].compactMap { $0 } }

        func matrix(at time: Float) -> simd_float4x4 {
            var now = place
            if let v = move?.value(at: time, turns: false) { now.move = SIMD3(v.x, v.y, v.z) }
            if let v = turn?.value(at: time, turns: true) { now.turn = v }
            if let v = scale?.value(at: time, turns: false) { now.scale = SIMD3(v.x, v.y, v.z) }
            return outer * now.matrix
        }
    }

    /// The most parts that move on their own, each a drawing of its own.
    static let mostParts = 2_000
    /// The most values read for them all.
    static let mostValues = 4_000_000
    /// The longest one played, in seconds.
    static let longest = 3_600.0

    let parts: [Part]
    /// When in the file's own time it begins. Blender counts from its first
    /// frame, so a file of its starts a frame late.
    private let first: Float
    /// How long it goes on, in seconds; 0 when nothing in it changes.
    let length: Double

    /// `drawn` are the parts with triangles on them: what moves nothing that
    /// is drawn (a camera, a light, bones) neither starts it nor makes it
    /// longer.
    init(parts: [Part], drawn: Set<Int>) {
        self.parts = parts
        var used = drawn
        for i in parts.indices.reversed() where used.contains(i) { if let p = parts[i].parent { used.insert(p) } }
        let moving = used.flatMap { parts[$0].channels }.filter(\.moves)
        let from = moving.compactMap(\.times.first).min() ?? 0, to = moving.compactMap(\.times.last).max() ?? 0
        let length = Double(to - from)
        first = from
        self.length = length > 0 && length <= Self.longest ? length : 0
    }

    /// Where each part is `time` seconds in, in the object's own space.
    func places(at time: Double) -> [simd_float4x4] {
        let t = first + Float(time.isFinite ? min(max(time, 0), length) : 0)
        var made: [simd_float4x4] = []
        made.reserveCapacity(parts.count)
        for part in parts {
            let own = part.matrix(at: t)
            made.append(part.parent.map { made[$0] * own } ?? own)
        }
        return made
    }
}
