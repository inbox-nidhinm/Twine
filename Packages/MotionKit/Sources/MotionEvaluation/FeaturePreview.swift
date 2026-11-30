import Foundation
import CoreText
import MotionModel

/// What the Details tab's preview shows while the pointer is on a feature:
/// some words, and which of their letters the feature changes, so those can
/// be drawn bright and the rest dim.
public enum FeaturePreview {
    /// `style` with `tag` turned on (and what it excludes off), and with it
    /// turned off; the text's other features stay as they are.
    public static func styles(_ style: TextStyle, tag: String, value: Int = 1) -> (on: TextStyle, off: TextStyle) {
        var on = style, off = style
        on.features = TextFeatures.setting(tag, value, in: style.features)
        off.features = TextFeatures.setting(tag, 0, in: style.features)
        return (on, off)
    }

    /// The characters of `text` (UTF-16 offsets) whose glyphs, or their
    /// widths, differ between `on` and `off`. A ligature's glyph belongs to
    /// its first character, and the characters it swallows count as changed.
    public static func changes(in text: String, on: TextStyle, off: TextStyle) -> IndexSet {
        let a = signatures(text, on), b = signatures(text, off)
        var changed = IndexSet()
        for i in Set(a.keys).union(b.keys) where a[i] != b[i] { changed.insert(i) }
        return changed
    }

    /// The words to show for `tag`: `own` (the text's first line, cut
    /// short) when the feature changes any of it, otherwise a sample of what
    /// it changes in this font, found by trying letters, figures and signs
    /// for a stylistic set or character variant.
    public static func sample(for tag: String, own: String, style: TextStyle) -> String {
        let (on, off) = styles(style, tag: tag)
        let line = shortLine(own)
        if !line.isEmpty, !changes(in: line, on: on, off: off).isEmpty { return line }
        if let fixed = samples[tag], !changes(in: fixed, on: on, off: off).isEmpty { return fixed }
        let changed = changes(in: probe, on: on, off: off)
        let found = probe.utf16.indices.enumerated().compactMap { i, at -> Character? in
            changed.contains(i) ? Character(String(probe[at])) : nil
        }
        var seen = Set<Character>()
        let unique = found.filter { seen.insert($0).inserted }.prefix(maxProbe)
        return unique.isEmpty ? (samples[tag] ?? line) : String(unique)
    }

    /// The first line of a text, at most `maxLength` characters.
    public static func shortLine(_ text: String) -> String {
        String((text.split(separator: "\n", omittingEmptySubsequences: false).first ?? "").prefix(maxLength))
    }

    static let maxLength = 28
    static let maxProbe = 12

    /// Words that show a feature in most fonts.
    static let samples: [String: String] = [
        "liga": "fi fl ff ffi", "clig": "fi fl ff ffi", "dlig": "ct st Th sp", "hlig": "ct st",
        "calt": "a-b x:y", "case": "(H) [A] {Q}", "smcp": "Small Caps", "c2sc": "SMALL CAPS",
        "pcap": "Petite Caps", "c2pc": "PETITE CAPS", "unic": "Unicase", "titl": "TITLE",
        "lnum": "0123456789", "onum": "0123456789", "pnum": "1111 0000", "tnum": "1111 0000",
        "sups": "x2 E=mc2", "subs": "H2O CO2", "sinf": "H2O CO2", "ordn": "1st 2nd No",
        "numr": "1 2 3", "dnom": "1 2 3", "frac": "1/2 3/4 7/8", "afrc": "1/2 3/4", "zero": "0 100",
    ]

    /// Letters, figures and signs tried one by one, a space apart, for a
    /// feature with no sample that works.
    static let probe = "a b c d e f g h i j k l m n o p q r s t u v w x y z A B C D E F G H I J K L M N O P Q R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9 $ € £ ¥ % & @ # ? ! : ; , . ' \" ( ) [ ] { } / - *"

    /// Each character's glyphs and their widths, by UTF-16 offset.
    private struct Glyph: Hashable { let glyph: CGGlyph, advance: Int }

    private static func signatures(_ text: String, _ style: TextStyle) -> [Int: [Glyph]] {
        var out: [Int: [Glyph]] = [:]
        for line in TextLayout.layout(text, style: style, width: nil).lines {
            for run in (CTLineGetGlyphRuns(line.line) as? [CTRun]) ?? [] {
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var advances = [CGSize](repeating: .zero, count: count)
                var indices = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetAdvances(run, CFRange(), &advances)
                CTRunGetStringIndices(run, CFRange(), &indices)
                for i in 0..<count {
                    out[line.paragraphStart + indices[i], default: []]
                        .append(Glyph(glyph: glyphs[i], advance: Int((advances[i].width * 8).rounded())))
                }
            }
        }
        // A character with no glyph of its own (swallowed by a ligature)
        // still counts, as nothing.
        for i in 0..<text.utf16.count where out[i] == nil { out[i] = [] }
        return out
    }
}
