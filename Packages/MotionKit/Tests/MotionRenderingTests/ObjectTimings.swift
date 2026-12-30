import Foundation
import Testing
import MotionModel
import simd
import MotionEvaluation
@testable import MotionRendering

/// How long a 3D object takes to draw by how many triangles it has, which
/// is what `ObjectMesh.mostTriangles` was set by. Run with TWINE_BENCH=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TWINE_BENCH"] != nil)) struct ObjectTimings {
    /// A ball with a bumpy surface.
    static func ball(rings: Int) throws -> ObjectMesh {
        var places: [SIMD3<Float>] = [], indices: [UInt32] = []
        let around = rings * 2
        for r in 0...rings {
            for a in 0...around {
                let u = Float(r) / Float(rings) * .pi, v = Float(a) / Float(around) * 2 * .pi
                let d = 1 + 0.1 * sin(u * 20) * sin(v * 20)
                places.append(SIMD3(sin(u) * cos(v), cos(u), sin(u) * sin(v)) * d)
            }
        }
        for r in 0..<rings {
            for a in 0..<around {
                let i = UInt32(r * (around + 1) + a), below = i + UInt32(around + 1)
                indices += [i, below, i + 1, i + 1, below, below + 1]
            }
        }
        return try ObjectMesh(places: places, normals: [], indices: indices)
    }

    @Test func drawingByTriangles() throws {
        for rings in [50, 160, 350, 500, 700] {
            let mesh = try Self.ball(rings: rings)
            for (name, box, kind, part) in [("1080p", 1080.0, ObjectPass.Kind.seen, ObjectPass.Part?.none), ("4K", 2160.0, .seen, nil), ("1080p shading", 1080.0, .shading, nil),
                                            ("4K shading", 2160.0, .shading, nil), ("1080p one surface", 1080.0, .solid, ObjectPass.Part(name: mesh.surfaces[0])),
                                            ("4K one surface", 2160.0, .solid, ObjectPass.Part(name: mesh.surfaces[0]))] {
                let pass = ObjectPass()
                var times: [Double] = []
                var shown: ObjectPass.Picture?
                for i in 0..<60 {
                    let start = CFAbsoluteTimeGetCurrent()
                    shown = pass.picture(mesh, as: ResolvedObject(ModelContent(mediaID: UUID(), turn: Turn3D(x: 20, y: Double(i) * 3), perspective: 0.3)), box: Size2(box, box), pixels: 1, kind: kind, part: part)
                    times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                }
                #expect(shown != nil)
                times.sort()
                print("OBJECT \(mesh.triangles) triangles, \(name): median \(String(format: "%.2f", times[30])) ms, 95th \(String(format: "%.2f", times[57])) ms")
            }
        }
    }

    /// Boxes of 12 triangles, each going its own way.
    @Test func movingByParts() throws {
        for count in [2, 100, 1000, 2000] {
            var places: [SIMD3<Float>] = [], indices: [UInt32] = [], parts: [ObjectMotion.Part] = []
            let faces: [UInt32] = [0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5]
            let across = Int(Double(count).squareRoot().rounded(.up))
            for i in 0..<count {
                let base = UInt32(places.count)
                places += (0..<8).map { SIMD3(Float($0 & 1), Float($0 >> 1 & 1), Float($0 >> 2)) * 0.6 - 0.3 }
                indices += faces.map { base + $0 }
                let at = SIMD4(Float(i % across), Float(i / across), 0, 0)
                parts.append(ObjectMotion.Part(place: .init(), move: .init(.linear, times: [0, 2], values: [at, at + SIMD4(0, 0, Float(i % 5), 0)]),
                                               turn: .init(.linear, times: [0, 2], values: [SIMD4(0, 0, 0, 1), SIMD4(0, 1, 0, 0)])))
            }
            let mesh = try ObjectMesh(places: places, normals: [], indices: indices, parts: Array(repeating: (-1, 36), count: count),
                                      movers: Array(0..<count), motion: ObjectMotion(parts: parts, drawn: Set(0..<count)))
            let pass = ObjectPass()
            var times: [Double] = []
            for i in 0..<60 {
                var object = ResolvedObject(ModelContent(mediaID: UUID(), turn: Turn3D(x: 20, y: 30), perspective: 0.3))
                object.time = Double(i) / 30
                let start = CFAbsoluteTimeGetCurrent()
                #expect(pass.picture(mesh, as: object, box: Size2(1080, 1080), pixels: 1) != nil)
                times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            }
            times.sort()
            print("OBJECT \(count) moving parts, 1080p: median \(String(format: "%.2f", times[30])) ms, 95th \(String(format: "%.2f", times[57])) ms")
        }
    }

    /// A turn blurring as fast as it can: every sample drawn.
    @Test func blurredByTriangles() throws {
        for rings in [50, 160, 500, 700] {
            let mesh = try Self.ball(rings: rings)
            for (name, box, count) in [("1080p, 8 turns", 1080.0, 8), ("1080p, 16 turns", 1080.0, 16), ("4K, 16 turns", 2160.0, 16)] {
                let pass = ObjectPass()
                var times: [Double] = []
                for i in 0..<30 {
                    var object = ResolvedObject(ModelContent(mediaID: UUID(), turn: Turn3D(x: 20, y: Double(i) * 3), perspective: 0.3))
                    object.shutter = (0..<count).map { Turn3D(x: 20, y: Double(i) * 3 + Double($0) * 0.4) }
                    #expect(ObjectPass.turns(of: mesh, as: object, pose: mesh.pose(at: 0), box: Size2(box, box), pixels: 1).count == count)
                    let start = CFAbsoluteTimeGetCurrent()
                    #expect(pass.picture(mesh, as: object, box: Size2(box, box), pixels: 1) != nil)
                    times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                }
                times.sort()
                print("OBJECT \(mesh.triangles) triangles, \(name): median \(String(format: "%.2f", times[15])) ms, 95th \(String(format: "%.2f", times[28])) ms")
            }
        }
    }
}
