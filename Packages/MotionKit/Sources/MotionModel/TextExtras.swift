import Foundation

/// How a text's letters are cased when drawn; the words stay as typed.
public enum LetterCase: String, Codable, Sendable, CaseIterable {
    case asTyped, upper, lower, title
}

public enum ListKind: String, Codable, Sendable, CaseIterable {
    case none, bullets, numbers
}

/// One paragraph's place in a list: its marker and how deep it is nested.
public struct ParagraphMark: Codable, Hashable, Sendable {
    public var kind: ListKind
    /// 0 for the outermost list.
    public var level: Int

    public init(kind: ListKind = .none, level: Int = 0) {
        self.kind = kind
        self.level = max(level, 0)
    }
}

/// A stretch of a text set differently from the rest: whatever is not nil
/// here stands in for the text's own. `start` and `length` count UTF-16
/// units of the text.
public struct TextRun: Codable, Hashable, Sendable {
    public var start: Int
    public var length: Int
    public var fontFamily: String?
    public var fontWeight: Int?
    public var fontSize: Double?
    public var color: RGBA?
    public var italic: Bool?
    public var underline: Bool?
    public var strikethrough: Bool?
    public var letterSpacing: Double?

    public init(start: Int, length: Int, fontFamily: String? = nil, fontWeight: Int? = nil, fontSize: Double? = nil,
                color: RGBA? = nil, italic: Bool? = nil, underline: Bool? = nil, strikethrough: Bool? = nil,
                letterSpacing: Double? = nil) {
        self.start = start
        self.length = length
        self.fontFamily = fontFamily
        self.fontWeight = fontWeight
        self.fontSize = fontSize
        self.color = color
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.letterSpacing = letterSpacing
    }

    public var end: Int { start + length }

    /// Whether it changes nothing.
    public var isEmpty: Bool {
        length <= 0 || (fontFamily == nil && fontWeight == nil && fontSize == nil && color == nil && italic == nil
            && underline == nil && strikethrough == nil && letterSpacing == nil)
    }
}

/// A gradient in place of a text's colour, across the text's box.
public struct TextGradient: Codable, Hashable, Sendable {
    public var kind: GradientKind
    public var gradient: Gradient

    public init(kind: GradientKind, gradient: Gradient) {
        self.kind = kind
        self.gradient = gradient
    }
}

/// What most texts do without (9 December 2026, for Figma's text): slanted
/// letters, lines under and through them, a case, space between paragraphs,
/// lists, a limit of lines, stretches set differently, and a gradient for a
/// colour. A text holds one only when something here is set, so files of
/// plain texts never mention it.
public struct TextExtras: Codable, Hashable, Sendable {
    public var italic = false
    public var underline = false
    public var strikethrough = false
    public var letterCase = LetterCase.asTyped
    /// Extra space after each paragraph but the last, in pixels.
    public var paragraphSpacing = 0.0
    /// How far each paragraph's first line starts in, in pixels.
    public var paragraphIndent = 0.0
    /// A mark a paragraph, in order; paragraphs past the end follow the
    /// last one, so a list goes on as it is typed.
    public var marks: [ParagraphMark] = []
    /// The most lines shown, the last ending in an ellipsis when more
    /// would follow. Counts only in a fixed width.
    public var maxLines: Int?
    public var runs: [TextRun] = []
    public var gradient: TextGradient?

    public init() {}

    public var isPlain: Bool { self == TextExtras() }

    /// The mark of paragraph `index`.
    public func mark(at index: Int) -> ParagraphMark {
        marks.indices.contains(index) ? marks[index] : (marks.last ?? ParagraphMark())
    }

    /// The list every paragraph is in, or nil when they differ.
    public var list: ListKind? {
        guard let first = marks.first else { return ListKind.none }
        return marks.allSatisfy({ $0.kind == first.kind }) ? first.kind : nil
    }

    private enum CodingKeys: String, CodingKey {
        case italic, underline, strikethrough, letterCase, paragraphSpacing, paragraphIndent, marks, maxLines, runs, gradient
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strikethrough = try c.decodeIfPresent(Bool.self, forKey: .strikethrough) ?? false
        letterCase = try c.decodeIfPresent(LetterCase.self, forKey: .letterCase) ?? .asTyped
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing) ?? 0
        paragraphIndent = try c.decodeIfPresent(Double.self, forKey: .paragraphIndent) ?? 0
        marks = try c.decodeIfPresent([ParagraphMark].self, forKey: .marks) ?? []
        maxLines = try c.decodeIfPresent(Int.self, forKey: .maxLines)
        runs = try c.decodeIfPresent([TextRun].self, forKey: .runs) ?? []
        gradient = try c.decodeIfPresent(TextGradient.self, forKey: .gradient)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if italic { try c.encode(italic, forKey: .italic) }
        if underline { try c.encode(underline, forKey: .underline) }
        if strikethrough { try c.encode(strikethrough, forKey: .strikethrough) }
        if letterCase != .asTyped { try c.encode(letterCase, forKey: .letterCase) }
        if paragraphSpacing != 0 { try c.encode(paragraphSpacing, forKey: .paragraphSpacing) }
        if paragraphIndent != 0 { try c.encode(paragraphIndent, forKey: .paragraphIndent) }
        if !marks.isEmpty { try c.encode(marks, forKey: .marks) }
        try c.encodeIfPresent(maxLines, forKey: .maxLines)
        if !runs.isEmpty { try c.encode(runs, forKey: .runs) }
        try c.encodeIfPresent(gradient, forKey: .gradient)
    }

    /// The runs after the words changed from `old` to `new`: those before
    /// the change stay, those after it move along, and what was typed
    /// joins the run it was typed into or at the end of.
    public mutating func follow(from old: String, to new: String) {
        guard !runs.isEmpty, old != new else { return }
        let a = Array(old.utf16), b = Array(new.utf16)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let oldEnd = a.count - suffix, newEnd = b.count - suffix, delta = b.count - a.count
        runs = runs.compactMap { run in
            let start = run.start < prefix ? run.start : run.start >= oldEnd ? run.start + delta : newEnd
            let end = run.end < prefix ? run.end : run.end >= oldEnd ? run.end + delta : prefix
            guard end > start else { return nil }
            var moved = run
            moved.start = start
            moved.length = end - start
            return moved
        }
    }

    /// Runs no longer saying anything about what `clear` empties, with the
    /// ones left saying nothing dropped: a setting made for the whole text
    /// goes to all of it.
    public mutating func clearRuns(_ clear: (inout TextRun) -> Void) {
        runs = runs.compactMap { run in
            var cleared = run
            clear(&cleared)
            return cleared.isEmpty ? nil : cleared
        }
    }
}

/// A text's extras where they are copied about many times a frame: one
/// word wide, and nothing for the plain text most are.
public enum TextMore: Hashable, Sendable {
    case plain
    indirect case set(TextExtras)

    public init(_ extras: TextExtras?) {
        if let extras, !extras.isPlain { self = .set(extras) } else { self = .plain }
    }

    public var extras: TextExtras? {
        if case .set(let e) = self { return e }
        return nil
    }
}
