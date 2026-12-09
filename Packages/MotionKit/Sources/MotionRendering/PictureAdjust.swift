import CoreGraphics
import CoreImage
import Foundation
import Synchronization
import MotionModel

/// A picture with its fill's colour adjustments worked in, made once for
/// each picture and set of adjustments and kept, so drawing an adjusted
/// picture costs what drawing any picture does.
enum PictureAdjust {
    private struct Key: Hashable {
        var picture: ObjectIdentifier
        var adjust: ImageAdjust
    }

    private struct Kept {
        /// The picture it was made from, held so its identity stays its own.
        var source: CGImage
        var made: CGImage
        var used: UInt64
    }

    private struct Store: @unchecked Sendable {
        var kept: [Key: Kept] = [:]
        var clock: UInt64 = 0
    }

    /// The adjusted pictures kept at once: a slider being dragged makes
    /// one a step, and only what is showing needs keeping.
    private static let most = 12
    private static let store = Mutex(Store())
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func image(_ source: CGImage, _ adjust: ImageAdjust) -> CGImage {
        let adjust = adjust.held
        if adjust.isNone { return source }
        let key = Key(picture: ObjectIdentifier(source), adjust: adjust)
        if let found = store.withLock({ s -> CGImage? in
            s.clock += 1
            guard s.kept[key] != nil else { return nil }
            s.kept[key]?.used = s.clock
            return s.kept[key]?.made
        }) { return found }
        guard let made = draw(source, adjust) else { return source }
        store.withLock { s in
            s.kept[key] = Kept(source: source, made: made, used: s.clock)
            while s.kept.count > most, let oldest = s.kept.min(by: { $0.value.used < $1.value.used }) {
                s.kept[oldest.key] = nil
            }
        }
        return made
    }

    /// Figma's seven settings on Core Image's filters. The strengths are
    /// ours, chosen to sit close to Figma's by eye; saturation at its least
    /// is grey, as Figma's is.
    private static func draw(_ source: CGImage, _ a: ImageAdjust) -> CGImage? {
        var image = CIImage(cgImage: source)
        let extent = image.extent
        if a.exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure * 1.5])
        }
        if a.temperature != 0 || a.tint != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + a.temperature * 3000, y: a.tint * 100),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if a.highlights != 0 || a.shadows != 0 {
            let reach = 0.18
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + a.shadows * reach),
                "inputPoint2": CIVector(x: 0.5, y: 0.5),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + a.highlights * reach),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
        }
        if a.contrast != 0 || a.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + a.contrast * 0.5,
                kCIInputSaturationKey: 1 + a.saturation,
            ])
        }
        let space = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: space)
    }
}
