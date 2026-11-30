import Foundation
import CoreText
import Synchronization
import MotionModel

/// One OpenType feature a font has, as the Text settings' Details tab
/// offers it.
public struct FontFeature: Sendable, Hashable, Identifiable {
    public enum Group: Int, Sendable, CaseIterable {
        case ligatures, letters, numbers, stylisticSets, characterVariants
    }

    /// The four-letter tag, such as "liga" or "ss01".
    public let tag: String
    /// The font's own name for a stylistic set or character variant where
    /// it has one ("Open four"), otherwise the feature's.
    public let name: String
    public let group: Group

    public var id: String { tag }

    public init(tag: String, name: String, group: Group) {
        self.tag = tag
        self.name = name
        self.group = group
    }
}

/// Which OpenType features a font has, read from its GSUB and GPOS tables,
/// keeping those a person would choose (the font's own workings, such as
/// `ccmp` or `locl`, are left out), named, in the order they are shown.
public enum FontFeatures {
    /// The features `style`'s font has. Size and the features chosen do not
    /// change the answer, so it is kept by family and weight.
    public static func of(_ style: TextStyle) -> [FontFeature] {
        let key = Key(family: style.fontFamily.lowercased(), weight: style.fontWeight)
        if let known = cache.withLock({ $0[key] }) { return known }
        var plain = style
        plain.features = [:]
        plain.tabularDigits = false
        plain.fontSize = 24
        let found = read(TextLayout.font(plain))
        cache.withLock { cache in
            if cache.count > 64 { cache.removeAll() }
            cache[key] = found
        }
        return found
    }

    /// The features every one of these styles' fonts has, in the first's
    /// order and with its names.
    public static func shared(by styles: [TextStyle]) -> [FontFeature] {
        guard let first = styles.first else { return [] }
        let others = styles.dropFirst().map { Set(of($0).map(\.tag)) }
        return of(first).filter { f in others.allSatisfy { $0.contains(f.tag) } }
    }

    /// Our names for the features offered, by group, in their order.
    static let known: [(tag: String, name: String, group: FontFeature.Group)] = [
        ("liga", "Common ligatures", .ligatures),
        ("dlig", "Discretionary ligatures", .ligatures),
        ("hlig", "Historical ligatures", .ligatures),
        ("calt", "Contextual alternates", .ligatures),
        ("case", "Case-sensitive forms", .letters),
        ("smcp", "Small capitals", .letters),
        ("c2sc", "Capitals to small capitals", .letters),
        ("pcap", "Petite capitals", .letters),
        ("c2pc", "Capitals to petite capitals", .letters),
        ("unic", "Unicase", .letters),
        ("titl", "Titling", .letters),
        ("salt", "Stylistic alternates", .letters),
        ("swsh", "Swashes", .letters),
        ("cswh", "Contextual swashes", .letters),
        ("lnum", "Lining", .numbers),
        ("onum", "Old-style", .numbers),
        ("pnum", "Proportional", .numbers),
        ("tnum", "Tabular", .numbers),
        ("sups", "Superscript", .numbers),
        ("subs", "Subscript", .numbers),
        ("sinf", "Scientific inferiors", .numbers),
        ("ordn", "Ordinals", .numbers),
        ("numr", "Numerators", .numbers),
        ("dnom", "Denominators", .numbers),
        ("frac", "Fractions", .numbers),
        ("afrc", "Stacked fractions", .numbers),
        ("zero", "Slashed zero", .numbers),
    ]

    private struct Key: Hashable { let family: String, weight: Int }
    private static let cache = Mutex<[Key: [FontFeature]]>([:])

    static func read(_ font: CTFont) -> [FontFeature] {
        let tags = tags(in: font, table: kCTFontTableGSUB).union(tags(in: font, table: kCTFontTableGPOS))
        guard !tags.isEmpty else { return [] }
        let names = fontNames(font)
        var features = known.filter { tags.contains($0.tag) }.map { FontFeature(tag: $0.tag, name: $0.name, group: $0.group) }
        for n in 1...20 {
            let tag = String(format: "ss%02d", n)
            if tags.contains(tag) {
                features.append(FontFeature(tag: tag, name: names[tag] ?? "Stylistic set \(n)", group: .stylisticSets))
            }
        }
        for n in 1...99 {
            let tag = String(format: "cv%02d", n)
            if tags.contains(tag) {
                features.append(FontFeature(tag: tag, name: names[tag] ?? "Character variant \(n)", group: .characterVariants))
            }
        }
        return features
    }

    /// The feature tags in a GSUB or GPOS table's feature list.
    static func tags(in font: CTFont, table: Int) -> Set<String> {
        guard let data = CTFontCopyTable(font, CTFontTableTag(table), []) as Data? else { return [] }
        return data.withUnsafeBytes { raw -> Set<String> in
            let bytes = raw.bindMemory(to: UInt8.self)
            func u16(_ at: Int) -> Int? {
                guard at >= 0, at + 1 < bytes.count else { return nil }
                return Int(bytes[at]) << 8 | Int(bytes[at + 1])
            }
            // Version (4 bytes), script list, then the feature list's offset.
            guard let list = u16(6), let count = u16(list) else { return [] }
            var found: Set<String> = []
            for i in 0..<count {
                let at = list + 2 + i * 6
                guard at + 4 <= bytes.count else { break }
                let tag = String(decoding: bytes[at..<at + 4], as: UTF8.self)
                if TextFeatures.isTag(tag) { found.insert(tag) }
            }
            return found
        }
    }

    /// The font's own names for its stylistic sets and character variants,
    /// which Core Text gives with its features: a set is a choice under
    /// Alternative Stylistic Sets, a variant a feature of its own.
    private static func fontNames(_ font: CTFont) -> [String: String] {
        let tagKey = "CTFeatureOpenTypeTag"
        var names: [String: String] = [:]
        for type in (CTFontCopyFeatures(font) as? [[String: Any]]) ?? [] {
            if let tag = type[tagKey] as? String, tag.hasPrefix("cv"), let name = type[kCTFontFeatureTypeNameKey as String] as? String {
                names[tag] = cleaned(name, tag: tag)
            }
            for selector in (type[kCTFontFeatureTypeSelectorsKey as String] as? [[String: Any]]) ?? [] {
                if let tag = selector[tagKey] as? String, tag.hasPrefix("ss"),
                   let name = selector[kCTFontFeatureSelectorNameKey as String] as? String {
                    names[tag] = cleaned(name, tag: tag)
                }
            }
        }
        return names
    }

    /// A name without its tag (Core Text writes "Open four cv02"), or nil
    /// when nothing is left or it only repeats the tag.
    private static func cleaned(_ name: String, tag: String) -> String? {
        var n = name.trimmingCharacters(in: .whitespaces)
        if n.hasSuffix(" \(tag)") { n = String(n.dropLast(tag.count + 1)) }
        n = n.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != tag, n != "'\(tag)'" else { return nil }
        return n.prefix(1).uppercased() + n.dropFirst()
    }
}
