import Foundation
import CoreGraphics
import CoreText
import IOSurface
import MotionModel
import MotionEvaluation

/// A surface a text's picture is drawn into, counted: a program may hold
/// 16,384 surfaces and no more (measured, 11 December 2026), and past that
/// none can be made for anything, a picture or the window itself among
/// them. So texts take at most `most` between them, in every canvas open,
/// and one asked for beyond that is an image, as all were.
final class TextSurface {
    static let most = 4096
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    /// How many are held now.
    static var held: Int { lock.withLock { count } }

    let surface: IOSurface

    /// Nil when texts hold their share already, or none could be made.
    init?(width: Int, height: Int) {
        guard Self.lock.withLock({ () -> Bool in
            guard Self.count < Self.most else { return false }
            Self.count += 1
            return true
        }) else { return nil }
        guard let made = MediaLibrary.makeSurface(width: width, height: height) else {
            Self.lock.withLock { Self.count -= 1 }
            return nil
        }
        surface = made
    }

    deinit { Self.lock.withLock { Self.count -= 1 } }
}

/// A text set by `TextLayout` and drawn into an image, with a margin all
/// round so letters that reach past their box (a descender, an italic's
/// tail) are not cut off.
struct TextImage {
    /// Everything the picture depends on, so it is only redrawn when one of
    /// them changes, not on every frame.
    struct Key: Hashable {
        let text: String
        let style: TextStyle
        let color: RGBA
        let width: Double?
        let scale: CGFloat
        var showsFill = true
        var stroke: ResolvedTextStroke? = nil
    }

    /// The longest side, in pixels, a text's picture is drawn to when it is
    /// shown bigger than its size (see `CoreAnimationRenderer.textZoom`).
    static let maxSide: Double = 8192

    let image: CGImage?
    /// What a layer shows: the image, or for a picture made `asSurface` a
    /// surface tagged sRGB, which the screen shows as it is. An image is
    /// copied by Core Animation as it is sent to the screen, its colours
    /// worked out again on the way, on the main thread: at a Show of an app
    /// screen, or where a Scale passes a step of `textZoom` and every text
    /// under it is drawn finer, that was most of a wait of 40 to 75 ms in
    /// the user's Revamp 08 (11 December 2026).
    let contents: AnyObject?
    /// The surface, counted while this picture lives.
    private let surface: TextSurface?
    /// Pixels per point.
    let scale: CGFloat
    /// The text's own box, without the margin; for one letter, word or
    /// line, its box with the margin all round.
    let box: Size2
    let margin: Double
    /// A letter's, word's or line's picture's top-left in the text's own
    /// space.
    let origin: CGPoint

    /// The whole text, or only the characters `unit` covers (one letter,
    /// word or line), in a picture of its box with a margin all round. Only
    /// its own glyphs are drawn: letters of the lines above and below, or
    /// beside it, that reach into its box stay with their own unit, so none
    /// moves off with it.
    init(_ key: Key, unit: (box: Box, characters: NSRange)? = nil, asSurface: Bool = false) {
        scale = key.scale
        let set = TextLayout.layout(key.text, style: key.style, width: key.width)
        // Room for letters that reach past their box, and for a stroke round them.
        margin = ceil(max(key.style.fontSize, 1) * 0.5 + (key.stroke?.width ?? 0))
        let total: Size2
        // Where the picture's top-left falls in the text's space.
        let left: Double, top: Double
        if let region = unit?.box {
            box = Size2(region.width + margin * 2, region.height + margin * 2)
            total = box
            left = region.minX - margin
            top = region.minY - margin
        } else {
            box = set.size
            total = Size2(box.width + margin * 2, box.height + margin * 2)
            left = -margin
            top = -margin
        }
        origin = CGPoint(x: left, y: top)
        let w = max(Int(saturating: (total.width * key.scale).rounded(.up)), 1), h = max(Int(saturating: (total.height * key.scale).rounded(.up)), 1)
        // A surface is drawn into where it lies (new, it is clear); it is
        // locked until the drawing is done.
        let held = asSurface ? TextSurface(width: w, height: h) : nil
        let surface = held?.surface
        self.surface = held
        surface?.lock(options: [], seed: nil)
        guard let context = CGContext(data: surface?.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: surface?.bytesPerRow ?? 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else {
            surface?.unlock(options: [], seed: nil)
            image = nil
            contents = nil
            return
        }
        /// The drawing, done: the surface itself, or the context's image.
        func drawn() -> (image: CGImage?, contents: AnyObject?) {
            if let surface {
                surface.unlock(options: [], seed: nil)
                return (nil, surface)
            }
            let made = context.makeImage()
            return (made, made)
        }
        context.scaleBy(x: key.scale, y: key.scale)
        context.setFillColor(key.color.cgColor)
        context.setShouldSmoothFonts(false)
        // Core Graphics counts up from the bottom; the layout counts down
        // from the top.
        let characters = unit?.characters
        let lines = set.lines.filter { line in characters.map { NSIntersectionRange(line.range, $0).length > 0 } ?? true }
        func baseline(_ line: PositionedLine) -> CGPoint {
            CGPoint(x: line.origin.x - left, y: total.height - (line.origin.y - top))
        }
        let gradient = key.style.more.extras?.gradient
        /// The lines under and through the letters; one unit's are cut to
        /// its own box.
        func decorationRects() -> [(CGRect, CGColor?)] {
            lines.flatMap { line in
                line.decorations.compactMap { d -> (CGRect, CGColor?)? in
                    var r = d.rect
                    if let region = unit?.box {
                        r = r.intersection(CGRect(x: region.minX, y: r.minY, width: region.width, height: r.height))
                        if r.isNull || r.width <= 0 { return nil }
                    }
                    return (CGRect(x: r.minX - left, y: total.height - (r.maxY - top), width: r.width, height: r.height), d.color)
                }
            }
        }
        func marked(_ line: PositionedLine) -> Bool {
            line.marker != nil && (characters.map { NSLocationInRange(line.range.location, $0) || line.range.length == 0 } ?? true)
        }
        func fill() {
            guard key.showsFill else { return }
            if let gradient {
                // The gradient shows through the letters, their list
                // markers and their lines.
                let area = CGMutablePath()
                for line in lines {
                    Self.addOutlines(of: line, within: characters, at: baseline(line), to: area)
                    if marked(line), let marker = line.marker {
                        Self.addOutlines(of: marker, at: CGPoint(x: line.markerX - left, y: baseline(line).y), to: area)
                    }
                }
                for (rect, _) in decorationRects() { area.addRect(rect) }
                context.saveGState()
                context.addPath(area)
                context.clip()
                Self.draw(gradient, over: CGRect(x: -left, y: total.height - (set.size.height - top), width: set.size.width, height: set.size.height),
                          in: context)
                context.restoreGState()
                return
            }
            // A stretch with a colour of its own leaves that colour in the
            // context, so the text's own is set again before every run.
            let own = key.color.cgColor
            for line in lines {
                context.textPosition = baseline(line)
                if marked(line), let marker = line.marker {
                    context.textPosition = CGPoint(x: line.markerX - left, y: baseline(line).y)
                    context.setFillColor(own)
                    CTLineDraw(marker, context)
                    context.textPosition = baseline(line)
                }
                for run in (CTLineGetGlyphRuns(line.line) as? [CTRun]) ?? [] {
                    guard let characters else {
                        context.setFillColor(own)
                        CTRunDraw(run, context, CFRange(location: 0, length: 0))
                        continue
                    }
                    for glyphs in Self.glyphRanges(of: run, in: line, within: characters) {
                        context.setFillColor(own)
                        CTRunDraw(run, context, glyphs)
                    }
                }
            }
            for (rect, color) in decorationRects() {
                context.setFillColor(color ?? key.color.cgColor)
                context.fill(rect)
            }
            context.setFillColor(key.color.cgColor)
        }
        guard let stroke = key.stroke else {
            fill()
            (image, contents) = drawn()
            return
        }
        // The stroke follows the letters' outlines, centred on them, inside
        // (clipped to them) or outside (clipped away from them), as a
        // shape's does; the fill goes under it.
        let pieces = CGMutablePath()
        for line in lines { Self.addOutlines(of: line, within: characters, at: baseline(line), to: pieces) }
        // Fonts build letters from overlapping contours (a variable font's
        // "A" is its legs and a crossbar), so stroking them as they come
        // draws the edges hidden inside the letter. Merged into the area the
        // fill covers, only the outer edge is stroked, as Figma does, and
        // letters set tight enough to touch share one outline.
        let outlines = pieces.normalized(using: .winding)
        context.setStrokeColor(stroke.color.cgColor)
        context.setLineJoin(stroke.join.cg)
        context.setMiterLimit(4)
        func strokeOutlines(_ width: Double) {
            context.setLineWidth(width)
            context.addPath(outlines)
            context.strokePath()
        }
        switch stroke.alignment {
        case .center:
            fill()
            strokeOutlines(stroke.width)
        case .inside:
            fill()
            context.saveGState()
            context.addPath(outlines)
            context.clip()
            strokeOutlines(stroke.width * 2)
            context.restoreGState()
        case .outside:
            context.saveGState()
            context.addRect(CGRect(x: 0, y: 0, width: total.width, height: total.height))
            context.addPath(outlines)
            context.clip(using: .evenOdd)
            strokeOutlines(stroke.width * 2)
            context.restoreGState()
            fill()
        }
        (image, contents) = drawn()
    }

    /// A gradient across `box` (the text's own, in the picture's space, y
    /// up), its points given from the box's top-left with y down.
    private static func draw(_ fill: TextGradient, over box: CGRect, in context: CGContext) {
        let g = fill.gradient
        let stops = g.stops.sorted { $0.position < $1.position }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let made = CGGradient(colorsSpace: space, colors: stops.map(\.color.cgColor) as CFArray,
                                    locations: stops.map { CGFloat($0.position) }) else { return }
        func point(_ p: Vec2) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: box.maxY - p.y * box.height) }
        let from = point(g.start), to = point(g.end)
        let reach = hypot(to.x - from.x, to.y - from.y)
        let turn = atan2(to.y - from.y, to.x - from.x)
        let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch fill.kind {
        case .linear:
            context.drawLinearGradient(made, start: from, end: to, options: all)
        case .radial, .diamond:
            // An oval is a circle drawn in a space squeezed across its line.
            context.saveGState()
            context.translateBy(x: from.x, y: from.y)
            context.rotate(by: turn)
            context.scaleBy(x: 1, y: g.aspect)
            context.drawRadialGradient(made, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: reach, options: all)
            context.restoreGState()
        case .angular:
            // Clockwise on screen from its line; the picture's y runs up.
            context.saveGState()
            context.translateBy(x: from.x, y: from.y)
            context.rotate(by: turn)
            context.scaleBy(x: 1, y: -1)
            CGContextDrawConicGradient(context, made, .zero, 0)
            context.restoreGState()
        }
    }

    /// The glyphs of a run that draw `characters` (UTF-16 units of the whole
    /// text), as runs of neighbouring glyphs.
    private static func glyphRanges(of run: CTRun, in line: PositionedLine, within characters: NSRange) -> [CFRange] {
        let count = CTRunGetGlyphCount(run)
        var indices = [CFIndex](repeating: 0, count: count)
        CTRunGetStringIndices(run, CFRange(), &indices)
        var ranges: [CFRange] = []
        var start: Int?
        for i in 0...count {
            let inside = i < count && NSLocationInRange(line.paragraphStart + indices[i], characters)
            if inside, start == nil { start = i }
            if !inside, let s = start {
                ranges.append(CFRange(location: s, length: i - s))
                start = nil
            }
        }
        return ranges
    }

    /// Every glyph of a set line (or those drawing `characters`) as an
    /// outline, placed from its baseline's start, in the picture's own
    /// coordinates (y up).
    private static func addOutlines(of line: PositionedLine, within characters: NSRange?, at origin: CGPoint,
                                    to path: CGMutablePath) {
        addOutlines(of: line.line, within: characters, paragraphStart: line.paragraphStart, at: origin, to: path)
    }

    private static func addOutlines(of line: CTLine, within characters: NSRange? = nil, paragraphStart: Int = 0, at origin: CGPoint,
                                    to path: CGMutablePath) {
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let font = value as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetStringIndices(run, CFRange(), &indices)
            for (i, (glyph, position)) in zip(glyphs, positions).enumerated() {
                if let characters, !NSLocationInRange(paragraphStart + indices[i], characters) { continue }
                var matrix = CTFontGetMatrix(font)
                guard let outline = CTFontCreatePathForGlyph(font, glyph, &matrix) else { continue }
                path.addPath(outline, transform: CGAffineTransform(translationX: origin.x + position.x, y: origin.y + position.y))
            }
        }
    }
}
