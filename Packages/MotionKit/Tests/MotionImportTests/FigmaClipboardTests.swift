import Foundation
import AppKit
import Compression
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionImport

/// Figma's own copy, read without the plugin. The copies here are made in
/// the test, in Figma's format (Kiwi, a schema and a message, deflated, in
/// HTML) with a small schema of only the fields Twine reads: Twine reads
/// every field by the name the copy's own schema gives it, so a copy with
/// fewer fields reads the same way as Figma's.
@Suite struct FigmaClipboardTests {
    // MARK: Pasting

    @Test func aCopyBecomesLayers() throws {
        var copy = Copy()
        let frame = copy.node("FRAME", name: "Card", parent: copy.page, size: (320, 200), at: (1000, 500), fields: [
            ("fillPaints", .list([solid(1, 1, 1)])), ("frameMaskDisabled", .bool(false)), ("cornerRadius", .float(12)),
        ])
        copy.node("ROUNDED_RECTANGLE", name: "Box", parent: frame, size: (100, 50), at: (10, 20), fields: [
            ("fillPaints", .list([solid(1, 0, 0)])), ("cornerRadius", .float(8)),
            ("effects", .list([.message([("type", .name("DROP_SHADOW")), ("radius", .float(4)), ("visible", .bool(true)),
                                         ("color", color(0, 0, 0, 0.5)), ("offset", vector(0, 2))])])),
        ])
        let group = copy.node("FRAME", name: "Pair", parent: frame, size: (40, 40), at: (200, 20), fields: [("resizeToFit", .bool(true))])
        copy.node("ELLIPSE", name: "Dot", parent: group, size: (40, 40), at: (0, 0), fields: [("fillPaints", .list([solid(0, 0, 1)]))])
        // A triangle: three points, three straight segments, one region.
        let triangle = copy.blob(network(points: [(0, 0), (60, 0), (30, 40)], segments: [(0, 1), (1, 2), (2, 0)], regions: [[0, 1, 2]]))
        copy.node("VECTOR", name: "Triangle", parent: frame, size: (60, 40), at: (10, 100), fields: [
            ("fillPaints", .list([solid(0, 1, 0)])),
            ("vectorData", .message([("vectorNetworkBlob", .uint(triangle)), ("normalizedSize", vector(60, 40))])),
        ])
        copy.node("TEXT", name: "Title", parent: frame, size: (200, 30), at: (100, 100), fields: text("Hello") + [
            ("fillPaints", .list([solid(0, 0, 0)])),
        ])
        // A stretch painted twice over: it comes in as Figma's letter outlines.
        let letter = copy.blob(commands([(1, [0, 0]), (2, [0.5, 0]), (2, [0.5, 0.7]), (0, [])]))
        copy.node("TEXT", name: "Mixed", parent: frame, size: (200, 30), at: (100, 150), fields: text("Hi") + [
            ("fillPaints", .list([solid(0, 0, 0)])),
            ("textData", .message([("characters", .string("Hi")), ("characterStyleIDs", .list([.uint(0), .uint(1)])),
                                   ("styleOverrideTable", .list([.message([("styleID", .uint(1)), ("fillPaints", .list([solid(1, 0, 0), solid(1, 0, 0)]))])]))])),
            ("derivedTextData", .message([("glyphs", .list([
                .message([("commandsBlob", .uint(letter)), ("position", vector(0, 20)), ("fontSize", .float(20)), ("styleID", .uint(0))]),
                .message([("commandsBlob", .uint(letter)), ("position", vector(12, 20)), ("fontSize", .float(20)), ("styleID", .uint(1))]),
            ]))])),
        ])
        copy.node("STAR", name: "Star", parent: frame, size: (30, 30), at: (280, 160), fields: [
            ("count", .uint(6)), ("starInnerScale", .float(0.5)), ("fillPaints", .list([solid(1, 1, 0)])),
        ])
        // Stretches of other weights and colours, a list and italics: still a text.
        copy.node("TEXT", name: "Styled", parent: frame, size: (200, 60), at: (100, 180), fields: [
            ("fontSize", .float(24)),
            ("fillPaints", .list([solid(0, 0, 0)])), ("textDecoration", .string("UNDERLINE")), ("paragraphSpacing", .float(6)),
            ("fontName", .message([("family", .string("Inter")), ("style", .string("Italic"))])),
            ("textData", .message([("characters", .string("One\nTwo")),
                                   ("characterStyleIDs", .list([.uint(0), .uint(1), .uint(1)])),
                                   ("styleOverrideTable", .list([.message([
                                       ("styleID", .uint(1)), ("fillPaints", .list([solid(1, 0, 0)])), ("fontSize", .float(40)),
                                       ("fontName", .message([("family", .string("Inter")), ("style", .string("Bold"))]))])])),
                                   ("lines", .list([.message([("lineType", .string("ORDERED_LIST")), ("indentationLevel", .uint(1))]),
                                                    .message([("lineType", .string("ORDERED_LIST")), ("indentationLevel", .uint(1))])]))])),
        ])

        let read = try FigmaClipboard.read(html: copy.html())
        let r = try FigmaImport.read(read.payload)
        let card = try #require(r.layers.first)
        #expect(r.layers.count == 1 && card.isFrame && card.name == "Card" && card.size == Size2(320, 200))
        #expect(r.bounds == Box(minX: 1000, minY: 500, maxX: 1320, maxY: 700))
        #expect(card.children.map(\.name) == ["Box", "Pair", "Triangle", "Title", "Mixed", "Star", "Styled"])
        let box = card.children[0]
        #expect(box.look?.geometry == .rectangle(cornerRadii: CornerRadii(all: 8)) && box.transform.position == Vec2(60, 45))
        #expect(box.look?.fills.first?.paint == .solid(RGBA(1, 0, 0, 1)) && box.effects.count == 1)
        #expect(card.children[1].isGroup && card.children[1].children.first?.name == "Dot")
        guard case .path(let path)? = card.children[2].look?.geometry else { Issue.record("triangle is not a path"); return }
        #expect(path.subpaths.count == 1 && path.subpaths[0].points.count == 3 && path.subpaths[0].isClosed)
        #expect(card.children[2].size == Size2(60, 40) && card.children[2].transform.position == Vec2(40, 120))
        guard case .text(let title) = card.children[3].content else { Issue.record("title is not text"); return }
        #expect(title.text == "Hello" && title.fontFamily == "Inter" && title.fontWeight == 600 && title.fontSize == 24)
        // The two styles' letters, each its own colour.
        let mixed = card.children[4]
        #expect(mixed.isGroup && mixed.children.count == 2)
        #expect(mixed.children.map { $0.look?.fills.first?.paint } == [.solid(RGBA(0, 0, 0, 1)), .solid(RGBA(1, 0, 0, 1))])
        #expect(card.children[5].look?.geometry == .star(points: 6, innerRadius: 0.5, cornerRadius: 0))
        guard case .text(let styled) = card.children[6].content else { Issue.record("styled is not text"); return }
        let more = styled.more
        #expect(more.italic && more.underline && more.paragraphSpacing == 6 && more.marks == [ParagraphMark(kind: .numbers)])
        #expect(more.runs == [TextRun(start: 1, length: 2, fontWeight: 700, fontSize: 40, color: RGBA(1, 0, 0, 1), italic: false)])
    }

    /// Figma leaves a fixed box's resize setting out of the copy, and may
    /// set its words from the bottom: Twine's box hugs them there.
    @Test func wordsAtTheBottomOfAFixedBoxStayThere() throws {
        var copy = Copy()
        copy.node("TEXT", name: "Low", parent: copy.page, size: (200, 100), at: (0, 0), fields: [
            ("fontSize", .float(20)), ("fillPaints", .list([solid(0, 0, 0)])), ("textAlignVertical", .string("BOTTOM")),
            ("fontName", .message([("family", .string("Helvetica")), ("style", .string("Regular"))])),
            ("textData", .message([("characters", .string("Hi"))])),
        ])
        let r = try FigmaImport.read(try FigmaClipboard.read(html: copy.html()).payload)
        let low = try #require(r.layers.first)
        guard case .text = low.content else { Issue.record("not text"); return }
        #expect(low.size.height < 40)
        // Its bottom edge is the box's.
        #expect(abs(low.transform.position.y - low.transform.anchor.y + low.size.height - 100) < 0.5)
    }

    @Test func anInstanceIsItsComponentWithItsOverrides() throws {
        var copy = Copy()
        let symbol = copy.node("SYMBOL", name: "Button", parent: copy.internalCanvas, size: (120, 40), at: (0, 0), fields: [
            ("fillPaints", .list([solid(0, 0, 1)])),
        ])
        let label = copy.node("TEXT", name: "Label", parent: symbol, size: (100, 20), at: (10, 10), fields: text("Buy") + [
            ("fillPaints", .list([solid(1, 1, 1)])),
        ])
        copy.node("INSTANCE", name: "Button", parent: copy.page, size: (120, 40), at: (50, 60), fields: [
            ("fillPaints", .list([solid(0, 0, 1)])),
            ("symbolData", .message([("symbolID", guid(symbol)), ("symbolOverrides", .list([
                .message([("guidPath", .message([("guids", .list([guid(label)]))])), ("textData", .message([("characters", .string("Sell"))]))]),
            ]))])),
        ])
        let r = try FigmaImport.read(FigmaClipboard.read(html: copy.html()).payload)
        let button = try #require(r.layers.first)
        #expect(r.layers.count == 1, "the main component, on the internal canvas, is not pasted itself")
        #expect(button.isFrame && button.transform.position == Vec2(110, 80))
        guard case .text(let t)? = button.children.first?.content else { Issue.record("the label is not text"); return }
        #expect(t.text == "Sell" && button.children.first?.transform.position == Vec2(60, 20))
    }

    @Test func picturesComeInTheCopyOrAsFigmasLinks() throws {
        var copy = Copy()
        let png = try #require(Self.onePixelPNG)
        let carried = copy.blob([UInt8](png))
        func picture(_ hash: UInt8, blob: UInt64? = nil) -> KV {
            var image: [(String, KV)] = [("hash", .bytes([UInt8](repeating: hash, count: 20)))]
            if let blob { image.append(("dataBlob", .uint(blob))) }
            return .message([("type", .name("IMAGE")), ("image", .message(image)), ("imageScaleMode", .name("FILL"))])
        }
        copy.node("ROUNDED_RECTANGLE", name: "Linked", parent: copy.page, size: (10, 10), at: (0, 0), fields: [("fillPaints", .list([picture(0xAA)]))])
        copy.node("ROUNDED_RECTANGLE", name: "Carried", parent: copy.page, size: (10, 10), at: (20, 0), fields: [("fillPaints", .list([picture(0xBB, blob: carried)]))])
        copy.node("ROUNDED_RECTANGLE", name: "Elsewhere", parent: copy.page, size: (10, 10), at: (40, 0), fields: [("fillPaints", .list([picture(0xCC)]))])
        let aa = String(repeating: "aa", count: 20), bb = String(repeating: "bb", count: 20), cc = String(repeating: "cc", count: 20)
        copy.imageLinks = [aa: "https://s3-alpha-sig.figma.com/img/aa?Expires=1", cc: "https://example.com/cc.png"]
        let read = try FigmaClipboard.read(html: copy.html())
        #expect(read.pictureLinks.keys.sorted() == [aa], "only Figma's own links are kept")
        #expect(read.payload.images.keys.sorted() == [bb])
        let r = try FigmaImport.read(read.payload, pictures: [aa: png])
        #expect(r.media.count == 1, "one picture, used by both layers that have it")
        #expect(r.layers[0].picture != nil && r.layers[1].picture != nil && r.layers[2].picture == nil)
    }

    @Test func zstdUnpacks() throws {
        let frame: [UInt8] = [0x28, 0xb5, 0x2f, 0xfd, 0x04, 0x58, 0x89, 0x00, 0x00, 0x54, 0x77, 0x69, 0x6e, 0x65, 0x20, 0x72, 0x65,
                              0x61, 0x64, 0x73, 0x20, 0x46, 0x69, 0x67, 0x6d, 0x61, 0x35, 0xac, 0x25, 0xef]
        #expect(try FigmaClipboard.unpack(frame) == Array("Twine reads Figma".utf8))
        #expect(throws: FigmaClipboard.ReadError.unreadable) { try FigmaClipboard.unpack(Array(frame.prefix(20))) }
    }

    // MARK: What anyone could put on the clipboard

    @Test func brokenCopiesAreRefusedNotRead() throws {
        var copy = Copy()
        copy.node("ROUNDED_RECTANGLE", name: "Box", parent: copy.page, size: (10, 10), at: (0, 0), fields: [])
        let html = copy.html()
        #expect(throws: FigmaClipboard.ReadError.notACopy) { try FigmaClipboard.read(html: "<p>hello</p>") }
        // Cut short, garbled, or claiming more than it holds.
        let buffer = copy.buffer()
        for bad in [Array(buffer.prefix(buffer.count - 9)), buffer.map { $0 ^ 0x5A }, Array(buffer.prefix(12)) + [0xFF, 0xFF, 0xFF, 0x7F]] {
            #expect(throws: FigmaClipboard.ReadError.unreadable) { try FigmaClipboard.read(html: Copy.wrap(bad, meta: "{}")) }
        }
        // A list claiming a billion items in a few bytes.
        var r = Kiwi.Reader([0x80, 0x94, 0xEB, 0xDC, 0x03, 0x00])
        #expect(throws: Kiwi.ReadError.truncated) { try r.count() }
        #expect(try FigmaClipboard.read(html: html).payload.nodes.count == 1)
    }

    @Test func nestingIsHeld() throws {
        // A text style table holding a text style table, and so on, past
        // what any copy has.
        var value: KV = .message([("name", .string("deep"))])
        for _ in 0..<(Kiwi.maxDepth + 2) { value = .message([("textData", .message([("styleOverrideTable", .list([value]))]))]) }
        var copy = Copy()
        copy.raw.append(value)
        #expect(throws: FigmaClipboard.ReadError.unreadable) { try FigmaClipboard.read(html: copy.html()) }
    }

    @Test func pathCommandsBecomePathData() {
        let d = FigmaScene.pathData(commands([(0, []), (1, [1, 2]), (4, [1, 2, 3, 4, 5, 6]), (3, [7, 8, 9, 10]), (0, [])])) { Vec2($0, $1) }
        #expect(d == "M1.0000 2.0000C1.0000 2.0000 3.0000 4.0000 5.0000 6.0000Q7.0000 8.0000 9.0000 10.0000Z")
    }

    // MARK: Making copies

    private static var onePixelPNG: Data? {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32)
        return rep?.representation(using: .png, properties: [:])
    }
}

/// A value to write in Kiwi: messages list their fields by name, in order.
indirect enum KV {
    case bool(Bool), uint(UInt64), int(Int64), float(Double), string(String), bytes([UInt8])
    case list([KV]), message([(String, KV)]), name(String)
}

private func solid(_ r: Double, _ g: Double, _ b: Double) -> KV {
    .message([("type", .name("SOLID")), ("color", color(r, g, b, 1)), ("opacity", .float(1)), ("visible", .bool(true))])
}

private func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> KV {
    .message([("r", .float(r)), ("g", .float(g)), ("b", .float(b)), ("a", .float(a))])
}

private func vector(_ x: Double, _ y: Double) -> KV { .message([("x", .float(x)), ("y", .float(y))]) }

private func guid(_ id: UInt64) -> KV { .message([("sessionID", .uint(1)), ("localID", .uint(id))]) }

private func text(_ characters: String) -> [(String, KV)] {
    [("fontName", .message([("family", .string("Inter")), ("style", .string("Semi Bold"))])), ("fontSize", .float(24)),
     ("textData", .message([("characters", .string(characters))]))]
}

/// Figma's path commands: a command byte, then its points as floats.
private func commands(_ list: [(UInt8, [Float])]) -> [UInt8] {
    var out: [UInt8] = []
    for (command, values) in list {
        out.append(command)
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { out += $0 } }
    }
    return out
}

/// A vector network with no handles: points, segments by point, regions
/// as loops of segments (non-zero winding).
private func network(points: [(Float, Float)], segments: [(UInt32, UInt32)], regions: [[UInt32]]) -> [UInt8] {
    var out: [UInt8] = []
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out += $0 } }
    func f32(_ v: Float) { u32(v.bitPattern) }
    u32(UInt32(points.count)); u32(UInt32(segments.count)); u32(UInt32(regions.count))
    for p in points { u32(0); f32(p.0); f32(p.1) }
    for s in segments { u32(0); u32(s.0); f32(0); f32(0); u32(s.1); f32(0); f32(0) }
    for r in regions {
        u32(1)
        u32(1)
        u32(UInt32(r.count))
        for s in r { u32(s) }
    }
    return out
}

/// A copy being made: a document with the page's canvas and Figma's
/// internal one, nodes added to them, and blobs.
private struct Copy {
    var raw: [KV] = []
    var blobs: [[UInt8]] = []
    var imageLinks: [String: String] = [:]
    private var next: UInt64 = 10
    let page: UInt64 = 2
    let internalCanvas: UInt64 = 3

    init() {
        raw = [
            .message([("guid", guid(1)), ("type", .name("DOCUMENT")), ("name", .string("Document"))]),
            .message([("guid", guid(2)), ("parentIndex", parent(1, 0)), ("type", .name("CANVAS")), ("name", .string("Page 1"))]),
            .message([("guid", guid(3)), ("parentIndex", parent(1, 1)), ("type", .name("CANVAS")), ("name", .string("Internal Only Canvas")),
                      ("internalOnly", .bool(true))]),
        ]
    }

    private func parent(_ id: UInt64, _ place: Int) -> KV {
        // Places sort as strings, as Figma's do.
        .message([("guid", guid(id)), ("position", .string(String(UnicodeScalar(UInt8(33 + place)))))])
    }

    @discardableResult
    mutating func node(_ type: String, name: String, parent id: UInt64, size: (Double, Double), at: (Double, Double),
                       fields: [(String, KV)]) -> UInt64 {
        next += 1
        let siblings = raw.filter { if case .message(let f) = $0, case .message(let p)? = f.first(where: { $0.0 == "parentIndex" })?.1,
                                       case .message(let g)? = p.first?.1, case .uint(let l)? = g.last?.1 { return l == id }
                                       return false }.count
        raw.append(.message([("guid", guid(next)), ("parentIndex", parent(id, siblings)), ("type", .name(type)), ("name", .string(name)),
                             ("size", vector(size.0, size.1)),
                             ("transform", .message([("m00", .float(1)), ("m01", .float(0)), ("m02", .float(at.0)),
                                                     ("m10", .float(0)), ("m11", .float(1)), ("m12", .float(at.1))]))] + fields))
        return next
    }

    mutating func blob(_ bytes: [UInt8]) -> UInt64 {
        blobs.append(bytes)
        return UInt64(blobs.count - 1)
    }

    func buffer() -> [UInt8] {
        let schema = TestSchema()
        let message: KV = .message([("nodeChanges", .list(raw)), ("blobs", .list(blobs.map { .message([("bytes", .bytes($0))]) }))])
        var out = Array("fig-kiwi".utf8)
        withUnsafeBytes(of: UInt32(110).littleEndian) { out += $0 }
        for chunk in [schema.encoded, schema.encode(message, as: "Message")] {
            let packed = deflate(chunk)
            withUnsafeBytes(of: UInt32(packed.count).littleEndian) { out += $0 }
            out += packed
        }
        return out
    }

    func html() -> String {
        let meta = (try? JSONSerialization.data(withJSONObject: ["fileKey": "test", "imageHashes": imageLinks]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return Self.wrap(buffer(), meta: meta)
    }

    static func wrap(_ buffer: [UInt8], meta: String) -> String {
        let m = Data(meta.utf8).base64EncodedString(), b = Data(buffer).base64EncodedString()
        return "<meta charset=\"utf-8\"><span data-metadata=\"<!--(figmeta)\(m)(/figmeta)-->\"></span>"
            + "<span data-buffer=\"<!--(figma)\(b)(/figma)-->\"></span>"
    }

    private func deflate(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: bytes.count + 1024)
        let n = compression_encode_buffer(&out, out.count, bytes, bytes.count, nil, COMPRESSION_ZLIB)
        return Array(out.prefix(n))
    }
}

/// The fields of Figma's schema that Twine reads, written as Kiwi writes a
/// schema, with an encoder for values of it.
private struct TestSchema {
    enum Kind: UInt8 { case enumeration = 0, structure = 1, message = 2 }
    struct Def { var name: String; var kind: Kind; var fields: [(name: String, type: String, array: Bool)] }

    let defs: [Def] = [
        Def(name: "NodeType", kind: .enumeration, fields: ["DOCUMENT", "CANVAS", "FRAME", "ROUNDED_RECTANGLE", "ELLIPSE", "VECTOR", "TEXT",
                                                         "SYMBOL", "INSTANCE", "STAR"].map { ($0, "", false) }),
        Def(name: "PaintType", kind: .enumeration, fields: ["SOLID", "IMAGE"].map { ($0, "", false) }),
        Def(name: "ImageScaleMode", kind: .enumeration, fields: ["STRETCH", "FILL"].map { ($0, "", false) }),
        Def(name: "EffectType", kind: .enumeration, fields: ["DROP_SHADOW"].map { ($0, "", false) }),
        Def(name: "GUID", kind: .structure, fields: [("sessionID", "uint", false), ("localID", "uint", false)]),
        Def(name: "ParentIndex", kind: .structure, fields: [("guid", "GUID", false), ("position", "string", false)]),
        Def(name: "Vector", kind: .structure, fields: [("x", "float", false), ("y", "float", false)]),
        Def(name: "Color", kind: .structure, fields: ["r", "g", "b", "a"].map { ($0, "float", false) }),
        Def(name: "Matrix", kind: .structure, fields: ["m00", "m01", "m02", "m10", "m11", "m12"].map { ($0, "float", false) }),
        Def(name: "Image", kind: .message, fields: [("hash", "byte", true), ("dataBlob", "uint", false)]),
        Def(name: "Paint", kind: .message, fields: [("type", "PaintType", false), ("color", "Color", false), ("opacity", "float", false),
                                                   ("visible", "bool", false), ("image", "Image", false),
                                                   ("imageScaleMode", "ImageScaleMode", false)]),
        Def(name: "Effect", kind: .message, fields: [("type", "EffectType", false), ("color", "Color", false), ("offset", "Vector", false),
                                                    ("radius", "float", false), ("visible", "bool", false)]),
        Def(name: "FontName", kind: .message, fields: [("family", "string", false), ("style", "string", false)]),
        Def(name: "Glyph", kind: .message, fields: [("commandsBlob", "uint", false), ("position", "Vector", false),
                                                   ("fontSize", "float", false), ("styleID", "uint", false)]),
        Def(name: "DerivedTextData", kind: .message, fields: [("glyphs", "Glyph", true)]),
        Def(name: "TextData", kind: .message, fields: [("characters", "string", false), ("characterStyleIDs", "uint", true),
                                                      ("styleOverrideTable", "NodeChange", true), ("lines", "TextLine", true)]),
        Def(name: "TextLine", kind: .message, fields: [("lineType", "string", false), ("indentationLevel", "uint", false)]),
        Def(name: "VectorData", kind: .message, fields: [("vectorNetworkBlob", "uint", false), ("normalizedSize", "Vector", false)]),
        Def(name: "GUIDPath", kind: .message, fields: [("guids", "GUID", true)]),
        Def(name: "SymbolData", kind: .message, fields: [("symbolID", "GUID", false), ("symbolOverrides", "NodeChange", true)]),
        Def(name: "NodeChange", kind: .message, fields: [
            ("guid", "GUID", false), ("parentIndex", "ParentIndex", false), ("type", "NodeType", false), ("name", "string", false),
            ("size", "Vector", false), ("transform", "Matrix", false), ("fillPaints", "Paint", true), ("effects", "Effect", true),
            ("resizeToFit", "bool", false), ("frameMaskDisabled", "bool", false), ("cornerRadius", "float", false),
            ("fontName", "FontName", false), ("fontSize", "float", false), ("textData", "TextData", false),
            ("derivedTextData", "DerivedTextData", false), ("vectorData", "VectorData", false), ("symbolData", "SymbolData", false),
            ("guidPath", "GUIDPath", false), ("internalOnly", "bool", false), ("count", "uint", false),
            ("starInnerScale", "float", false), ("styleID", "uint", false),
            ("textDecoration", "string", false), ("paragraphSpacing", "float", false), ("textAlignVertical", "string", false),
        ]),
        Def(name: "Blob", kind: .message, fields: [("bytes", "byte", true)]),
        Def(name: "Message", kind: .message, fields: [("nodeChanges", "NodeChange", true), ("blobs", "Blob", true)]),
    ]

    private static let builtIn = ["bool": -1, "byte": -2, "int": -3, "uint": -4, "float": -5, "string": -6]

    private func type(_ name: String) -> Int { Self.builtIn[name] ?? defs.firstIndex { $0.name == name }! }

    var encoded: [UInt8] {
        var w = Writer()
        w.uint(UInt64(defs.count))
        for d in defs {
            w.string(d.name)
            w.bytes.append(d.kind.rawValue)
            w.uint(UInt64(d.fields.count))
            for (i, f) in d.fields.enumerated() {
                w.string(f.name)
                w.int(d.kind == .enumeration ? 0 : Int64(type(f.type)))
                w.bytes.append(f.array ? 1 : 0)
                w.uint(UInt64(d.kind == .enumeration ? i : i + 1))
            }
        }
        return w.bytes
    }

    func encode(_ value: KV, as root: String) -> [UInt8] {
        var w = Writer()
        write(value, type: type(root), into: &w)
        return w.bytes
    }

    private func write(_ value: KV, type t: Int, into w: inout Writer) {
        switch (t, value) {
        case (-1, .bool(let v)): w.bytes.append(v ? 1 : 0)
        case (-2, .uint(let v)): w.bytes.append(UInt8(v))
        case (-3, .int(let v)): w.int(v)
        case (-4, .uint(let v)): w.uint(v)
        case (-5, .float(let v)): w.float(Float(v))
        case (-6, .string(let v)): w.string(v)
        case (_, .name(let v)):
            w.uint(UInt64(defs[t].fields.firstIndex { $0.name == v }!))
        case (_, .message(let fields)) where defs[t].kind == .structure:
            for f in defs[t].fields {
                let v = fields.first { $0.0 == f.name }?.1
                write(v ?? Self.zero(f.type), type: type(f.type), into: &w)
            }
        case (_, .message(let fields)):
            for (name, v) in fields {
                guard let i = defs[t].fields.firstIndex(where: { $0.name == name }) else { fatalError("no field \(name)") }
                let f = defs[t].fields[i]
                w.uint(UInt64(i + 1))
                switch v {
                case .bytes(let b) where f.array && f.type == "byte":
                    w.uint(UInt64(b.count))
                    w.bytes += b
                case .list(let items):
                    w.uint(UInt64(items.count))
                    for item in items { write(item, type: type(f.type), into: &w) }
                default:
                    write(v, type: type(f.type), into: &w)
                }
            }
            w.uint(0)
        default:
            fatalError("cannot write \(value) as type \(t)")
        }
    }

    private static func zero(_ type: String) -> KV {
        switch type {
        case "float": .float(0)
        case "string": .string("")
        case "bool": .bool(false)
        default: .uint(0)
        }
    }
}

/// Kiwi's writing, the reverse of `Kiwi.Reader`.
private struct Writer {
    var bytes: [UInt8] = []

    mutating func uint(_ v: UInt64) {
        var v = v
        repeat {
            var b = UInt8(v & 127)
            v >>= 7
            if v != 0 { b |= 128 }
            bytes.append(b)
        } while v != 0
    }

    mutating func int(_ v: Int64) { uint(UInt64(bitPattern: (v << 1) ^ (v >> 63)) & 0xFFFF_FFFF) }

    mutating func float(_ v: Float) {
        var bits = v.bitPattern
        if bits == 0 { bytes.append(0); return }
        bits = (bits >> 23) | (bits << 9)
        bytes += [UInt8(bits & 255), UInt8(bits >> 8 & 255), UInt8(bits >> 16 & 255), UInt8(bits >> 24 & 255)]
    }

    mutating func string(_ s: String) { bytes += Array(s.utf8) + [0] }
}
