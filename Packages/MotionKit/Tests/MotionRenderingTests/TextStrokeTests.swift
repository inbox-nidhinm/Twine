import Foundation
import Testing
import CoreGraphics
import MotionModel
import MotionEvaluation
@testable import MotionRendering

/// A text's stroke follows the outer edge of what its fill covers, never
/// the contours a font overlaps inside its letters.
struct TextStrokeTests {
    /// Each pixel's alpha, 0 to 255, row by row from the top.
    private func alphas(_ image: CGImage) -> [[UInt8]] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<h).map { y in (0..<w).map { x in bytes[(y * w + x) * 4 + 3] } }
    }

    private func image(_ text: String, spacing: Double, showsFill: Bool, strokeColor: RGBA) throws -> [[UInt8]] {
        let style = TextStyle(fontFamily: "SF Pro", fontWeight: 900, fontSize: 200, alignment: .left,
                              letterSpacing: spacing, lineHeight: nil)
        let key = TextImage.Key(text: text, style: style, color: RGBA(0, 0, 0, 1), width: nil, scale: 1,
                                showsFill: showsFill,
                                stroke: ResolvedTextStroke(color: strokeColor, width: 2, alignment: .center, join: .miter))
        return alphas(try #require(TextImage(key).image))
    }

    /// Letters set so tight they overlap: each one's own contours cross
    /// inside the other. The centred stroke must leave the inside of the
    /// filled area alone, as it does in Figma.
    @Test func theStrokeFollowsOnlyTheOuterEdge() throws {
        // The fill, with an invisible stroke of the same width so both
        // pictures have the same margin and line up pixel for pixel.
        let fill = try image("OOO", spacing: -70, showsFill: true, strokeColor: RGBA(0, 0, 0, 0))
        let stroke = try image("OOO", spacing: -70, showsFill: false, strokeColor: RGBA(1, 0, 0, 1))
        #expect(fill.count == stroke.count && fill.first?.count == stroke.first?.count)
        let h = fill.count, w = fill[0].count, reach = 4
        var deep = 0, crossed = 0, stroked = 0
        for y in reach..<(h - reach) {
            for x in reach..<(w - reach) {
                if stroke[y][x] > 0 { stroked += 1 }
                // Deep inside: every pixel around is fully covered.
                var inside = true
                for dy in -reach...reach where inside {
                    for dx in -reach...reach where fill[y + dy][x + dx] < 255 { inside = false; break }
                }
                guard inside else { continue }
                deep += 1
                if stroke[y][x] > 0 { crossed += 1 }
            }
        }
        #expect(deep > 1000 && stroked > 1000)
        #expect(crossed == 0)
    }
}
