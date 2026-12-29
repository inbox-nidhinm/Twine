import Foundation
import MotionModel
import MotionEvaluation

/// New layers, set up the way the tools make them.
public enum LayerFactory {
    public enum ShapeKind: String, CaseIterable, Sendable {
        case rectangle, ellipse, line, polygon, star

        public var title: String {
            switch self {
            case .rectangle: return "Rectangle"
            case .ellipse: return "Ellipse"
            case .line: return "Line"
            case .polygon: return "Polygon"
            case .star: return "Star"
            }
        }
    }

    /// Figma's default fill, a light grey that reads on white and on black.
    public static let defaultFill = RGBA(hex: "D9D9D9")!
    /// Lines have no area to fill, so they get a stroke instead.
    public static let defaultStroke = RGBA(hex: "1E1E1E")!
    /// A new line's stroke, which open pen paths wear too.
    public static var lineStroke: Stroke { Stroke(paint: .color(defaultStroke), width: 4, cap: .round) }

    /// A shape filling `box` in its parent's space, with its anchor at the
    /// centre.
    public static func shape(_ kind: ShapeKind, in box: Box, name: String) -> Layer {
        let size = Size2(max(box.width, 0), max(box.height, 0))
        let geometry: ShapeGeometry
        switch kind {
        case .rectangle: geometry = .rectangle(cornerRadii: .zero)
        case .ellipse: geometry = .ellipse(arc: .full)
        case .line: geometry = .line
        case .polygon: geometry = .polygon(sides: 6, cornerRadius: 0)
        case .star: geometry = .star(points: 5, innerRadius: 0.4, cornerRadius: 0)
        }
        let content: ShapeContent
        if kind == .line {
            content = ShapeContent(geometry: geometry, strokes: [lineStroke])
        } else {
            content = ShapeContent(geometry: geometry, fills: [Fill(paint: .color(defaultFill))])
        }
        return Layer(name: name, content: .shape(content), size: size, position: box.center)
    }

    /// A new text layer with its top-left corner at `point`: `text` (the
    /// word Text unless given; the Text tool's is empty), in the system
    /// font, dark, one line wide. Its anchor is at its centre.
    public static func text(at point: Vec2, name: String, text: String = "Text", color: RGBA = defaultStroke) -> Layer {
        let content = TextContent(text: text, fontFamily: TextLayout.systemFamily, fontWeight: 400, fontSize: 48,
                                  color: color)
        let size = TextLayout.size(of: content.text, style: TextStyle(content), width: nil)
        return Layer(name: name, content: .text(content), size: size,
                     position: Vec2(point.x + size.width / 2, point.y + size.height / 2))
    }

    /// A layer for an imported file, centred on `center`. Pictures and video
    /// come in at their own size, shrunk to fit `fitting` if they are larger;
    /// sound has no size and sits at the origin. A picture is a rectangle
    /// filled with it, as in Figma, so it can be rounded, stroked and
    /// cropped like any shape.
    public static func media(_ asset: MediaAsset, center: Vec2, fitting: Size2, name: String) -> Layer {
        let content: LayerContent
        switch asset.kind {
        case .image: content = .shape(picture(asset.id))
        case .video: content = .video(VideoContent(mediaID: asset.id))
        case .audio: content = .audio(AudioContent(mediaID: asset.id))
        case .model: content = .model(ModelContent(mediaID: asset.id))
        }
        guard asset.kind != .audio, let w = asset.pixelWidth, let h = asset.pixelHeight, w > 0, h > 0 else {
            return Layer(name: name, content: content, size: Size2(0, 0), position: .zero)
        }
        var scale = min(1, fitting.width / Double(w), fitting.height / Double(h))
        // An object has no size of its own, only proportions: it comes in
        // four fifths of the composition's height or width, to turn in.
        if asset.kind == .model { scale = min(fitting.width / Double(w), fitting.height / Double(h)) * 0.8 }
        var layer = Layer(name: name, content: content, size: Size2((Double(w) * scale).rounded(), (Double(h) * scale).rounded()),
                          position: center)
        if asset.kind == .model { layer.keepsProportions = true }
        return layer
    }

    /// A square-cornered rectangle filled with a picture.
    public static func picture(_ mediaID: UUID) -> ShapeContent {
        ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .image(ImagePaint(mediaID: mediaID)))])
    }

    /// A line from `start` to `end`: a box as long as the line and no taller,
    /// turned to point the right way, with its anchor in the middle.
    public static func line(from start: Vec2, to end: Vec2, name: String) -> Layer {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        var layer = shape(.line, in: Box(origin: .zero, size: Size2(length, 0)), name: name)
        layer.transform.position = Vec2((start.x + end.x) / 2, (start.y + end.y) / 2)
        layer.transform.rotation = atan2(dy, dx) * 180 / .pi
        return layer
    }

    /// An empty group whose box is `box`, in its parent's space.
    public static func group(in box: Box, children: [Layer], name: String) -> Layer {
        Layer(name: name, content: .group(GroupContent(children: children)), size: Size2(box.width, box.height),
              position: box.center)
    }

    /// A new frame filling `box`, as Figma makes one: white, clipping what
    /// spills over its edges, with its anchor at the centre.
    public static func frame(in box: Box, name: String) -> Layer {
        let style = FrameStyle(fills: [Fill(paint: .color(.white))])
        return Layer(name: name, content: .group(GroupContent(children: [], clipsContent: true, frame: style)),
                     size: Size2(max(box.width, 0), max(box.height, 0)), position: box.center)
    }

    /// `Rectangle 3` when the project already has two rectangles, and so on.
    public static func nextName(_ base: String, in project: Project) -> String {
        // Numbers past any real count are passed over: a layer named
        // "Rectangle 9223372036854775807" made the next one's number
        // overflow, which stopped the app.
        var highest = 0
        project.forEachLayer { layer in
            guard layer.name.hasPrefix(base + " "), let n = Int(layer.name.dropFirst(base.count + 1)),
                  n > highest, n < 1_000_000_000 else { return }
            highest = n
        }
        return "\(base) \(highest + 1)"
    }
}
