import Foundation

/// Figma's Noise effect: grain drawn over all the layer draws, inside its
/// own outline.
public struct NoiseEffect: Codable, Sendable, Hashable {
    public enum Tone: String, Codable, Sendable, CaseIterable {
        /// One colour, two colours, or every colour.
        case mono, duo, multi
    }

    public var tone: Tone
    /// How wide a grain is, in pixels: grains are soft blobs, as Figma's.
    public var size: Double
    /// 0 to 1: how much is grained. All the way is half the layer.
    public var density: Double
    /// The grain's colour, its alpha the strength; a multicolour grain
    /// takes only the alpha.
    public var color: RGBA
    /// Two colours only: the other one.
    public var second: RGBA

    public init(tone: Tone = .mono, size: Double = 1, density: Double = 0.5, color: RGBA = RGBA(0, 0, 0, 0.25),
                second: RGBA = RGBA(1, 1, 1, 0.25)) {
        self.tone = tone
        self.size = size
        self.density = density
        self.color = color
        self.second = second
    }

    /// Kept to what can be drawn.
    public var held: NoiseEffect {
        var n = self
        n.size = size.isFinite ? min(max(size, 0.25), 64) : 1
        n.density = density.isFinite ? min(max(density, 0), 1) : 0.5
        return n
    }

    public var isVisible: Bool { density > 0 && (color.a > 0 || (tone == .duo && second.a > 0)) }
}

/// Figma's Texture effect: the layer's picture roughened, each part of it
/// pushed a little way by a noise.
public struct TextureEffect: Codable, Sendable, Hashable {
    /// The noise's grain in pixels: small is gritty, large is wavy.
    public var size: Double
    /// How far a part can be pushed, in pixels.
    public var radius: Double
    /// Figma's Clip to shape: the layer keeps its own outline, and only
    /// what is inside it is roughened. Off, the edges are pushed too.
    public var clips: Bool

    public init(size: Double = 4, radius: Double = 4, clips: Bool = true) {
        self.size = size
        self.radius = radius
        self.clips = clips
    }

    private enum CodingKeys: String, CodingKey { case size, radius, clips }

    /// Files from before `clips` roughened their edges.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = try c.decode(Double.self, forKey: .size)
        radius = try c.decode(Double.self, forKey: .radius)
        clips = try c.decodeIfPresent(Bool.self, forKey: .clips) ?? false
    }

    public var held: TextureEffect {
        TextureEffect(size: size.isFinite ? min(max(size, 0.5), 256) : 4, radius: radius.isFinite ? min(max(radius, 0), 200) : 4,
                      clips: clips)
    }

    public var isVisible: Bool { radius > 0 }
}
