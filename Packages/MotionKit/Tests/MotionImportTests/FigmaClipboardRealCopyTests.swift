import Foundation
import AppKit
import Testing
import MotionModel
import MotionEvaluation
import MotionRendering
@testable import MotionImport

/// A real copy from Figma, when one is given: Figma's format is its own and
/// changes, so this is how to check a new Figma against Twine. Save the
/// clipboard's HTML (`public.html`) to a file and run with
/// `TWINE_FIGMA_HTML=file`; `TWINE_FIGMA_OUT=file.png` draws what Twine made
/// of it (pictures left out, as they are downloaded only in the app).
@Suite struct FigmaClipboardRealCopyTests {
    @Test func aRealCopyReads() throws {
        guard let path = ProcessInfo.processInfo.environment["TWINE_FIGMA_HTML"] else { return }
        let html = try String(contentsOfFile: path, encoding: .utf8)
        #expect(FigmaClipboard.isCopy(html))
        let copy = try FigmaClipboard.read(html: html)
        let r = try FigmaImport.read(copy.payload)
        func outline(_ layers: [Layer], depth: Int) {
            for l in layers.reversed() {
                print(String(repeating: "  ", count: depth) + "\(l.name) \(Int(l.size.width))x\(Int(l.size.height))")
                if depth < 3 { outline(l.children, depth: depth + 1) }
            }
        }
        outline(r.layers, depth: 0)
        print("pictures to download: \(copy.pictureLinks.count), carried: \(copy.payload.images.count)")
        print("warnings: \(r.warnings)")
        print("missing fonts: \(r.missingFonts)")
        guard let out = ProcessInfo.processInfo.environment["TWINE_FIGMA_OUT"] else { return }
        let width = Int(r.bounds.width.rounded()), height = Int(r.bounds.height.rounded())
        let layers = r.layers.map { layer -> Layer in
            var l = layer
            l.transform.position = l.transform.position - Vec2(r.bounds.minX, r.bounds.minY)
            return l
        }
        let project = Project(composition: Composition(width: width, height: height, background: Background(isTransparent: true)),
                              layers: layers)
        let renderer = try #require(OffscreenRenderer(pixelWidth: width, pixelHeight: height))
        let image = try #require(renderer.image(of: evaluate(project, at: 0)))
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    }
}
