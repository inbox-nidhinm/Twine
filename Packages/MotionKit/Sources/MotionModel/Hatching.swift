import Foundation

/// The Charcoal Hatching shader effect, the same as the one of that name in
/// the Trupeer Figma library (shader 47462791, 30 October 2026): the layer
/// drawn again as charcoal lines on warm paper. Lines thicken where the
/// layer is dark, a second set crosses them in the shadows, and they wobble
/// and break on the paper's tooth. Every setting is Figma's, under Figma's
/// name, in Figma's order and range.
///
/// The lines are a fixed size: their gap is in the layer's own pixels, so
/// a small picture and a large one show the same lines, and the paper's
/// grain and the lines' rough edges keep to the gap. This is where Twine
/// differs from Figma, whose Lines across counts lines over the layer's
/// width (3 December 2026, the user's choice: their Figma layers looked
/// the same at any size only because Figma's floor of 2.5 pixels between
/// lines held them, which stops working on wide pictures; a layer 786
/// wide with a gap of 2.5 draws exactly as Figma's does). The softening
/// and local contrast are measured on the layer as if it were 1,400 wide,
/// as Figma's are, since they act on the picture. A layer moved, turned or
/// scaled shows the same hatching.
public struct Hatching: AnimatableValue {
    /// The gap from one line to the next, in the layer's own pixels; 2.5
    /// is Figma's closest.
    public var gap: Double
    /// How thick every line is drawn (Line weight).
    public var weight: Double
    /// Degrees: the first lines' direction (Angle).
    public var angle: Double
    /// 0 to 1: how dark a place must be before the second lines cross it
    /// (Cross-hatch from); 1 is never.
    public var crossFrom: Double
    /// Degrees: the second lines' direction (Cross angle).
    public var crossAngle: Double
    /// How wide the darkest line grows, as a share of the gap (Darkest line).
    public var darkest: Double
    /// How far lines wander off straight (Wobble).
    public var wobble: Double
    /// How ragged the lines' edges are (Rough edges).
    public var rough: Double
    /// How much the paper's grain breaks the lines (Paper tooth).
    public var tooth: Double
    /// Soft charcoal tone in the shadows, between the lines (Charcoal dust).
    public var haze: Double
    /// How far the picture is softened before it is hatched, as a share of
    /// the width (Soft focus).
    public var soft: Double
    public var contrast: Double
    public var brightness: Double
    /// How strongly detail is drawn out against its surroundings (Local
    /// contrast), so a backlit face keeps its features.
    public var local: Double
    /// 0 to 1: a downward smear in streaky columns (Drag).
    public var drag: Double
    public var paper: RGBA
    public var ink: RGBA
    /// Light lines on dark paper (Chalk on ink).
    public var invert: Bool
    /// 0 to 1: how much of the hatching shows over the layer (Amount).
    public var amount: Double

    /// Figma's own starting values, and lines 2.5 pixels apart.
    public init(gap: Double = 2.5, weight: Double = 1, angle: Double = 58, crossFrom: Double = 0.62,
                crossAngle: Double = -32, darkest: Double = 0.68, wobble: Double = 0.6, rough: Double = 0.7,
                tooth: Double = 0.5, haze: Double = 0.08, soft: Double = 0.009, contrast: Double = 1.3,
                brightness: Double = 0, local: Double = 0.8, drag: Double = 0,
                paper: RGBA = RGBA(0.914, 0.875, 0.816), ink: RGBA = RGBA(0.114, 0.106, 0.094),
                invert: Bool = false, amount: Double = 1) {
        self.gap = gap
        self.weight = weight
        self.angle = angle
        self.crossFrom = crossFrom
        self.crossAngle = crossAngle
        self.darkest = darkest
        self.wobble = wobble
        self.rough = rough
        self.tooth = tooth
        self.haze = haze
        self.soft = soft
        self.contrast = contrast
        self.brightness = brightness
        self.local = local
        self.drag = drag
        self.paper = paper
        self.ink = ink
        self.invert = invert
        self.amount = amount
    }

    /// One number setting: where it is kept, and Figma's range and step.
    public struct Setting: Sendable {
        public let key: WritableKeyPath<Hatching, Double> & Sendable
        public let name: String
        public let range: ClosedRange<Double>
        public let step: Double
        /// Degrees, shown with a degree sign.
        public let isAngle: Bool

        init(_ key: WritableKeyPath<Hatching, Double> & Sendable, _ name: String, _ range: ClosedRange<Double>, _ step: Double,
             isAngle: Bool = false) {
            self.key = key
            self.name = name
            self.range = range
            self.step = step
            self.isAngle = isAngle
        }
    }

    /// Every number setting, in Figma's order, with its range.
    public static let settings: [Setting] = [
        Setting(\.gap, "Line gap", 2.5...40, 0.1),
        Setting(\.weight, "Line weight", 0.25...3, 0.01),
        Setting(\.angle, "Angle", -90...90, 1, isAngle: true),
        Setting(\.crossFrom, "Cross-hatch from", 0...1, 0.01),
        Setting(\.crossAngle, "Cross angle", -90...90, 1, isAngle: true),
        Setting(\.darkest, "Darkest line", 0.3...1, 0.01),
        Setting(\.wobble, "Wobble", 0...2, 0.01),
        Setting(\.rough, "Rough edges", 0...2, 0.01),
        Setting(\.tooth, "Paper tooth", 0...1, 0.01),
        Setting(\.haze, "Charcoal dust", 0...0.5, 0.01),
        Setting(\.soft, "Soft focus", 0...0.04, 0.001),
        Setting(\.contrast, "Contrast", 0.4...3, 0.01),
        Setting(\.brightness, "Brightness", -0.6...0.6, 0.01),
        Setting(\.local, "Local contrast", 0...2, 0.01),
        Setting(\.drag, "Drag", 0...1, 0.01),
        Setting(\.amount, "Amount", 0...1, 0.01),
    ]

    /// Whether it changes anything drawn.
    public var isVisible: Bool { amount > 0 }

    /// Every setting held to Figma's range, and colours to 0 to 1.
    public var held: Hatching {
        var h = self
        let start = Hatching()
        for s in Self.settings {
            let v = h[keyPath: s.key]
            h[keyPath: s.key] = v.isFinite ? min(max(v, s.range.lowerBound), s.range.upperBound) : start[keyPath: s.key]
        }
        func color(_ c: RGBA) -> RGBA {
            func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
            return RGBA(unit(c.r), unit(c.g), unit(c.b), unit(c.a))
        }
        h.paper = color(paper)
        h.ink = color(ink)
        return h
    }

    private enum CodingKeys: String, CodingKey {
        case gap, weight, angle, crossFrom, crossAngle, darkest, wobble, rough, tooth, haze, soft, contrast,
             brightness, local, drag, paper, ink, invert, amount
    }

    /// A setting a file leaves out takes Figma's starting value, so a file
    /// written by hand, or by a later Twine with a setting more, still opens.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Hatching()
        func n(_ key: CodingKeys, _ fallback: Double) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? fallback }
        self.init(gap: try n(.gap, d.gap), weight: try n(.weight, d.weight), angle: try n(.angle, d.angle),
                  crossFrom: try n(.crossFrom, d.crossFrom), crossAngle: try n(.crossAngle, d.crossAngle),
                  darkest: try n(.darkest, d.darkest), wobble: try n(.wobble, d.wobble), rough: try n(.rough, d.rough),
                  tooth: try n(.tooth, d.tooth), haze: try n(.haze, d.haze), soft: try n(.soft, d.soft),
                  contrast: try n(.contrast, d.contrast), brightness: try n(.brightness, d.brightness),
                  local: try n(.local, d.local), drag: try n(.drag, d.drag),
                  paper: try c.decodeIfPresent(RGBA.self, forKey: .paper) ?? d.paper,
                  ink: try c.decodeIfPresent(RGBA.self, forKey: .ink) ?? d.ink,
                  invert: try c.decodeIfPresent(Bool.self, forKey: .invert) ?? d.invert,
                  amount: try n(.amount, d.amount))
    }
}
