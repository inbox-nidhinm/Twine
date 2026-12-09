import Foundation
import MotionModel
import MotionEvaluation

/// Figma's copy, read by Kiwi, made into the plugin's payload: what
/// `FigmaClipboard.read` hands to `FigmaImport`.
///
/// The copy holds every node as a flat list, each naming its parent and its
/// place among its siblings (a string that sorts back to front), with its
/// transform in its parent's space. The selection is what sits on the
/// page's canvas; a second, internal canvas holds what it refers to: the
/// main components of instances, and styles. An instance has no children
/// of its own in the copy: they are its main component's, with the
/// instance's overrides laid over them (`symbolOverrides`, then the sizes
/// and text layouts Figma worked out from them, `derivedSymbolData`), each
/// aimed by a path of ids that steps into nested instances.
///
/// What Figma does not keep as plain values the plugin would have had Figma
/// draw; here nothing can be drawn, so it is rebuilt where it can be (text
/// Twine cannot set comes in as Figma's own letter outlines, vectors as
/// their vector networks) and otherwise left out and said so.
struct FigmaScene {
    typealias Fields = [String: Kiwi.Value]

    /// One override: the path of ids it aims at and the fields it sets.
    private struct Override {
        var path: [String]
        var fields: Fields
    }

    private var nodes: [String: Fields] = [:]
    private var children: [String: [String]] = [:]
    private var canvases: [String] = []
    private let blobs: [[UInt8]]

    /// Pictures the copy carries itself, by Figma's hash.
    private(set) var pictures: [String: Data] = [:]
    /// Every picture a kept paint uses, by Figma's hash.
    private(set) var pictureHashes: Set<String> = []
    private(set) var warnings: [String] = []
    private var warned: Set<String> = []

    /// How deep instances may nest in each other, past any real design.
    static let maxInstanceDepth = 32

    init(message: Kiwi.Value) {
        blobs = message["blobs"]?.list.compactMap { $0["bytes"]?.bytes } ?? []
        var places: [String: [(position: [UInt8], key: String)]] = [:]
        for change in message["nodeChanges"]?.list ?? [] {
            guard let fields = change.fields, let key = Self.key(fields["guid"]) else { continue }
            nodes[key] = fields
            if let parent = fields["parentIndex"], let parentKey = Self.key(parent["guid"]) {
                places[parentKey, default: []].append((Array((parent["position"]?.string ?? "").utf8), key))
            }
            if fields["type"]?.string == "CANVAS", fields["internalOnly"]?.bool != true { canvases.append(key) }
        }
        for (parent, list) in places {
            children[parent] = list.sorted { $0.position.lexicographicallyPrecedes($1.position) }.map(\.key)
        }
    }

    /// The selected layers, back to front.
    mutating func selection() -> [FigmaPayload.Node] {
        var out: [FigmaPayload.Node] = []
        for canvas in canvases {
            for key in children[canvas] ?? [] {
                guard let fields = nodes[key] else { continue }
                if let made = node(fields, parent: .identity, overrides: [], depth: 0) { out.append(made) }
            }
        }
        return out
    }

    // MARK: Ids and overrides

    private static func key(_ guid: Kiwi.Value?) -> String? {
        guard let guid, let session = guid["sessionID"]?.int, let local = guid["localID"]?.int else { return nil }
        return "\(session):\(local)"
    }

    /// The ids an override path may use for a node: its own, and the key
    /// it keeps across library updates.
    private static func ids(of fields: Fields) -> Set<String> {
        Set([key(fields["guid"]), key(fields["overrideKey"])].compactMap { $0 })
    }

    private static func overrides(in list: [Kiwi.Value]) -> [Override] {
        list.compactMap { value in
            guard var fields = value.fields else { return nil }
            let path = fields["guidPath"]?["guids"]?.list.compactMap { key($0) } ?? []
            guard !path.isEmpty else { return nil }
            for k in ["guidPath", "guid", "parentIndex", "overrideKey", "type", "symbolData"] { fields[k] = nil }
            return Override(path: path, fields: fields)
        }
    }

    /// A node with the overrides aimed straight at it laid over it.
    private static func applying(_ overrides: [Override], to fields: Fields) -> Fields {
        let ids = ids(of: fields)
        var out = fields
        for o in overrides where o.path.count == 1 && ids.contains(o.path[0]) {
            for (k, v) in o.fields { out[k] = v }
        }
        return out
    }

    /// The overrides that reach inside a nested instance, with its id taken
    /// off the front of their paths.
    private static func passing(_ overrides: [Override], into fields: Fields) -> [Override] {
        let ids = ids(of: fields)
        return overrides.compactMap { o in
            guard o.path.count > 1, ids.contains(o.path[0]) else { return nil }
            return Override(path: Array(o.path.dropFirst()), fields: o.fields)
        }
    }

    /// A layer's children, back to front, each with the overrides that
    /// reach it: an instance's are its main component's.
    private mutating func childList(of fields: Fields, overrides: [Override], depth: Int) -> [(Fields, [Override])] {
        if fields["type"]?.string == "INSTANCE" {
            let symbolID = Self.key(fields["overriddenSymbolID"]) ?? Self.key(fields["symbolData"]?["symbolID"])
            guard let symbolID, nodes[symbolID] != nil else {
                warn("\(name(fields)) is an instance whose main component was not in the copy, so it came in empty.")
                return []
            }
            guard depth < Self.maxInstanceDepth else { return [] }
            // Its own overrides, then what Figma worked out from them, then
            // those from instances around it, which win.
            let own = Self.overrides(in: fields["symbolData"]?["symbolOverrides"]?.list ?? [])
                + Self.overrides(in: fields["derivedSymbolData"]?.list ?? [])
            let all = own + overrides
            return (children[symbolID] ?? []).compactMap { key in nodes[key].map { ($0, all) } }
        }
        let key = Self.key(fields["guid"]) ?? ""
        return (children[key] ?? []).compactMap { child in nodes[child].map { ($0, overrides) } }
    }

    // MARK: One layer

    private func name(_ fields: Fields) -> String { fields["name"]?.string ?? "A layer" }

    private mutating func warn(_ text: String) {
        if warned.insert(text).inserted { warnings.append(text) }
    }

    /// `overrides` are those aimed at this layer or inside it, from the
    /// instances around it.
    private mutating func node(_ raw: Fields, parent: Affine, overrides: [Override], depth: Int) -> FigmaPayload.Node? {
        let f = Self.applying(overrides, to: raw)
        let type = f["type"]?.string ?? ""
        let local = Self.matrix(f["transform"]) ?? .identity
        let absolute = local.then(parent)
        let size = f["size"]
        var n = FigmaPayload.Node(kind: "", name: name(f), transform: Self.flat(absolute),
                                  width: max(size?["x"]?.double ?? 0, 0), height: max(size?["y"]?.double ?? 0, 0))
        n.visible = f["visible"]?.bool ?? true
        n.locked = f["locked"]?.bool ?? false
        n.opacity = f["opacity"]?.double ?? 1
        n.blend = f["blendMode"]?.string
        if f["mask"]?.bool == true {
            n.isMask = true
            switch f["maskType"]?.string {
            case "OUTLINE": n.maskType = "VECTOR"
            case "LUMINANCE": n.maskType = "LUMINANCE"
            default: n.maskType = f["maskIsOutline"]?.bool == true ? "VECTOR" : "ALPHA"
            }
        }
        n.effects = effects(f, owner: n.name)

        // Children inherit the overrides that reach inside this layer: for an
        // instance, those passing into it; for anything else, all of them.
        let inner = type == "INSTANCE" ? Self.passing(overrides, into: raw) : overrides
        switch type {
        case "FRAME", "SYMBOL", "INSTANCE", "SECTION", "GROUP":
            n.children = childList(of: f, overrides: inner, depth: depth + (type == "INSTANCE" ? 1 : 0)).compactMap {
                node($0.0, parent: absolute, overrides: $0.1, depth: depth + (type == "INSTANCE" ? 1 : 0))
            }
            // Figma keeps a group as a frame that fits its children.
            if type == "GROUP" || (type == "FRAME" && f["resizeToFit"]?.bool == true) {
                n.kind = "group"
            } else {
                n.kind = "frame"
                look(f, into: &n)
                n.radii = radii(f)
                n.smoothing = f["cornerSmoothing"]?.double
                n.clips = type == "SECTION" ? false : !(f["frameMaskDisabled"]?.bool ?? false)
            }
        case "ROUNDED_RECTANGLE", "RECTANGLE":
            n.kind = "rectangle"
            n.radii = radii(f)
            look(f, into: &n)
            n.smoothing = f["cornerSmoothing"]?.double
        case "ELLIPSE":
            n.kind = "ellipse"
            if let arc = f["arcData"] {
                n.arc = FigmaPayload.Arc(start: arc["startingAngle"]?.double ?? 0, end: arc["endingAngle"]?.double ?? 2 * .pi,
                                         inner: arc["innerRadius"]?.double ?? 0)
            }
            look(f, into: &n)
        case "REGULAR_POLYGON":
            n.kind = "polygon"
            n.count = f["count"]?.int ?? 3
            n.radii = [f["cornerRadius"]?.double ?? 0]
            look(f, into: &n)
        case "STAR":
            n.kind = "star"
            n.count = f["count"]?.int ?? 5
            n.inner = f["starInnerScale"]?.double ?? 0.38
            n.radii = [f["cornerRadius"]?.double ?? 0]
            look(f, into: &n)
        case "LINE":
            n.kind = "line"
            look(f, into: &n)
        case "VECTOR":
            return vector(f, base: n)
        case "BOOLEAN_OPERATION":
            if let paths = geometry(f["fillGeometry"]?.list ?? []), !paths.isEmpty {
                n.kind = "vector"
                n.paths = paths
                look(f, into: &n)
            } else {
                // The copy lacks the merged outline: Twine merges the parts.
                n.kind = "boolean"
                n.op = f["booleanOperation"]?.string ?? "UNION"
                n.children = childList(of: f, overrides: inner, depth: depth).compactMap {
                    node($0.0, parent: absolute, overrides: $0.1, depth: depth)
                }
                look(f, into: &n)
            }
        case "TEXT":
            return text(f, base: n)
        default:
            warn("\(n.name) is a kind of layer Twine cannot paste from Figma's copy, and was left out.")
            return nil
        }
        return n
    }

    private static func matrix(_ v: Kiwi.Value?) -> Affine? {
        guard let v else { return nil }
        return Affine(a: v["m00"]?.double ?? 1, b: v["m10"]?.double ?? 0, c: v["m01"]?.double ?? 0,
                      d: v["m11"]?.double ?? 1, tx: v["m02"]?.double ?? 0, ty: v["m12"]?.double ?? 0)
    }

    private static func flat(_ t: Affine) -> [Double] { [t.a, t.b, t.c, t.d, t.tx, t.ty] }

    private func radii(_ f: Fields) -> [Double] {
        if f["rectangleCornerRadiiIndependent"]?.bool == true {
            return ["rectangleTopLeftCornerRadius", "rectangleTopRightCornerRadius", "rectangleBottomRightCornerRadius",
                    "rectangleBottomLeftCornerRadius"].map { f[$0]?.double ?? 0 }
        }
        return [f["cornerRadius"]?.double ?? 0]
    }

    // MARK: Look

    private mutating func look(_ f: Fields, into n: inout FigmaPayload.Node) {
        n.fills = paints(f["fillPaints"]?.list ?? [], owner: n.name, blends: f["type"]?.string != "TEXT")
        let strokes = paints(f["strokePaints"]?.list ?? [], owner: n.name)
        guard !strokes.isEmpty else { return }
        n.strokes = strokes
        n.strokeWeight = f["strokeWeight"]?.double ?? 1
        if f["borderStrokeWeightsIndependent"]?.bool == true {
            n.strokeSides = ["borderTopWeight", "borderRightWeight", "borderBottomWeight", "borderLeftWeight"]
                .map { f[$0]?.double ?? n.strokeWeight ?? 0 }
        }
        n.strokeAlign = f["strokeAlign"]?.string ?? "CENTER"
        let dash = f["dashPattern"]?.list.compactMap(\.double) ?? []
        n.dash = dash.isEmpty ? nil : dash
        n.cap = f["strokeCap"]?.string
        if FigmaImport.head(n.cap) != .none {
            n.startCap = n.cap
            n.endCap = n.cap
        }
        n.join = f["strokeJoin"]?.string
    }

    /// Paints Twine draws, every picture among them, as the plugin keeps them.
    private mutating func paints(_ list: [Kiwi.Value], owner: String, blends: Bool = false) -> [FigmaPayload.Paint] {
        var out: [FigmaPayload.Paint] = []
        for p in list {
            guard let type = p["type"]?.string else { continue }
            let visible = p["visible"]?.bool ?? true
            switch type {
            case "SOLID", "GRADIENT_LINEAR", "GRADIENT_RADIAL", "GRADIENT_ANGULAR", "GRADIENT_DIAMOND", "IMAGE": break
            default:
                if visible { warn("\(owner) is painted with something Twine lacks, which was left out.") }
                continue
            }
            var paint = FigmaPayload.Paint(type: type, visible: visible, opacity: p["opacity"]?.double ?? 1)
            if let mode = p["blendMode"]?.string, mode != "NORMAL", mode != "PASS_THROUGH" {
                // A shape's or frame's fill keeps its mode; a stroke and a
                // text's colour have none in Twine.
                if blends { paint.blend = mode }
                else if visible { warn("\(owner) has a paint with its own blend mode, which came in as normal.") }
            }
            if let c = p["color"] { paint.color = Self.color(c) }
            if type.hasPrefix("GRADIENT") {
                paint.stops = p["stops"]?.list.compactMap { s in
                    s["color"].map { FigmaPayload.Stop(position: s["position"]?.double ?? 0, color: Self.color($0)) }
                }
                paint.transform = (Self.matrix(p["transform"]) ?? .identity).flatArray
            }
            if type == "IMAGE" {
                guard let hash = p["image"]?["hash"]?.bytes, !hash.isEmpty else { continue }
                let hex = hash.map { String(format: "%02x", $0) }.joined()
                pictureHashes.insert(hex)
                if pictures[hex] == nil, let blob = p["image"]?["dataBlob"]?.int, blobs.indices.contains(blob) {
                    pictures[hex] = Data(blobs[blob])
                }
                paint.image = hex
                switch p["imageScaleMode"]?.string {
                case "STRETCH": paint.scaleMode = "CROP"
                case let mode?: paint.scaleMode = mode
                case nil: paint.scaleMode = "FILL"
                }
                paint.imageTransform = Self.matrix(p["transform"])?.flatArray
                paint.scalingFactor = p["scale"]?.double
                paint.rotation = p["rotation"]?.double
                // Figma's saturation travels as `vibrance`.
                if let filter = p["paintFilter"] ?? p["filterColorAdjust"] {
                    var set: [String: Double] = [:]
                    for (name, field) in [("exposure", "exposure"), ("contrast", "contrast"), ("saturation", "vibrance"),
                                          ("temperature", "temperature"), ("tint", "tint"), ("highlights", "highlights"),
                                          ("shadows", "shadows")] {
                        if let v = filter[field]?.double, v != 0 { set[name] = v }
                    }
                    paint.filters = set.isEmpty ? nil : set
                }
            }
            out.append(paint)
        }
        return out
    }

    private static func color(_ c: Kiwi.Value) -> FigmaPayload.Color {
        FigmaPayload.Color(r: c["r"]?.double ?? 0, g: c["g"]?.double ?? 0, b: c["b"]?.double ?? 0, a: c["a"]?.double ?? 1)
    }

    private mutating func effects(_ f: Fields, owner: String) -> [FigmaPayload.Effect]? {
        let list = f["effects"]?.list ?? []
        guard !list.isEmpty else { return nil }
        var out: [FigmaPayload.Effect] = []
        for e in list {
            let visible = e["visible"]?.bool ?? true
            var type = e["type"]?.string ?? ""
            switch type {
            case "DROP_SHADOW", "INNER_SHADOW", "BACKGROUND_BLUR", "GLASS": break
            case "FOREGROUND_BLUR": type = "LAYER_BLUR"
            case "NOISE": break
            case "GRAIN": type = "TEXTURE"
            default:
                if visible { warn("\(owner) has an effect Twine lacks, which was left out.") }
                continue
            }
            var effect = FigmaPayload.Effect(type: type, visible: visible)
            if e["blurOpType"]?.string == "PROGRESSIVE", let a = e["startOffset"], let b = e["endOffset"] {
                effect.startRadius = e["startRadius"]?.double ?? 0
                effect.rampStart = [a["x"]?.double ?? 0.5, a["y"]?.double ?? 0]
                effect.rampEnd = [b["x"]?.double ?? 0.5, b["y"]?.double ?? 1]
            }
            effect.color = e["color"].map(Self.color)
            if type == "NOISE" || type == "TEXTURE" {
                effect.noiseType = e["noiseType"]?.string
                // A number, or one each way: the first is taken.
                effect.noiseSize = e["noiseSize"]?.double ?? e["noiseSize"]?["x"]?.double
                effect.density = e["density"]?.double
                effect.secondaryColor = e["secondaryColor"].map(Self.color)
                effect.opacity = e["opacity"]?.double
                effect.clipToShape = e["clipToShape"]?.bool
            }
            if let o = e["offset"] { effect.offset = FigmaPayload.Offset(x: o["x"]?.double ?? 0, y: o["y"]?.double ?? 0) }
            effect.radius = e["radius"]?.double
            effect.spread = e["spread"]?.double
            if type == "GLASS" {
                effect.lightIntensity = e["specularIntensity"]?.double
                effect.lightAngle = e["specularAngle"]?.double
                effect.refraction = e["refractionIntensity"]?.double
                effect.depth = e["refractionRadius"]?.double
                effect.dispersion = e["chromaticAberration"]?.double
            }
            out.append(effect)
        }
        return out.isEmpty ? nil : out
    }

    // MARK: Text

    /// Single-style text as Twine text; anything else as Figma's own letter
    /// outlines, which draw exactly as Figma laid them out.
    private mutating func text(_ f: Fields, base: FigmaPayload.Node) -> FigmaPayload.Node? {
        var n = base
        let data = f["textData"]
        let size = f["fontSize"]?.double ?? 12
        let family = f["fontName"]?["family"]?.string ?? "Inter"
        let style = f["fontName"]?["style"]?.string ?? "Regular"
        if textFits(f), let characters = data?["characters"]?.string {
            n.kind = "text"
            n.fills = paints(f["fillPaints"]?.list ?? [], owner: n.name)
            n.text = FigmaPayload.Text(characters: characters, family: family, style: style, size: size,
                                       letterSpacing: Self.letterSpacing(f["letterSpacing"], size: size),
                                       lineHeight: Self.lineHeight(f["lineHeight"], size: size),
                                       align: f["textAlignHorizontal"]?.string, autoResize: f["textAutoResize"]?.string ?? "NONE")
            n.text?.decoration = f["textDecoration"]?.string
            n.text?.textCase = f["textCase"]?.string
            n.text?.paragraphSpacing = f["paragraphSpacing"]?.double
            n.text?.paragraphIndent = f["paragraphIndent"]?.double
            n.text?.alignVertical = f["textAlignVertical"]?.string
            if f["textTruncation"]?.string == "ENDING" || f["textAutoResize"]?.string == "TRUNCATE" {
                n.text?.truncates = true
                n.text?.maxLines = f["maxLines"]?.int
            }
            // A style a character, by its place in the table of overrides:
            // neighbours of one style make a stretch.
            var overrides: [Int: Kiwi.Value] = [:]
            for s in data?["styleOverrideTable"]?.list ?? [] { if let id = s["styleID"]?.int { overrides[id] = s } }
            let ids = (data?["characterStyleIDs"]?.list ?? []).map { $0.int ?? 0 }
            if ids.contains(where: { $0 != 0 }) {
                let count = (characters as NSString).length
                var segments: [FigmaPayload.Segment] = []
                var start = 0
                while start < count {
                    let id = start < ids.count ? ids[start] : 0
                    var end = start + 1
                    while end < count, (end < ids.count ? ids[end] : 0) == id { end += 1 }
                    var part = FigmaPayload.Segment(start: start, end: end)
                    if let o = overrides[id] {
                        part.family = o["fontName"]?["family"]?.string
                        part.style = o["fontName"]?["style"]?.string ?? (part.family == nil ? nil : "Regular")
                        part.size = o["fontSize"]?.double
                        part.letterSpacing = Self.letterSpacing(o["letterSpacing"], size: part.size ?? size)
                        part.decoration = o["textDecoration"]?.string
                        part.textCase = o["textCase"]?.string
                        if let paint = o["fillPaints"]?.list.first(where: { $0["visible"]?.bool != false }), let c = paint["color"] {
                            var color = Self.color(c)
                            color.a = (color.a ?? 1) * (paint["opacity"]?.double ?? 1)
                            part.color = color
                        }
                    }
                    segments.append(part)
                    start = end
                }
                n.text?.segments = segments
            }
            let lines = data?["lines"]?.list ?? []
            if lines.contains(where: { ($0["lineType"]?.string ?? "PLAIN") != "PLAIN" }) {
                n.text?.lines = lines.map { line in
                    let type = line["lineType"]?.string
                    return FigmaPayload.Line(list: type == "ORDERED_LIST" ? "ORDERED" : type == "UNORDERED_LIST" ? "UNORDERED" : "NONE",
                                             indentation: line["indentationLevel"]?.int)
                }
            }
            var features: [String: Int] = [:]
            for tag in f["toggledOnOTFeatures"]?.list ?? [] { if let t = tag.string { features[t.lowercased()] = 1 } }
            for tag in f["toggledOffOTFeatures"]?.list ?? [] { if let t = tag.string { features[t.lowercased()] = 0 } }
            n.text?.features = features.isEmpty ? nil : features
            let strokes = paints(f["strokePaints"]?.list ?? [], owner: n.name)
            if !strokes.isEmpty {
                n.strokes = strokes
                n.strokeWeight = f["strokeWeight"]?.double ?? 1
                n.strokeAlign = f["strokeAlign"]?.string ?? "OUTSIDE"
                n.join = f["strokeJoin"]?.string
            }
            return n
        }
        let derived = f["derivedTextData"] ?? data
        let glyphs = derived?["glyphs"]?.list ?? []
        guard !glyphs.isEmpty else {
            warn("\(n.name) came without its letter shapes, so it lost its mixed styles.")
            return nil
        }
        // Each style's paints: the text's own, unless a style overrides them.
        var styles: [Int: [Kiwi.Value]] = [:]
        for s in data?["styleOverrideTable"]?.list ?? [] {
            if let id = s["styleID"]?.int, let fills = s["fillPaints"]?.list { styles[id] = fills }
        }
        var bodies: [Int: String] = [:]
        var order: [Int] = []
        func add(_ d: String, style id: Int) {
            let id = styles[id] == nil ? 0 : id
            if bodies[id] == nil { order.append(id) }
            bodies[id, default: ""] += d
        }
        for g in glyphs {
            guard let blob = g["commandsBlob"]?.int, blobs.indices.contains(blob) else { continue }
            let s = g["fontSize"]?.double ?? size
            let x = g["position"]?["x"]?.double ?? 0, y = g["position"]?["y"]?.double ?? 0
            let d = Self.pathData(blobs[blob]) { Vec2(x + $0 * s, y - $1 * s) }
            if !d.isEmpty { add(d, style: g["styleID"]?.int ?? 0) }
        }
        for decoration in derived?["decorations"]?.list ?? [] {
            for r in decoration["rects"]?.list ?? [] {
                let x = r["x"]?.double ?? 0, y = r["y"]?.double ?? 0, w = r["w"]?.double ?? 0, h = r["h"]?.double ?? 0
                add("M\(Self.n(x)) \(Self.n(y))H\(Self.n(x + w))V\(Self.n(y + h))H\(Self.n(x))Z", style: decoration["styleID"]?.int ?? 0)
            }
        }
        let parts: [FigmaPayload.Node] = order.compactMap { id in
            guard let d = bodies[id] else { return nil }
            var part = base
            part.kind = "vector"
            part.isMask = nil
            part.paths = [FigmaPayload.PathData(rule: "NONZERO", d: d)]
            look(f, into: &part)
            if let own = styles[id] { part.fills = paints(own, owner: base.name) }
            return part
        }
        guard parts.count > 1 else { return parts.first.map { var p = $0; p.isMask = base.isMask; return p } }
        n.kind = "group"
        n.children = parts.map { var p = $0; p.effects = nil; p.blend = nil; p.opacity = 1; p.visible = true; p.locked = false; return p }
        return n
    }

    /// Text Twine can set, as the plugin checks: stretches of different
    /// fonts, sizes, solid colours and decorations, lists, one colour or
    /// gradient for the whole of it, and at most one solid stroke.
    private func textFits(_ f: Fields) -> Bool {
        let data = f["textData"]
        let kinds = ["SOLID", "GRADIENT_LINEAR", "GRADIENT_RADIAL", "GRADIENT_ANGULAR", "GRADIENT_DIAMOND"]
        let fills = (f["fillPaints"]?.list ?? []).filter { $0["visible"]?.bool != false }
        if fills.count > 1 || (fills.count == 1 && !kinds.contains(fills[0]["type"]?.string ?? "")) { return false }
        for s in data?["styleOverrideTable"]?.list ?? [] {
            // A stretch's own colour is a solid one; its small capitals are
            // a feature of the whole text or of none of it.
            if let own = s["fillPaints"]?.list.filter({ $0["visible"]?.bool != false }),
               own.count > 1 || own.contains(where: { $0["type"]?.string != "SOLID" }) { return false }
            if let c = s["textCase"]?.string, c.hasPrefix("SMALL_CAPS") { return false }
        }
        // One solid stroke is Twine's; more, or a gradient, is not.
        let strokes = (f["strokePaints"]?.list ?? []).filter { $0["visible"]?.bool != false }
        if strokes.count > 1 || (strokes.count == 1 && strokes[0]["type"]?.string != "SOLID") { return false }
        return true
    }

    private static func letterSpacing(_ v: Kiwi.Value?, size: Double) -> Double? {
        guard let v, let value = v["value"]?.double else { return nil }
        switch v["units"]?.string {
        case "PERCENT": return value / 100 * size
        case "RAW": return value * size
        default: return value
        }
    }

    /// Figma's automatic line height is kept as a hundred percent; a
    /// height set by hand is a multiple (shown as a percentage) or pixels.
    private static func lineHeight(_ v: Kiwi.Value?, size: Double) -> Double? {
        guard let v, let value = v["value"]?.double else { return nil }
        switch v["units"]?.string {
        case "PERCENT": return value == 100 ? nil : value / 100 * size
        case "RAW": return value * size
        default: return value
        }
    }

    // MARK: Vectors

    private struct Network {
        var points: [Vec2] = []
        var pointStyles: [Int] = []
        /// Start, its handle, end, its handle (handles relative to their points).
        var segments: [(start: Int, out: Vec2, end: Int, back: Vec2)] = []
        var regions: [(style: Int, evenOdd: Bool, loops: [[Int]])] = []
    }

    /// Figma's vector network: counts, then points, segments and regions,
    /// little-endian, each checked against the bytes there are.
    private static func network(_ b: [UInt8]) -> Network? {
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= b.count else { return nil }
            defer { i += 4 }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }
        func f32() -> Double? {
            guard let bits = u32() else { return nil }
            let v = Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
            return v.isFinite ? v : 0
        }
        guard let nv = u32(), let ns = u32(), let nr = u32(), nv * 12 + ns * 28 <= b.count - 12 else { return nil }
        var net = Network()
        for _ in 0..<nv {
            guard let style = u32(), let x = f32(), let y = f32() else { return nil }
            net.points.append(Vec2(x, y))
            net.pointStyles.append(style)
        }
        for _ in 0..<ns {
            guard let _ = u32(), let a = u32(), let ax = f32(), let ay = f32(), let e = u32(), let ex = f32(), let ey = f32(),
                  a < nv, e < nv else { return nil }
            net.segments.append((a, Vec2(ax, ay), e, Vec2(ex, ey)))
        }
        for _ in 0..<nr {
            guard let packed = u32(), let loopCount = u32(), loopCount <= b.count else { return nil }
            var loops: [[Int]] = []
            for _ in 0..<loopCount {
                guard let count = u32(), count <= b.count else { return nil }
                var loop: [Int] = []
                for _ in 0..<count {
                    guard let s = u32(), s < ns else { return nil }
                    loop.append(s)
                }
                loops.append(loop)
            }
            net.regions.append((packed >> 1, packed & 1 == 0, loops))
        }
        return net
    }

    private mutating func vector(_ f: Fields, base: FigmaPayload.Node) -> FigmaPayload.Node? {
        guard let data = f["vectorData"], let blob = data["vectorNetworkBlob"]?.int, blobs.indices.contains(blob),
              let net = Self.network(blobs[blob]) else {
            warn("\(base.name) is a vector whose outline was not in the copy, and was left out.")
            return nil
        }
        // The network is measured in its own size; the layer may have been
        // stretched since.
        let normal = data["normalizedSize"]
        let nx = normal?["x"]?.double ?? 0, ny = normal?["y"]?.double ?? 0
        let sx = nx > 1e-9 ? base.width / nx : 1, sy = ny > 1e-9 ? base.height / ny : 1
        let p = { (i: Int) in Vec2(net.points[i].x * sx, net.points[i].y * sy) }
        func scaled(_ v: Vec2) -> Vec2 { Vec2(v.x * sx, v.y * sy) }

        var styles: [Int: Fields] = [:]
        for s in data["styleOverrideTable"]?.list ?? [] {
            if let fields = s.fields, let id = fields["styleID"]?.int { styles[id] = fields }
        }
        var n = base
        n.kind = "vector"
        look(f, into: &n)
        let radius = f["cornerRadius"]?.double ?? 0
        let corners: [[Double]] = net.points.indices.compactMap { i in
            let r = styles[net.pointStyles[i]]?["cornerRadius"]?.double ?? radius
            return r > 0 ? [Self.round(p(i).x), Self.round(p(i).y), r] : nil
        }
        n.corners = corners.isEmpty ? nil : corners
        // Heads on its ends: a point's own cap, or the vector's.
        let cap = f["strokeCap"]?.string
        var caps: [[Double]] = [], capNames: [String] = []
        for i in net.points.indices {
            guard let name = styles[net.pointStyles[i]]?["strokeCap"]?.string ?? cap, FigmaImport.head(name) != .none else { continue }
            caps.append([Self.round(p(i).x), Self.round(p(i).y)])
            capNames.append(name)
        }
        if !caps.isEmpty {
            n.caps = caps
            n.capNames = capNames
        }

        /// One segment's curve from where it starts, either way round.
        func curve(_ s: Int, reversed: Bool) -> String {
            let seg = net.segments[s]
            let a = p(seg.start), e = p(seg.end)
            let c1 = a + scaled(seg.out), c2 = e + scaled(seg.back)
            let (to, h1, h2) = reversed ? (a, c2, c1) : (e, c1, c2)
            if seg.out == .zero && seg.back == .zero { return "L\(Self.n(to.x)) \(Self.n(to.y))" }
            return "C\(Self.n(h1.x)) \(Self.n(h1.y)) \(Self.n(h2.x)) \(Self.n(h2.y)) \(Self.n(to.x)) \(Self.n(to.y))"
        }
        func move(_ i: Int) -> String { "M\(Self.n(p(i).x)) \(Self.n(p(i).y))" }

        /// A loop of segments, each turned to follow on from the last.
        func loop(_ list: [Int]) -> String {
            guard let first = list.first else { return "" }
            let s0 = net.segments[first]
            var at = s0.start
            if list.count > 1 {
                let s1 = net.segments[list[1]]
                if s1.start == s0.start || s1.end == s0.start { at = s0.end }
            }
            var d = move(at)
            for s in list {
                let seg = net.segments[s]
                if seg.start == at {
                    d += curve(s, reversed: false)
                    at = seg.end
                } else if seg.end == at {
                    d += curve(s, reversed: true)
                    at = seg.start
                } else {
                    d += move(seg.start) + curve(s, reversed: false)
                    at = seg.end
                }
            }
            return d + "Z"
        }

        /// Every segment, joined end to end into runs, closed where a run
        /// comes back to its start.
        func runs() -> String {
            var used = [Bool](repeating: false, count: net.segments.count)
            var d = ""
            for s in net.segments.indices where !used[s] {
                used[s] = true
                let start = net.segments[s].start
                var at = net.segments[s].end
                d += move(start) + curve(s, reversed: false)
                var extended = true
                while extended && at != start {
                    extended = false
                    for t in net.segments.indices where !used[t] {
                        let seg = net.segments[t]
                        if seg.start == at {
                            d += curve(t, reversed: false); at = seg.end
                        } else if seg.end == at {
                            d += curve(t, reversed: true); at = seg.start
                        } else { continue }
                        used[t] = true
                        extended = true
                        break
                    }
                }
                if at == start && net.segments.count > 1 { d += "Z" }
            }
            return d
        }

        guard !net.regions.isEmpty else {
            let d = runs()
            guard !d.isEmpty else { return nil }
            n.paths = [FigmaPayload.PathData(rule: "NONZERO", d: d)]
            return n
        }

        // Regions painted alike, and wound alike, share a layer.
        var groups: [(fills: [Kiwi.Value]?, evenOdd: Bool, d: String)] = []
        for region in net.regions {
            let fills = styles[region.style]?["fillPaints"]?.list
            let d = region.loops.map(loop).joined()
            if let i = groups.firstIndex(where: { $0.evenOdd == region.evenOdd && Self.same($0.fills, fills) }) {
                groups[i].d += d
            } else {
                groups.append((fills, region.evenOdd, d))
            }
        }
        let inRegion = Set(net.regions.flatMap { $0.loops.joined() })
        if groups.count == 1, inRegion.count == net.segments.count {
            n.paths = [FigmaPayload.PathData(rule: groups[0].evenOdd ? "EVENODD" : "NONZERO", d: groups[0].d)]
            if let own = groups[0].fills { n.fills = paints(own, owner: base.name, blends: true) }
            return n
        }
        // Otherwise a group: each region's paint as its own layer, the
        // outline stroked on top.
        var parts: [FigmaPayload.Node] = []
        for g in groups {
            var part = n
            part.isMask = nil
            part.strokes = nil
            part.paths = [FigmaPayload.PathData(rule: g.evenOdd ? "EVENODD" : "NONZERO", d: g.d)]
            if let own = g.fills { part.fills = paints(own, owner: base.name, blends: true) }
            parts.append(part)
        }
        if n.strokes?.isEmpty == false {
            var outline = n
            outline.isMask = nil
            outline.fills = nil
            outline.paths = [FigmaPayload.PathData(rule: "NONZERO", d: runs())]
            parts.append(outline)
        }
        var group = base
        group.kind = "group"
        group.children = parts.map { var p = $0; p.effects = nil; p.blend = nil; p.opacity = 1; p.visible = true; p.locked = false; return p }
        return group
    }

    private static func same(_ a: [Kiwi.Value]?, _ b: [Kiwi.Value]?) -> Bool {
        String(describing: a) == String(describing: b)
    }

    /// Figma's path commands (close, move, line, quadratic, cubic, with
    /// their points as 32-bit floats) as SVG path data, each point moved
    /// by `place`.
    static func pathData(_ b: [UInt8], place: (Double, Double) -> Vec2) -> String {
        var i = 0
        var d = ""
        var open = false
        func f32() -> Double? {
            guard i + 4 <= b.count else { return nil }
            defer { i += 4 }
            let bits = UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : 0
        }
        func points(_ count: Int) -> [Vec2]? {
            var out: [Vec2] = []
            for _ in 0..<count {
                guard let x = f32(), let y = f32() else { return nil }
                out.append(place(x, y))
            }
            return out
        }
        loop: while i < b.count {
            let command = b[i]
            i += 1
            switch command {
            case 0:
                if open { d += "Z" }
                open = false
            case 1:
                guard let p = points(1) else { break loop }
                d += "M\(n(p[0].x)) \(n(p[0].y))"
                open = true
            case 2:
                guard let p = points(1), open else { break loop }
                d += "L\(n(p[0].x)) \(n(p[0].y))"
            case 3:
                guard let p = points(2), open else { break loop }
                d += "Q\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y))"
            case 4:
                guard let p = points(3), open else { break loop }
                d += "C\(n(p[0].x)) \(n(p[0].y)) \(n(p[1].x)) \(n(p[1].y)) \(n(p[2].x)) \(n(p[2].y))"
            default:
                break loop
            }
        }
        return d
    }

    /// Fill geometry (a boolean shape's result) as the plugin's paths.
    private func geometry(_ list: [Kiwi.Value]) -> [FigmaPayload.PathData]? {
        let paths: [FigmaPayload.PathData] = list.compactMap { path in
            guard let blob = path["commandsBlob"]?.int, blobs.indices.contains(blob) else { return nil }
            let d = Self.pathData(blobs[blob]) { Vec2($0, $1) }
            return d.isEmpty ? nil : FigmaPayload.PathData(rule: path["windingRule"]?.string == "ODD" ? "EVENODD" : "NONZERO", d: d)
        }
        return paths.isEmpty ? nil : paths
    }

    /// A number as path data writes it: fixed, so it never comes out in
    /// exponent form, and to the same places as the corners it is matched to.
    private static func n(_ v: Double) -> String { String(format: "%.4f", round(v)) }
    private static func round(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
}

private extension Affine {
    var flatArray: [Double] { [a, b, c, d, tx, ty] }
}
