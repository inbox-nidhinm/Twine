import Foundation

/// The rules for a text's OpenType features (`TextContent.features`):
/// which a font uses on its own, which exclude each other, and what a file
/// may hold. Which features a font has is Core Text's to say
/// (`FontFeatures` in MotionEvaluation).
public enum TextFeatures {
    /// Features a font uses unless they are turned off: common ligatures,
    /// contextual alternates and kerning. Every other feature is off until
    /// it is turned on.
    public static let onByDefault: Set<String> = ["liga", "calt", "clig", "kern"]

    /// Features of which only one can be on, as they choose between the
    /// same glyphs: turning one on turns the others off.
    public static let exclusive: [Set<String>] = [
        ["lnum", "onum"],
        ["pnum", "tnum"],
        ["sups", "subs", "sinf", "ordn", "numr", "dnom"],
        ["frac", "afrc"],
        ["smcp", "pcap", "unic"],
        ["c2sc", "c2pc"],
    ]

    /// The most a text holds; a file with more keeps the first, by tag.
    public static let limit = 128
    /// A feature's value: 0 off, 1 on, more for a numbered alternate.
    public static let values: ClosedRange<Int> = 0...99

    /// Whether `tag` can be an OpenType feature tag: four letters, digits
    /// or spaces.
    public static func isTag(_ tag: String) -> Bool {
        tag.utf8.count == 4 && tag.unicodeScalars.allSatisfy { $0.isASCII && ($0 == " " || $0.properties.isAlphabetic || ("0"..."9").contains($0)) }
    }

    /// The value `tag` has when it is not set.
    public static func standard(_ tag: String) -> Int { onByDefault.contains(tag) ? 1 : 0 }

    /// Whether a file's features need nothing taken out.
    public static func isHeld(_ features: [String: Int]) -> Bool {
        !features.isEmpty && features.count <= limit && features.allSatisfy { isTag($0.key) && values.contains($0.value) }
    }

    /// `features` with `tag` set to `value` and the features it excludes
    /// turned off. A value the font gives on its own is not kept.
    public static func setting(_ tag: String, _ value: Int, in features: [String: Int]) -> [String: Int] {
        guard isTag(tag) else { return features }
        var set = features
        if value != 0, let group = exclusive.first(where: { $0.contains(tag) }) {
            for other in group where other != tag { set[other] = nil }
        }
        let held = min(max(value, values.lowerBound), values.upperBound)
        set[tag] = held == standard(tag) ? nil : held
        return set
    }

    /// Features a file may hold: real tags, values in range, at most `limit`.
    public static func held(_ features: [String: Int]?) -> [String: Int]? {
        guard let features else { return nil }
        let kept = features.filter { isTag($0.key) }.sorted { $0.key < $1.key }.prefix(limit)
            .map { ($0.key, min(max($0.value, values.lowerBound), values.upperBound)) }
        return kept.isEmpty ? nil : Dictionary(uniqueKeysWithValues: kept)
    }
}

extension TextContent {
    /// The value `tag` has on this text: as set, or the font's own.
    public func feature(_ tag: String) -> Int {
        features?[tag] ?? TextFeatures.standard(tag)
    }

    /// Sets `tag` to `value`, turning off the features it excludes. A value
    /// the font gives on its own is not kept, so a text with nothing changed
    /// holds no list.
    public mutating func setFeature(_ tag: String, _ value: Int) {
        let set = TextFeatures.setting(tag, value, in: features ?? [:])
        features = set.isEmpty ? nil : set
    }
}
