import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import IOSurface
import MotionModel

/// What is worked into a layer's own picture: Figma's Texture and Noise,
/// and a progressive layer blur. Core Animation's private `variableBlur`
/// would do the blur in the tree, but `CARenderer` ignores its mask picture
/// (9 December 2026: every export came out evenly blurred), and it has
/// nothing for the other two, so the layer is drawn by itself, as a hatched
/// one is, and Core Image works on that picture.
final class RampBlurPass {
    /// Values as they are, with no colour conversion: the blur mixes the
    /// stored numbers, as Core Animation's own does.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                     .cacheIntermediates: false])

    /// A progressive blur in the picture's pixels: radii as Figma measures
    /// blur, the points from the picture's top-left.
    struct Ramp: Equatable {
        var start: Double
        var end: Double
        var from: CGPoint
        var to: CGPoint
    }

    struct Work: Equatable {
        var ramp: Ramp?
        var noise: NoiseEffect?
        var texture: TextureEffect?
        /// The picture's pixels a point of the layer.
        var pixelsPerPoint: Double
    }

    private struct Key: Equatable {
        var generation: Int
        var width: Int
        var height: Int
        var work: Work
    }

    private var last: Key?
    private var surfaces: [IOSurface] = []
    private var shown = 0
    private var grain: (key: GrainKey, image: CGImage)?
    private var push: (key: GrainKey, image: CGImage)?

    private struct GrainKey: Equatable {
        var columns: Int
        var rows: Int
        var noise: NoiseEffect?
        /// A grain's width in the picture's pixels.
        var cell: Double = 0
    }

    /// `input` with `work` done to it: roughened, then grained, then
    /// blurred. `generation` says when `input` was drawn afresh.
    func draw(_ input: IOSurface, generation: Int, work: Work) -> IOSurface? {
        let key = Key(generation: generation, width: input.width, height: input.height, work: work)
        if key == last, surfaces.indices.contains(shown) { return surfaces[shown] }
        let extent = CGRect(x: 0, y: 0, width: input.width, height: input.height)
        var image = CIImage(ioSurface: input)
        let scale = max(work.pixelsPerPoint, 0.01)

        if let texture = work.texture, texture.radius > 0 {
            // Each part pushed by a noise of its own: red across, green down.
            let cell = max(texture.size * scale, 1)
            let columns = min(max(Int((extent.width / cell).rounded(.up)) + 1, 2), 1024)
            let rows = min(max(Int((extent.height / cell).rounded(.up)) + 1, 2), 1024)
            let key = GrainKey(columns: columns, rows: rows, noise: nil)
            if push?.key != key, let made = Self.pushes(columns: columns, rows: rows) { push = (key, made) }
            if let map = push?.image {
                let field = CIImage(cgImage: map, options: [.colorSpace: NSNull()])
                    .transformed(by: CGAffineTransform(scaleX: extent.width / CGFloat(columns - 1), y: extent.height / CGFloat(rows - 1)))
                    .cropped(to: extent)
                let plain = image
                image = image.clampedToExtent()
                    .applyingFilter("CIDisplacementDistortion", parameters: ["inputDisplacementImage": field,
                                                                             kCIInputScaleKey: texture.radius * scale * 2])
                    .cropped(to: extent)
                if texture.clips {
                    // The layer's own outline: where the push brought in
                    // nothing the layer shows as it was, and nothing
                    // shows outside it.
                    image = image.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: plain])
                        .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: plain])
                        .cropped(to: extent)
                }
            }
        }
        if let noise = work.noise {
            // The grain is drawn at the picture's own size, up to a limit.
            let columns = min(max(Int(extent.width), 1), 2048)
            let rows = min(max(Int(extent.height), 1), 2048)
            // Figma's blobs are a little wider than its size says.
            let cell = max(noise.size * 1.25 * scale * Double(columns) / Double(extent.width), 1)
            let key = GrainKey(columns: columns, rows: rows, noise: noise, cell: cell)
            if grain?.key != key, let made = Self.grains(noise, columns: columns, rows: rows, cell: cell) { grain = (key, made) }
            if let grains = grain?.image {
                let over = CIImage(cgImage: grains, options: [.colorSpace: NSNull()])
                    .transformed(by: CGAffineTransform(scaleX: extent.width / CGFloat(columns), y: extent.height / CGFloat(rows)))
                    .cropped(to: extent)
                // Only where the layer draws.
                image = over.applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: image]).cropped(to: extent)
            }
        }
        if let ramp = work.ramp, max(ramp.start, ramp.end) > 0 {
            let most = max(ramp.start, ramp.end)
            // Core Image's rows run upward. White is the whole radius.
            let mask = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: ramp.from.x, y: extent.height - ramp.from.y),
                "inputPoint1": CIVector(x: ramp.to.x, y: extent.height - ramp.to.y),
                "inputColor0": CIColor(red: ramp.start / most, green: ramp.start / most, blue: ramp.start / most, alpha: 1),
                "inputColor1": CIColor(red: ramp.end / most, green: ramp.end / most, blue: ramp.end / most, alpha: 1),
            ])?.outputImage?.cropped(to: extent)
            if let mask {
                image = image.applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": mask, kCIInputRadiusKey: most / 2])
                    .cropped(to: extent)
            }
        }
        guard let target = next(width: input.width, height: input.height) else { return nil }
        Self.context.render(image, to: surfaces[target], bounds: extent, colorSpace: nil)
        shown = target
        last = key
        return surfaces[target]
    }

    /// The same numbers every time, so a grain stays where it is from
    /// frame to frame and from the canvas to an export.
    private struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
    }

    private static func picture(columns: Int, rows: Int, _ fill: (inout Random, inout [UInt8], Int) -> Void) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        var random = Random(state: 0x2545F4914F6CDD1D)
        for i in 0..<(columns * rows) { fill(&random, &bytes, i * 4) }
        return picture(columns: columns, rows: rows, bytes)
    }

    /// A number from 0 to 1 for a place on the grain's lattice: the same
    /// whatever size the picture is drawn at.
    private static func chance(_ i: Int, _ j: Int, _ salt: UInt64) -> Double {
        var z = UInt64(truncatingIfNeeded: i) &* 0x9E3779B97F4A7C15 ^ UInt64(truncatingIfNeeded: j) &* 0xC2B2AE3D27D4EB4F ^ salt
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    /// Figma's grain: soft blobs `cell` pixels wide, where a smooth noise
    /// falls under a level set so that half the density is covered.
    private static func grains(_ noise: NoiseEffect, columns: Int, rows: Int, cell: Double) -> CGImage? {
        let across = Int(Double(columns) / cell) + 2, down = Int(Double(rows) / cell) + 2
        var lattice = [Float](repeating: 0, count: across * down)
        for j in 0..<down { for i in 0..<across { lattice[j * across + i] = Float(chance(i, j, 1)) } }
        var field = [Float](repeating: 0, count: columns * rows)
        for y in 0..<rows {
            let v = (Double(y) + 0.5) / cell
            let j = min(Int(v), down - 2)
            var fy = Float(v - Double(j)); fy = fy * fy * (3 - 2 * fy)
            for x in 0..<columns {
                let u = (Double(x) + 0.5) / cell
                let i = min(Int(u), across - 2)
                var fx = Float(u - Double(i)); fx = fx * fx * (3 - 2 * fx)
                let a = lattice[j * across + i], b = lattice[j * across + i + 1]
                let c = lattice[(j + 1) * across + i], d = lattice[(j + 1) * across + i + 1]
                field[y * columns + x] = (a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy
            }
        }
        // The level that covers the wanted share, from a sample of the field.
        let step = max(field.count / 65_536, 1)
        let sample = stride(from: 0, to: field.count, by: step).map { field[$0] }.sorted()
        func level(_ share: Double) -> Float {
            sample[min(max(Int(share * Double(sample.count)), 0), sample.count - 1)]
        }
        let cover = min(max(noise.density, 0), 1) * 0.5
        let two = noise.tone == .duo
        let low = level(two ? cover / 2 : cover), high = level(1 - cover / 2)
        // A soft edge about a pixel wide.
        let soft = Float(min(max(1 / cell, 0.02), 0.25))
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        func put(_ c: RGBA, _ strength: Float, _ at: Int) {
            let a = min(max(c.a, 0), 1) * Double(strength)
            bytes[at] = UInt8((min(max(c.r, 0), 1) * a * 255).rounded())
            bytes[at + 1] = UInt8((min(max(c.g, 0), 1) * a * 255).rounded())
            bytes[at + 2] = UInt8((min(max(c.b, 0), 1) * a * 255).rounded())
            bytes[at + 3] = UInt8((a * 255).rounded())
        }
        guard cover > 0 else { return picture(columns: columns, rows: rows, bytes) }
        for y in 0..<rows {
            for x in 0..<columns {
                let value = field[y * columns + x], at = (y * columns + x) * 4
                let under = min(max((low - value) / soft + 0.5, 0), 1)
                if under > 0 {
                    if noise.tone == .multi {
                        let i = Int((Double(x) + 0.5) / cell + 0.5), j = Int((Double(y) + 0.5) / cell + 0.5)
                        put(RGBA(chance(i, j, 2), chance(i, j, 3), chance(i, j, 4), noise.color.a), under, at)
                    } else {
                        put(noise.color, under, at)
                    }
                } else if two {
                    let over = min(max((value - high) / soft + 0.5, 0), 1)
                    if over > 0 { put(noise.second, over, at) }
                }
            }
        }
        return picture(columns: columns, rows: rows, bytes)
    }

    private static func picture(columns: Int, rows: Int, _ bytes: [UInt8]) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// A push for each cell: red across and green down, grey for none.
    private static func pushes(columns: Int, rows: Int) -> CGImage? {
        picture(columns: columns, rows: rows) { random, bytes, at in
            bytes[at] = UInt8((random.next() * 255).rounded())
            bytes[at + 1] = UInt8((random.next() * 255).rounded())
            bytes[at + 2] = 128
            bytes[at + 3] = 255
        }
    }

    /// A picture to draw into that the screen is not holding.
    private func next(width: Int, height: Int) -> Int? {
        if surfaces.first.map({ $0.width != width || $0.height != height }) == true { surfaces = [] }
        if let free = surfaces.indices.first(where: { $0 != shown && !surfaces[$0].isInUse }) { return free }
        if surfaces.count < 4 {
            guard let made = GlassBehind.makeSurface(width: width, height: height)?.surface else { return nil }
            surfaces.append(made)
            return surfaces.count - 1
        }
        return (shown + 1) % surfaces.count
    }
}
