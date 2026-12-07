import Foundation

/// After Effects' Posterize Time, as an effect on one layer: the layer, and
/// everything inside it, moves at its own lower frame rate, holding each
/// pose until the next step. Every layer without it stays smooth.
///
/// Steps are counted from the start of the composition, so layers at the
/// same rate step together. A rate that does not divide the composition's
/// evenly holds poses for uneven counts of frames, which the inspector
/// offers only by typing (7 December 2026, the user's choices).
public struct PosterizeTime: Codable, Sendable, Equatable {
    /// Frames a second the layer moves at.
    public var rate: Double

    public static let rates: ClosedRange<Double> = 1...120

    public init(rate: Double = 12) {
        self.rate = rate
    }

    /// The rate within `rates`, and 12 for one that is not a number.
    public var held: PosterizeTime {
        PosterizeTime(rate: rate.isFinite ? min(max(rate, Self.rates.lowerBound), Self.rates.upperBound) : 12)
    }

    /// How long each pose is held, in seconds.
    public var step: Double { 1 / held.rate }

    /// The start of the step `time` falls in. A time a hair short of a step,
    /// as a frame's time worked out in doubles can be, counts as on it.
    public func stepped(_ time: Double) -> Double {
        let rate = held.rate
        return (time * rate + 1e-7).rounded(.down) / rate
    }

    /// The rates that hold every pose for the same number of the
    /// composition's frames (on twos, threes and so on), fastest first: at
    /// 60 fps 30, 20, 15, 12, 10, 7.5, 6 and 5. Halves count, as 12.5 is
    /// 25 fps on twos; a fractional rate (29.97) keeps its own fractions.
    public static func evenRates(for composition: FrameRate) -> [Double] {
        let fps = composition.perSecond
        let fractional = composition.seconds != 1
        return [2, 3, 4, 5, 6, 8, 10, 12].compactMap { (n: Double) -> Double? in
            let rate = fps / n
            guard rates.contains(rate), rate >= 2 else { return nil }
            let halves = rate * 2
            return fractional || abs(halves - halves.rounded()) < 1e-9 ? rate : nil
        }
    }

    /// What a new one starts at: the even rate nearest 12, or 12.
    public static func standard(for composition: FrameRate) -> PosterizeTime {
        PosterizeTime(rate: evenRates(for: composition).min { abs($0 - 12) < abs($1 - 12) } ?? 12)
    }

    /// The rate as the inspector writes it: 12, 7.5, 11.988.
    public static func label(_ rate: Double) -> String {
        var text = String(format: "%.3f", rate)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private enum CodingKeys: String, CodingKey { case rate }

    /// A file that leaves the rate out takes 12.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rate: try c.decodeIfPresent(Double.self, forKey: .rate) ?? 12)
    }
}

extension Layer {
    /// The layer's first Posterize Time switched on, if any.
    public var posterizeTime: PosterizeTime? {
        for effect in effects where effect.isEnabled {
            if case .posterizeTime(let p) = effect.kind { return p.held }
        }
        return nil
    }
}
