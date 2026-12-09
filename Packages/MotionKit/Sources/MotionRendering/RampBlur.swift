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
                image = image.clampedToExtent()
                    .applyingFilter("CIDisplacementDistortion", parameters: ["inputDisplacementImage": field,
                                                                             kCIInputScaleKey: texture.radius * scale * 2])
                    .cropped(to: extent)
            }
        }
        if let noise = work.noise {
            let cell = max(noise.size * scale, 1)
            let columns = min(max(Int((extent.width / cell).rounded(.up)), 1), 2048)
            let rows = min(max(Int((extent.height / cell).rounded(.up)), 1), 2048)
            let key = GrainKey(columns: columns, rows: rows, noise: noise)
            if grain?.key != key, let made = Self.grains(noise, columns: columns, rows: rows) { grain = (key, made) }
            if let grains = grain?.image {
                let over = CIImage(cgImage: grains, options: [.colorSpace: NSNull()]).samplingNearest()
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
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// One cell a grain: drawn or not by the density, in its colour.
    private static func grains(_ noise: NoiseEffect, columns: Int, rows: Int) -> CGImage? {
        func put(_ c: RGBA, _ alpha: Double, _ bytes: inout [UInt8], _ at: Int) {
            let a = min(max(alpha, 0), 1)
            bytes[at] = UInt8((min(max(c.r, 0), 1) * a * 255).rounded())
            bytes[at + 1] = UInt8((min(max(c.g, 0), 1) * a * 255).rounded())
            bytes[at + 2] = UInt8((min(max(c.b, 0), 1) * a * 255).rounded())
            bytes[at + 3] = UInt8((a * 255).rounded())
        }
        return picture(columns: columns, rows: rows) { random, bytes, at in
            let chance = random.next(), pick = random.next(), r = random.next(), g = random.next(), b = random.next()
            guard chance < noise.density else { return }
            switch noise.tone {
            case .mono: put(noise.color, noise.color.a, &bytes, at)
            case .duo: pick < 0.5 ? put(noise.color, noise.color.a, &bytes, at) : put(noise.second, noise.second.a, &bytes, at)
            case .multi: put(RGBA(r, g, b), noise.color.a, &bytes, at)
            }
        }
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
