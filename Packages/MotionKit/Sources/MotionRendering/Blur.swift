import Foundation
import QuartzCore
import CoreImage
import MotionModel

/// Gaussian blur for layers and for what is behind them.
///
/// Core Image's `CIGaussianBlur`, the public way to blur a layer, draws its
/// result shifted: about 9 px left and down at a radius of 12, more as the
/// radius grows, both on screen and off. And a layer's `backgroundFilters`
/// only see what is behind it when the layer is a direct child of what it
/// covers, which no layer here is, since every layer sits in a container.
///
/// So this uses the two pieces macOS builds its own translucent windows
/// from: Core Animation's `gaussianBlur` filter, which lands exactly where it
/// should, and `CABackdropLayer`, which blurs whatever is behind it however
/// deeply it is nested. Neither is in the public headers. Both are looked up
/// by name, and if either is ever missing, layer blur falls back to Core
/// Image and background blur is left out, rather than anything failing.
/// Core Animation's private `CAFilter` of one type, or nil when the system
/// has no such class or no way to make one: checked first, so a macOS that
/// dropped the method would fall back rather than crash on the call.
enum PrivateFilter {
    static func make(_ type: String) -> NSObject? {
        let selector = NSSelectorFromString("filterWithType:")
        guard let kind = NSClassFromString("CAFilter") as? NSObject.Type, kind.responds(to: selector) else { return nil }
        return kind.perform(selector, with: type)?.takeUnretainedValue() as? NSObject
    }
}

enum Blur {
    /// A filter for a layer's `filters`, blurring by `amount` as Figma
    /// measures it: twice the Gaussian's standard deviation.
    static func filter(amount: Double) -> Any {
        let sigma = max(amount, 0) / 2
        if let made = PrivateFilter.make("gaussianBlur") {
            made.setValue(sigma, forKey: "inputRadius")
            // Not `inputNormalizeEdges`: set, it stops the filter drawing
            // anything at all in CARenderer.
            return made
        }
        return CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma]) as Any
    }

    /// The steps a progressive background blur is drawn in: each a blur of
    /// its own over the last, fading in along the ramp.
    static let bands = 6

    /// The radius of each band from the ramp's start to its end.
    static func bandRadii(start: Double, end: Double) -> [Double] {
        (0..<bands).map { max(start + (end - start) * Double($0) / Double(bands - 1), 0) }
    }

    /// A layer that shows whatever is drawn behind it, run through its own
    /// `filters`. Nil if the system does not have one.
    static func makeBackdrop() -> CALayer? {
        guard let type = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              NSClassFromString("CAFilter") != nil else { return nil }
        return type.init()
    }
}

/// Blend modes Core Animation has but does not publish.
enum Compositing {
    /// For a layer's `compositingFilter`: adds what it draws to what is
    /// underneath (Linear Dodge), so copies each drawn at a share of their
    /// strength sum to their average, as motion blur needs. Nil if the
    /// system does not have it, in which case motion blur is left out.
    static func add() -> Any? { plus }

    nonisolated(unsafe) private static let plus: Any? = PrivateFilter.make("plusL")
}

/// A Colour Roll's colour on a letter: Core Animation's private
/// `colorMatrix` filter, mixing every colour towards the roll's by its
/// strength and leaving coverage alone. Laying a solid over the glyphs
/// instead counted each soft edge twice, so a pale letter had a dark rim.
enum TextTint {
    /// Core Animation's `CAColorMatrix`: four rows of five, each a colour
    /// (or alpha) as red, green, blue and alpha times the row, plus the last.
    private struct ColorMatrix {
        var m: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float,
                Float, Float, Float, Float, Float, Float, Float, Float, Float, Float)
    }

    static func filter(_ tint: RGBA) -> Any {
        let k = Float(min(max(tint.a, 0), 1)), keep = 1 - k
        let r = Float(tint.r) * k, g = Float(tint.g) * k, b = Float(tint.b) * k
        // Colours are premultiplied, so the roll's colour comes in by alpha.
        var matrix = ColorMatrix(m: (keep, 0, 0, r, 0,
                                     0, keep, 0, g, 0,
                                     0, 0, keep, b, 0,
                                     0, 0, 0, 1, 0))
        if let made = PrivateFilter.make("colorMatrix") {
            made.setValue(NSValue(bytes: &matrix, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
            return made
        }
        // Core Image's works on colours with coverage taken out.
        return CIFilter(name: "CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(keep), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(keep), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(keep), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: CGFloat(r), y: CGFloat(g), z: CGFloat(b), w: 0),
        ]) as Any
    }
}
