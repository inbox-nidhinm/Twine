import Foundation
import CoreText
import Synchronization
import CoreGraphics
import MotionModel

/// Everything that decides how a text is set, apart from the words.
public struct TextStyle: Sendable, Hashable {
    public var fontFamily: String
    /// 100 to 900.
    public var fontWeight: Int
    public var fontSize: Double
    public var alignment: TextAlignment
    public var letterSpacing: Double
    /// Baseline to baseline in pixels; nil for the font's own.
    public var lineHeight: Double?
    /// Evenly spaced digits, where the font has them, so a counter does not
    /// jiggle as it counts.
    public var tabularDigits: Bool
    /// OpenType features set by hand (`TextContent.features`).
    public var features: [String: Int]
    /// Italics, decorations, case, paragraphs, lists, runs and a gradient.
    public var more: TextMore

    public init(fontFamily: String, fontWeight: Int, fontSize: Double, alignment: TextAlignment,
                letterSpacing: Double, lineHeight: Double?, tabularDigits: Bool = false, features: [String: Int] = [:],
                more: TextMore = .plain) {
        self.more = more
        self.fontFamily = fontFamily
        self.fontWeight = fontWeight
        self.fontSize = fontSize
        self.alignment = alignment
        self.letterSpacing = letterSpacing
        self.lineHeight = lineHeight
        self.tabularDigits = tabularDigits
        self.features = features
    }

    public init(_ text: TextContent) {
        self.init(fontFamily: text.fontFamily, fontWeight: text.fontWeight, fontSize: text.fontSize,
                  alignment: text.alignment, letterSpacing: text.letterSpacing, lineHeight: text.lineHeight,
                  features: text.features ?? [:], more: TextMore(text.extras))
    }

    /// The features the font is made with: those set by hand, and while a
    /// Counter counts, evenly spaced digits.
    var fontFeatures: [String: Int] {
        guard tabularDigits else { return features }
        var all = features
        all["pnum"] = nil
        all["tnum"] = 1
        return all
    }
}

/// One line of set text: the Core Text line, and where its baseline starts,
/// measured from the box's top-left with y running down.
public struct PositionedLine {
    public let line: CTLine
    public let origin: CGPoint
    /// The characters it shows, in UTF-16 units of the whole text, without
    /// the line break that may end it.
    public let range: NSRange
    /// Where its paragraph starts in the whole text: the line's own string
    /// indices count from there.
    public let paragraphStart: Int
    /// Its box, a line height tall, from the top of the text.
    public let top: Double
    public let height: Double
    /// A list's bullet or number, drawn on the same baseline from `markerX`.
    public var marker: CTLine? = nil
    public var markerX: Double = 0
    /// Lines under and through the letters, in the text's space.
    public var decorations: [TextDecorationLine] = []
}

/// One stretch of underline or strikethrough: its box from the text's
/// top-left, y down, and its colour when the stretch has one of its own.
public struct TextDecorationLine {
    public let rect: CGRect
    public let color: CGColor?
}

/// Sets text the same way for measuring and for drawing, with Core Text, so
/// the box a layer gets is exactly the box its text is drawn in.
///
/// Lines are placed by hand rather than by a frame: each is one line height
/// tall, with the glyphs centred in it (half the spare height above, half
/// below), which is how Figma places text and what makes a line height
/// change look even.
public enum TextLayout {
    /// The family the system font goes by here. SF Pro is only installed as a
    /// named family where someone has added it, so this name always means
    /// the system face.
    public static let systemFamily = "SF Pro"

    /// Whether `family` can be drawn as itself, rather than in the fallback.
    public static func isInstalled(_ family: String) -> Bool {
        if isSystem(family) { return true }
        _ = watchingFonts
        let name = family.lowercased()
        return installed.withLock { known in
            if let families = known.families { return families.contains(name) }
            let families = Set(installedFamilies.map { $0.lowercased() })
            known.families = families
            return families.contains(name)
        }
    }

    /// Reads the installed families on a background thread, at launch and
    /// again whenever fonts change (11 December 2026). Left until a text
    /// first asked, the tenth of a second fell in the middle of playback,
    /// when the first text in a font of its own came into view.
    public static func readFontsAhead() {
        _ = watchingFonts
        let asked = installed.withLock { $0.changes }
        DispatchQueue.global(qos: .userInitiated).async {
            let families = Set(installedFamilies.map { $0.lowercased() })
            // Not kept if fonts changed while it was read.
            installed.withLock { if $0.changes == asked, $0.families == nil { $0.families = families } }
        }
    }

    /// The installed families, lowercased, kept until fonts are added or
    /// removed. Asking Core Text for the list takes about a tenth of a second
    /// on a Mac with many fonts, and it was asked for each new text style:
    /// opening a project with 16 styles spent 1.6 s on it.
    private static let installed = Mutex<(families: Set<String>?, changes: Int)>((nil, 0))

    /// Fonts installed or removed while Twine runs are found again, and
    /// text is set afresh in them.
    private static let watchingFonts: Void = {
        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), nil, { _, _, _, _, _ in
            TextLayout.installed.withLock { $0 = (nil, $0.changes + 1) }
            TextLayout.fonts.withLock { $0.removeAll() }
            TextLayout.layouts.withLock { $0 = Generations() }
            TextLayout.readFontsAhead()
        }, kCTFontManagerRegisteredFontsChangedNotification, nil, .deliverImmediately)
    }()

    public static var installedFamilies: [String] {
        (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []
    }

    private static func isSystem(_ family: String) -> Bool {
        let f = family.trimmingCharacters(in: .whitespaces).lowercased()
        return f.isEmpty || f == "sf pro" || f == "system" || f == "sf pro text" || f == "sf pro display"
    }

    /// The font for a style. A family that is not installed falls back to
    /// the system font at the same weight and size.
    public static func font(_ style: TextStyle) -> CTFont {
        let key = FontKey(style)
        if let known = fonts.withLock({ $0[key] }) { return known.font }
        let upright = makeFont(style)
        let made = key.italic ? slanted(upright) : upright
        fonts.withLock { cache in
            if cache.count > 64 { cache.removeAll() }
            cache[key] = Unchecked(font: made)
        }
        return made
    }

    // MARK: Caches
    //
    // Setting text is the dearest part of working out a frame, and the same
    // words in the same style come round on every frame and every edit. Core
    // Text's fonts and lines never change once made, so they are shared
    // between the canvas and a background export, behind a lock.

    private struct FontKey: Hashable {
        let family: String, weight: Int, size: Double, features: [String: Int]
        var italic = false
        init(_ s: TextStyle) {
            (family, weight, size, features) = (s.fontFamily, s.fontWeight, s.fontSize, s.fontFeatures)
            italic = s.more.extras?.italic ?? false
        }
    }

    private struct Unchecked: @unchecked Sendable { let font: CTFont }

    private struct LayoutKey: Hashable {
        let text: String, style: TextStyle, width: Double?
    }

    private struct LaidOut: @unchecked Sendable {
        let lines: [PositionedLine]
        let size: Size2
    }

    private static let fonts = Mutex<[FontKey: Unchecked]>([:])
    /// Two generations: when the newer fills, it becomes the older and a
    /// fresh one starts, and anything found in the older is carried into the
    /// newer. So texts in use stay laid out while a Counter or a spacing
    /// action makes a new entry every frame; emptying the whole cache when
    /// full laid every text in the scene out again every eight seconds.
    private struct Generations: Sendable {
        var current: [LayoutKey: LaidOut] = [:]
        var previous: [LayoutKey: LaidOut] = [:]

        mutating func insert(_ value: LaidOut, for key: LayoutKey) {
            if current.count >= layoutLimit {
                previous = current
                current = [:]
            }
            current[key] = value
        }
    }

    private static let layouts = Mutex(Generations())
    /// Enough for every text in a large scene in each generation. At 512, a
    /// project with 630 texts (a Figma import of a few dozen screens) never
    /// found them all, and laid most out again on every edit and frame.
    private static let layoutLimit = 4096

    private static func makeFont(_ style: TextStyle) -> CTFont {
        let size = CGFloat(max(style.fontSize, 1))
        let traits: [CFString: Any] = [kCTFontWeightTrait: weightTrait(style.fontWeight)]
        var attributes: [CFString: Any] = [kCTFontTraitsAttribute: traits]
        let features = style.fontFeatures
        if !features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute] = features.keys.sorted().map { tag in
                [kCTFontOpenTypeFeatureTag: tag, kCTFontOpenTypeFeatureValue: features[tag] ?? 0] as [CFString: Any]
            }
        }
        let base: CTFont
        if !isSystem(style.fontFamily), isInstalled(style.fontFamily) {
            attributes[kCTFontFamilyNameAttribute] = style.fontFamily
            base = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
        } else {
            let system = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), attributes as CFDictionary)
            base = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        return base
    }

    /// The family's italic, or the upright leaned over where it has none.
    private static func slanted(_ font: CTFont) -> CTFont {
        let size = CTFontGetSize(font)
        if let italic = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .traitItalic, .traitItalic),
           CTFontGetSymbolicTraits(italic).contains(.traitItalic) {
            return italic
        }
        var lean = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(font, size, &lean, nil)
    }

    /// A run's font: the style's, with whatever the run sets in its place.
    private static func font(_ style: TextStyle, run: TextRun) -> CTFont {
        var s = style
        s.fontFamily = run.fontFamily ?? style.fontFamily
        s.fontWeight = run.fontWeight ?? style.fontWeight
        s.fontSize = run.fontSize ?? style.fontSize
        var e = TextExtras()
        e.italic = run.italic ?? style.more.extras?.italic ?? false
        s.more = TextMore(e)
        return font(s)
    }

    /// `text` in a case, each character changed only where that keeps its
    /// length, so places counted in the words as typed still hold.
    public static func cased(_ text: String, _ letterCase: LetterCase) -> String {
        guard letterCase != .asTyped else { return text }
        var out = ""
        out.reserveCapacity(text.utf16.count)
        var startsWord = true
        for character in text {
            let one = String(character)
            let changed: String
            switch letterCase {
            case .asTyped: changed = one
            case .upper: changed = one.uppercased()
            case .lower: changed = one.lowercased()
            case .title: changed = startsWord ? one.uppercased() : one
            }
            out += changed.utf16.count == one.utf16.count ? changed : one
            startsWord = !(character.isLetter || character.isNumber || character == "'" || character == "\u{2019}")
        }
        return out
    }

    static let underlineKey = NSAttributedString.Key("twine.underline")
    static let strikeKey = NSAttributedString.Key("twine.strikethrough")

    /// CSS's 100 to 900 on Core Text's scale, where 0 is regular.
    static func weightTrait(_ weight: Int) -> Double {
        let table: [(Int, Double)] = [(100, -0.8), (200, -0.6), (300, -0.4), (400, 0), (500, 0.23),
                                      (600, 0.3), (700, 0.4), (800, 0.56), (900, 0.62)]
        let w = min(max(weight, 100), 900)
        for (lo, hi) in zip(table, table.dropFirst()) where w <= hi.0 {
            let f = Double(w - lo.0) / Double(hi.0 - lo.0)
            return lo.1 + (hi.1 - lo.1) * f
        }
        return 0.62
    }

    /// The font's own line height: its ascent, descent and line gap.
    public static func naturalLineHeight(_ style: TextStyle) -> Double {
        let f = font(style)
        return Double(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f))
    }

    /// The box `text` needs: as wide as its longest line, or `width` when it
    /// wraps in a fixed width, and one line height per line.
    public static func size(of text: String, style: TextStyle, width: Double?) -> Size2 {
        layout(text, style: style, width: width).size
    }

    /// The lines of `text`, placed in its box.
    public static func layout(_ text: String, style: TextStyle, width: Double?) -> (lines: [PositionedLine], size: Size2) {
        let key = LayoutKey(text: text, style: style, width: width)
        let known = layouts.withLock { g -> LaidOut? in
            if let hit = g.current[key] { return hit }
            guard let old = g.previous[key] else { return nil }
            g.insert(old, for: key)
            return old
        }
        if let known { return (known.lines, known.size) }
        let made = setLines(text, style: style, width: width)
        layouts.withLock { $0.insert(LaidOut(lines: made.lines, size: made.size), for: key) }
        return made
    }

    private static func setLines(_ text: String, style: TextStyle, width: Double?) -> (lines: [PositionedLine], size: Size2) {
        let extras = style.more.extras
        let runs = extras?.runs ?? []
        let f = font(style)
        let baseAscent = Double(CTFontGetAscent(f)), baseDescent = Double(CTFontGetDescent(f))
        let lineHeight = style.lineHeight ?? naturalLineHeight(style)
        let kerned = style.features["kern"] != 0
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        attributes.merge(spacingAttributes(style.letterSpacing, kerned: kerned)) { $1 }
        let plain = attributes
        if extras?.underline == true { attributes[underlineKey] = true }
        if extras?.strikethrough == true { attributes[strikeKey] = true }
        let shown = extras.map { cased(text, $0.letterCase) } ?? text

        struct Entry {
            var line: CTLine
            var lastInParagraph: Bool
            var range: NSRange
            var paragraphStart: Int
            /// How far in the line starts, and the list marker before it.
            var indent = 0.0
            var marker: CTLine?
            /// What it was cut from, for an ellipsis.
            var string: NSAttributedString?
            var localStart = 0
        }

        // Each paragraph broken into lines: wrapped to the width when there
        // is one, otherwise one line each.
        var set: [Entry] = []
        var paragraphStart = 0
        var counters: [Int: Int] = [:]
        for (index, paragraph) in shown.components(separatedBy: "\n").enumerated() {
            let string = NSMutableAttributedString(string: paragraph, attributes: attributes)
            let length = string.length
            defer { paragraphStart += length + 1 }
            for run in runs {
                let from = max(run.start, paragraphStart) - paragraphStart, to = min(run.end, paragraphStart + length) - paragraphStart
                guard to > from else { continue }
                let range = NSRange(location: from, length: to - from)
                if run.fontFamily != nil || run.fontWeight != nil || run.fontSize != nil || run.italic != nil {
                    string.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: font(style, run: run), range: range)
                }
                if let spacing = run.letterSpacing { space(string, range, spacing, kerned: kerned) }
                if let color = run.color {
                    string.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a), range: range)
                    string.addAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), value: false, range: range)
                }
                if let on = run.underline { string.addAttribute(underlineKey, value: on, range: range) }
                if let on = run.strikethrough { string.addAttribute(strikeKey, value: on, range: range) }
            }
            // A counting number's figures are not kerned: many fonts pull
            // pairs such as 11 together, tabular figures too, and the number
            // would change width as it counts. The letter before a figure is
            // the first of its pair.
            if style.tabularDigits, kerned {
                let characters = paragraph as NSString
                for i in 0..<length where (48...57).contains(characters.character(at: i)) {
                    for at in max(i - 1, 0)...i {
                        // Whole characters: an emoji before a figure is two units.
                        let character = characters.rangeOfComposedCharacterSequence(at: at)
                        let place = paragraphStart + character.location
                        let own = runs.last { $0.letterSpacing != nil && $0.start <= place && place < $0.end }?.letterSpacing
                        space(string, character, own ?? style.letterSpacing, kerned: false)
                    }
                }
            }

            // A list paragraph sits in from its marker, every line of it;
            // any other starts its first line in by the indent.
            let mark = extras?.mark(at: index) ?? ParagraphMark()
            var first = extras?.paragraphIndent ?? 0, rest = 0.0
            var marker: CTLine?
            if mark.kind == .none {
                counters = counters.filter { $0.key < mark.level }
            } else {
                let step = max(style.fontSize, 1) * 1.5
                first = step * Double(mark.level + 1)
                rest = first
                counters = counters.filter { $0.key <= mark.level }
                let label: String
                if mark.kind == .numbers {
                    counters[mark.level, default: 0] += 1
                    label = "\(counters[mark.level] ?? 1)."
                } else {
                    counters[mark.level] = nil
                    // A disc at every level, as Figma draws them.
                    label = "\u{2022}"
                }
                marker = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: plain))
            }

            guard let width, length > 0 else {
                set.append(Entry(line: CTLineCreateWithAttributedString(string), lastInParagraph: true,
                                 range: NSRange(location: paragraphStart, length: length), paragraphStart: paragraphStart,
                                 indent: first, marker: marker))
                continue
            }
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            while start < length {
                let indent = start == 0 ? first : rest
                let count = max(CTTypesetterSuggestLineBreak(typesetter, start, max(width - indent, 1)), 1)
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                set.append(Entry(line: line, lastInParagraph: start + count >= length,
                                 range: NSRange(location: paragraphStart + start, length: count), paragraphStart: paragraphStart,
                                 indent: indent, marker: start == 0 ? marker : nil, string: string, localStart: start))
                start += count
            }
        }

        // Past the most lines, the last one kept ends in an ellipsis.
        if let most = extras?.maxLines, most > 0, let width, set.count > most {
            set.removeLast(set.count - most)
            var last = set[most - 1]
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: plain))
            let rest = NSMutableAttributedString()
            if let string = last.string {
                rest.append(string.attributedSubstring(from: NSRange(location: last.localStart, length: string.length - last.localStart)))
            }
            rest.append(NSAttributedString(string: "\u{2026}", attributes: plain))
            let whole = CTLineCreateWithAttributedString(rest)
            last.line = CTLineCreateTruncatedLine(whole, max(width - last.indent, 1), .end, token) ?? whole
            last.lastInParagraph = true
            set[most - 1] = last
        }

        func measure(_ line: CTLine) -> Double {
            let full = CTLineGetTypographicBounds(line, nil, nil, nil)
            var w = full - CTLineGetTrailingWhitespaceWidth(line)
            // Letter spacing follows every letter, the last one too; the box
            // stops at the last letter.
            if CTLineGetGlyphCount(line) > 0 { w -= style.letterSpacing }
            return max(w, 0)
        }

        let boxWidth = width ?? (set.map { measure($0.line) + $0.indent }.max() ?? 0)
        let spacing = extras?.paragraphSpacing ?? 0
        var lines: [PositionedLine] = []
        var top = 0.0
        for (index, entry) in set.enumerated() {
            var line = entry.line
            var lineWidth = measure(line)
            let room = max(boxWidth - entry.indent, 0)
            if style.alignment == .justified, width != nil, !entry.lastInParagraph,
               let justified = CTLineCreateJustifiedLine(line, 1, room) {
                line = justified
                lineWidth = room
            }
            let x: Double
            switch style.alignment {
            case .left, .justified: x = entry.indent
            case .center: x = entry.indent + (room - lineWidth) / 2
            case .right: x = boxWidth - lineWidth
            }
            // Runs of other sizes make a line as tall as its tallest
            // letters; a text of one style keeps its font's own measure.
            var ascent = baseAscent, descent = baseDescent, height = lineHeight
            if !runs.isEmpty, CTLineGetGlyphCount(line) > 0 {
                var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &a, &d, &l)
                ascent = Double(a)
                descent = Double(d)
                height = style.lineHeight ?? Double(a + d + l)
            }
            let baseline = top + (height - (ascent + descent)) / 2 + ascent
            var placed = PositionedLine(line: line, origin: CGPoint(x: x, y: baseline), range: entry.range,
                                        paragraphStart: entry.paragraphStart, top: top, height: height)
            if let marker = entry.marker {
                placed.marker = marker
                let markerWidth = CTLineGetTypographicBounds(marker, nil, nil, nil)
                placed.markerX = x - markerWidth - max(style.fontSize, 1) * 0.4
            }
            if extras != nil { placed.decorations = decorations(of: line, at: CGPoint(x: x, y: baseline)) }
            lines.append(placed)
            top += height
            if entry.lastInParagraph, index < set.count - 1 { top += spacing }
        }
        return (lines, Size2(ceil(boxWidth), set.isEmpty ? lineHeight : top))
    }

    private static let kernKey = NSAttributedString.Key(kCTKernAttributeName as String)
    private static let trackingKey = NSAttributedString.Key(kCTTrackingAttributeName as String)

    /// Letter spacing as Core Text takes it. Its kern attribute adds to the
    /// font's own kerning, except at 0, which turns that kerning off, so no
    /// spacing leaves the attribute out. Core Text ignores the OpenType tag
    /// `kern`, so text without kerning is set with that 0, and its spacing
    /// as tracking.
    private static func spacingAttributes(_ spacing: Double, kerned: Bool) -> [NSAttributedString.Key: Any] {
        if kerned { return spacing == 0 ? [:] : [kernKey: spacing] }
        return spacing == 0 ? [kernKey: 0.0] : [kernKey: 0.0, trackingKey: spacing]
    }

    /// Gives a stretch its own spacing in place of what it had.
    private static func space(_ string: NSMutableAttributedString, _ range: NSRange, _ spacing: Double, kerned: Bool) {
        string.removeAttribute(kernKey, range: range)
        string.removeAttribute(trackingKey, range: range)
        string.addAttributes(spacingAttributes(spacing, kerned: kerned), range: range)
    }

    /// The underlines and strikethroughs of a set line, a stretch for each
    /// run of glyphs that has one.
    private static func decorations(of line: CTLine, at origin: CGPoint) -> [TextDecorationLine] {
        var out: [TextDecorationLine] = []
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let under = (attributes[underlineKey.rawValue] as? Bool) ?? false, strike = (attributes[strikeKey.rawValue] as? Bool) ?? false
            guard under || strike, CTRunGetGlyphCount(run) > 0, let value = attributes[kCTFontAttributeName as String] else { continue }
            let font = value as! CTFont
            var first = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &first)
            let width = CTRunGetTypographicBounds(run, CFRange(), nil, nil, nil)
            let thickness = max(Double(CTFontGetUnderlineThickness(font)), Double(CTFontGetSize(font)) / 18)
            let color = attributes[kCTForegroundColorAttributeName as String].map { $0 as! CGColor }
            func add(_ middle: Double) {
                out.append(TextDecorationLine(rect: CGRect(x: origin.x + first.x, y: origin.y + middle - thickness / 2,
                                                           width: width, height: thickness), color: color))
            }
            if under { add(-Double(CTFontGetUnderlinePosition(font)) + thickness / 2) }
            if strike { add(-Double(CTFontGetXHeight(font)) / 2) }
        }
        return out
    }

    /// Where the anchor goes when a text box changes size, so the text grows
    /// the way its alignment reads: left-aligned text grows to the right,
    /// centred text both ways, right-aligned text to the left, and every text
    /// downwards.
    public static func anchor(_ anchor: Vec2, from old: Size2, to new: Size2, alignment: TextAlignment) -> Vec2 {
        let x: Double
        switch alignment {
        case .left, .justified: x = anchor.x
        case .center: x = old.width > 0 ? anchor.x * new.width / old.width : new.width / 2
        case .right: x = anchor.x + (new.width - old.width)
        }
        return Vec2(x, anchor.y)
    }
}
