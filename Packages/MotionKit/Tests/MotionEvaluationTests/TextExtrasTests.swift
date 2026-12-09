import Testing
import Foundation
import CoreText
import MotionModel
@testable import MotionEvaluation

/// Italics, case, paragraphs, lists, a limit of lines and runs set
/// differently (`TextExtras`).
@Suite struct TextExtrasTests {
    private func style(_ change: (inout TextExtras) -> Void = { _ in }, size: Double = 20, lineHeight: Double? = 24) -> TextStyle {
        var extras = TextExtras()
        change(&extras)
        return TextStyle(fontFamily: "Helvetica", fontWeight: 400, fontSize: size, alignment: .left, letterSpacing: 0,
                         lineHeight: lineHeight, more: TextMore(extras))
    }

    @Test func aPlainTextHoldsNoExtras() throws {
        var text = TextContent(text: "Hello")
        text.more = TextExtras()
        #expect(text.extras == nil)
        let coded = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        #expect(!coded.contains("extras"))
        text.more.italic = true
        let back = try JSONDecoder().decode(TextContent.self, from: JSONEncoder().encode(text))
        #expect(back == text && back.more.italic)
    }

    @Test func caseKeepsEveryPlace() {
        #expect(TextLayout.cased("hello wörld", .upper) == "HELLO WÖRLD")
        #expect(TextLayout.cased("Hello World", .lower) == "hello world")
        #expect(TextLayout.cased("the cat's hat", .title) == "The Cat's Hat")
        // A sharp s would grow into two letters; it stays.
        #expect(TextLayout.cased("straße", .upper).utf16.count == 6)
        let plain = TextLayout.size(of: "hello", style: style(), width: nil)
        let upper = TextLayout.size(of: "hello", style: style { $0.letterCase = .upper }, width: nil)
        #expect(upper.width > plain.width)
    }

    @Test func italicsLean() {
        let font = TextLayout.font(style { $0.italic = true })
        let leans = CTFontGetSymbolicTraits(font).contains(.traitItalic) || CTFontGetMatrix(font).c != 0
        #expect(leans)
        #expect(!CTFontGetSymbolicTraits(TextLayout.font(style())).contains(.traitItalic))
    }

    @Test func paragraphsSitApartAndStartIn() {
        let set = TextLayout.layout("One\nTwo\nThree", style: style { $0.paragraphSpacing = 10; $0.paragraphIndent = 30 }, width: nil)
        #expect(set.lines.map(\.top) == [0, 34, 68])
        #expect(set.size.height == 92)
        #expect(set.lines.allSatisfy { $0.origin.x == 30 })
        // Only a paragraph's first line starts in.
        let wrapped = TextLayout.layout("aaa bbb ccc ddd eee fff", style: style { $0.paragraphIndent = 30 }, width: 90)
        #expect(wrapped.lines.count > 1 && wrapped.lines[0].origin.x == 30 && wrapped.lines[1].origin.x == 0)
    }

    @Test func listsAreMarkedAndNumbered() {
        let set = TextLayout.layout("One\nTwo\nThree", style: style { $0.marks = [ParagraphMark(kind: .numbers)] }, width: nil)
        #expect(set.lines.allSatisfy { $0.marker != nil && $0.origin.x == 30 && $0.markerX < 30 && $0.markerX >= 0 })
        func label(_ line: PositionedLine) -> Int { CTLineGetGlyphCount(line.marker!) }
        #expect(label(set.lines[0]) == 2)
        // A nested paragraph starts its own count and sits further in.
        let nested = TextLayout.layout("One\nIn\nTwo", style: style {
            $0.marks = [ParagraphMark(kind: .numbers), ParagraphMark(kind: .bullets, level: 1), ParagraphMark(kind: .numbers)]
        }, width: nil)
        #expect(nested.lines[1].origin.x == 60)
        // The box is wide enough for the words and their place in the list.
        #expect(set.size.width >= TextLayout.size(of: "Three", style: style(), width: nil).width + 30)
    }

    @Test func linesPastTheMostAreCutWithAnEllipsis() {
        let words = "aaa bbb ccc ddd eee fff ggg hhh iii"
        let all = TextLayout.layout(words, style: style(), width: 90)
        let cut = TextLayout.layout(words, style: style { $0.maxLines = 2 }, width: 90)
        #expect(all.lines.count > 2 && cut.lines.count == 2 && cut.size.height == 48)
        #expect(CTLineGetTypographicBounds(cut.lines[1].line, nil, nil, nil) <= 90.5)
        // Nothing to cut: nothing changes.
        #expect(TextLayout.layout("aaa", style: style { $0.maxLines = 2 }, width: 90).lines.count == 1)
    }

    @Test func aRunSetsItsStretchDifferently() {
        let plain = TextLayout.layout("Hello big world", style: style(lineHeight: nil), width: nil)
        let mixed = TextLayout.layout("Hello big world", style: style({ $0.runs = [TextRun(start: 6, length: 3, fontSize: 60, underline: true)] },
                                                                      lineHeight: nil), width: nil)
        #expect(mixed.size.width > plain.size.width + 20)
        // The line grows to its tallest letters.
        #expect(mixed.size.height > plain.size.height * 2)
        #expect(mixed.lines[0].decorations.count == 1)
        let under = mixed.lines[0].decorations[0].rect
        #expect(under.minY > mixed.lines[0].origin.y && under.width > 40 && under.width < 140)
    }

    @Test func runsFollowTheWordsAsTheyChange() {
        var text = TextContent(text: "Hello big world")
        text.more.runs = [TextRun(start: 6, length: 3, fontWeight: 700)]
        text.text = "Oh, Hello big world"
        #expect(text.more.runs == [TextRun(start: 10, length: 3, fontWeight: 700)])
        // Typed into the run, and at its end: it grows.
        text.text = "Oh, Hello biiig world"
        #expect(text.more.runs[0].length == 5)
        text.text = "Oh, Hello biiiger world"
        #expect(text.more.runs[0].length == 7)
        // The run deleted: it goes.
        text.text = "Oh, Hello  world"
        #expect(text.extras == nil || text.more.runs.isEmpty)
    }

    @Test func aSettingForTheWholeTextReachesItsRuns() {
        var text = TextContent(text: "Hello big world")
        text.more.runs = [TextRun(start: 6, length: 3, fontWeight: 700, fontSize: 60)]
        let old = text
        text.fontSize = 30
        text.settleRuns(after: old)
        #expect(text.more.runs == [TextRun(start: 6, length: 3, fontWeight: 700)])
    }
}
