import Foundation

/// A picture fill's colour adjustments, as Figma's image settings: each
/// from -1 to 1 (Figma shows -100 to 100), 0 leaving the picture as it is
/// (9 December 2026). The picture is adjusted once when a setting changes
/// and kept, so a frame costs what it did.
public struct ImageAdjust: Codable, Sendable, Hashable {
    public var exposure = 0.0
    public var contrast = 0.0
    public var saturation = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var highlights = 0.0
    public var shadows = 0.0

    public init() {}

    public struct Setting: Sendable {
        public let name: String
        public let key: WritableKeyPath<ImageAdjust, Double> & Sendable
    }

    /// In Figma's order.
    public static let settings: [Setting] = [
        Setting(name: "Exposure", key: \.exposure), Setting(name: "Contrast", key: \.contrast),
        Setting(name: "Saturation", key: \.saturation), Setting(name: "Temperature", key: \.temperature),
        Setting(name: "Tint", key: \.tint), Setting(name: "Highlights", key: \.highlights),
        Setting(name: "Shadows", key: \.shadows),
    ]

    public var isNone: Bool { self == ImageAdjust() }

    /// Every setting within -1 to 1, anything that is not a number as 0.
    public var held: ImageAdjust {
        var out = self
        for s in Self.settings {
            let v = out[keyPath: s.key]
            out[keyPath: s.key] = v.isFinite ? min(max(v, -1), 1) : 0
        }
        return out
    }

    private enum CodingKeys: String, CodingKey {
        case exposure, contrast, saturation, temperature, tint, highlights, shadows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if exposure != 0 { try c.encode(exposure, forKey: .exposure) }
        if contrast != 0 { try c.encode(contrast, forKey: .contrast) }
        if saturation != 0 { try c.encode(saturation, forKey: .saturation) }
        if temperature != 0 { try c.encode(temperature, forKey: .temperature) }
        if tint != 0 { try c.encode(tint, forKey: .tint) }
        if highlights != 0 { try c.encode(highlights, forKey: .highlights) }
        if shadows != 0 { try c.encode(shadows, forKey: .shadows) }
    }
}
