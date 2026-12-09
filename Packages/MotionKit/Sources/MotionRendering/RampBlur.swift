import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import IOSurface
import MotionModel

/// A progressive layer blur: the layer's own picture blurred more and more
/// along its ramp. Core Animation's private `variableBlur` would do it in
/// the tree, but `CARenderer` ignores its mask picture (9 December 2026:
/// every export came out evenly blurred), so the layer is drawn by itself,
/// as a hatched one is, and Core Image blurs that picture.
final class RampBlurPass {
    /// Values as they are, with no colour conversion: the blur mixes the
    /// stored numbers, as Core Animation's own does.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                     .cacheIntermediates: false])

    private struct Key: Equatable {
        var generation: Int
        var width: Int
        var height: Int
        var start: Double
        var end: Double
        var from: CGPoint
        var to: CGPoint
    }

    private var last: Key?
    private var surfaces: [IOSurface] = []
    private var shown = 0

    /// `input` blurred from `start` at `from` to `end` at `to`: radii as
    /// Figma measures blur, in the picture's pixels, the points in pixels
    /// from its top-left. `generation` says when `input` was drawn afresh.
    func draw(_ input: IOSurface, generation: Int, start: Double, end: Double, from: CGPoint, to: CGPoint) -> IOSurface? {
        let key = Key(generation: generation, width: input.width, height: input.height, start: start, end: end, from: from, to: to)
        if key == last, surfaces.indices.contains(shown) { return surfaces[shown] }
        let most = max(start, end)
        guard most > 0 else { return input }
        let height = Double(input.height)
        let extent = CGRect(x: 0, y: 0, width: input.width, height: input.height)
        let image = CIImage(ioSurface: input)
        // Core Image's rows run upward. White is the whole radius.
        let mask = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: from.x, y: height - from.y),
            "inputPoint1": CIVector(x: to.x, y: height - to.y),
            "inputColor0": CIColor(red: start / most, green: start / most, blue: start / most, alpha: 1),
            "inputColor1": CIColor(red: end / most, green: end / most, blue: end / most, alpha: 1),
        ])?.outputImage?.cropped(to: extent)
        guard let mask else { return nil }
        let blurred = image.applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": mask, kCIInputRadiusKey: most / 2])
            .cropped(to: extent)
        guard let target = next(width: input.width, height: input.height) else { return nil }
        Self.context.render(blurred, to: surfaces[target], bounds: extent, colorSpace: nil)
        shown = target
        last = key
        return surfaces[target]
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
