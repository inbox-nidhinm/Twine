import SwiftUI
import MotionModel
import Theme

/// Callbacks for a value edited in two ways: typed, as one finished change,
/// or dragged in a colour picker, as a run of live changes between a begin
/// and an end that undo as one step.
struct EditCallbacks<Value> {
    var commit: (Value) -> Void
    var live: (Value) -> Void
    var begin: () -> Void
    var end: () -> Void
}

/// A paint's kind (Solid, Linear, Radial, Angular) and its colours: a solid's well,
/// hex and opacity, or a gradient's stops (`GradientStopsEditor`).
struct PaintControls: View {
    let paint: Paint
    var title = "Colour"
    /// Off for text, which is one colour.
    var allowsGradients = true
    let edit: EditCallbacks<Paint>

    @State private var picked: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            if allowsGradients {
                SegmentRow(selection: paint.kindName, options: ["Solid", "Linear", "Radial", "Angular", "Diamond"], title: { $0 },
                           icon: Icon.fillKind) { kind in
                    edit.commit(paint.converted(to: kind))
                }
            }
            switch paint {
            case .solid(let color):
                colorRow(color) { .solid($0) }
            case .linearGradient(let g), .radialGradient(let g), .angularGradient(let g), .diamondGradient(let g):
                GradientStopsEditor(gradient: g, title: title, picked: picked, pick: { picked = $0 },
                                    edit: GradientCallbacks(commit: { edit.commit(paint.withGradient($0)) },
                                                            live: { edit.live(paint.withGradient($0)) },
                                                            begin: { _ in edit.begin() }, end: edit.end),
                                    barButton: { EmptyView() })
            case .image:
                // Pictures are chosen in Design, not blended to.
                EmptyView()
            }
        }
    }

    private func colorRow(_ color: RGBA, _ make: @escaping (RGBA) -> Paint) -> some View {
        ColorRow(color: color, title: title, edit: EditCallbacks(
            commit: { edit.commit(make($0)) }, live: { edit.live(make($0)) }, begin: edit.begin, end: edit.end))
    }
}

/// One colour: a well that opens the picker, its hex, and its opacity.
struct ColorRow: View {
    let color: RGBA
    var title = "Colour"
    let edit: EditCallbacks<RGBA>

    var body: some View {
        HStack(spacing: Theme.space6) {
            ColorWell(color: color, size: Theme.control, title: title,
                      onChange: edit.live, onBegin: edit.begin, onEnd: edit.end)
            HexField(color: color) { edit.commit($0) }
            UnitField(value: color.a * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                var c = color
                c.a = v / 100
                edit.commit(c)
            }
            .frame(width: Theme.labelWidth)
            .help("Opacity of this colour")
        }
    }
}

/// A shadow's colour and opacity, offset, blur and spread.
struct ShadowControls: View {
    let shadow: DropShadow
    let edit: EditCallbacks<DropShadow>

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            HStack(spacing: Theme.space6) {
                ColorWell(color: shadow.color, size: Theme.control, title: "Shadow",
                          onChange: { c in edit.live(with { $0.color = c }) }, onBegin: edit.begin, onEnd: edit.end)
                HexField(color: shadow.color) { c in edit.commit(with { $0.color = c }) }
                UnitField(value: shadow.opacity * 100, decimals: 0, suffix: "%", accepts: { $0 >= 0 && $0 <= 100 }) { v in
                    edit.commit(with { $0.opacity = v / 100 })
                }
                .frame(width: Theme.labelWidth)
                .help("Shadow opacity")
            }
            HStack(spacing: Theme.space8) {
                UnitField(unit: "X", name: "Shadow offset X", value: shadow.offset.x, decimals: 1) { v in edit.commit(with { $0.offset.x = v }) }
                UnitField(unit: "Y", name: "Shadow offset Y", value: shadow.offset.y, decimals: 1) { v in edit.commit(with { $0.offset.y = v }) }
            }
            HStack(spacing: Theme.space8) {
                UnitField(icon: .layerBlur, name: "Blur", value: shadow.blur, decimals: 1, accepts: { $0 >= 0 }) { v in
                    edit.commit(with { $0.blur = v })
                }
                UnitField(icon: .spread, name: "Spread", value: shadow.spread, decimals: 1) { v in edit.commit(with { $0.spread = v }) }
                    .help("Grows the shadow past the shape before it is blurred, or shrinks it with a negative number. Shapes only.")
            }
        }
    }

    private func with(_ change: (inout DropShadow) -> Void) -> DropShadow {
        var s = shadow
        change(&s)
        return s
    }
}

/// Twine's Glass effect (MotionModel's), not SwiftUI's material of the same
/// name, wherever the app says Glass.
typealias Glass = MotionModel.Glass

/// Figma's Glass settings in its panel's order: the light's angle and
/// strength, then Refraction, Depth, Dispersion, Frost and Splay. `button`
/// sits in the button column beside the light, as an effect's eye does.
struct GlassControls<Button: View>: View {
    let glass: Glass
    let edit: EditCallbacks<Glass>
    @ViewBuilder var button: () -> Button

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            LabeledRow(label: "Light") {
                HStack(spacing: Theme.space8) {
                    UnitField(value: glass.lightAngle, decimals: 0, suffix: "°") { v in edit.commit(with { $0.lightAngle = v }) }
                        .help("Where the light comes from: 0° is the top, -45° the top left")
                    UnitField(value: glass.lightIntensity * 100, decimals: 0, suffix: "%", accepts: Self.percent) { v in
                        edit.commit(with { $0.lightIntensity = v / 100 })
                    }
                    .help("How brightly the rim catches the light")
                }
            }
            .rowButton(button)
            percent("Refraction", glass.refraction, help: "How strongly the edge bends what is behind it") { $0.refraction = $1 }
            pixels("Depth", glass.depth, decimals: 0, most: Glass.maxDepth, help: "How far in from the edge the bend reaches, up to 100 px") { $0.depth = $1 }
            percent("Dispersion", glass.dispersion, help: "How far the bent edge splits into colours") { $0.dispersion = $1 }
            pixels("Frost", glass.frost, decimals: 1, help: "How much what is behind it is blurred") { $0.frost = $1 }
            percent("Splay", glass.splay, help: "How far the bend spreads towards the middle") { $0.splay = $1 }
        }
    }

    private static func percent(_ v: Double) -> Bool { v >= 0 && v <= 100 }

    private func percent(_ label: String, _ value: Double, help: String, _ set: @escaping (inout Glass, Double) -> Void) -> some View {
        LabeledRow(label: label) {
            UnitField(value: value * 100, decimals: 0, suffix: "%", accepts: Self.percent) { v in edit.commit(with { set(&$0, v / 100) }) }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    /// A number of pixels from 0; one typed past `most` is taken as `most`.
    private func pixels(_ label: String, _ value: Double, decimals: Int, most: Double = 1000, help: String,
                        _ set: @escaping (inout Glass, Double) -> Void) -> some View {
        LabeledRow(label: label) {
            UnitField(value: value, decimals: decimals, suffix: "px", accepts: { $0 >= 0 }) { v in
                edit.commit(with { set(&$0, min(v, most)) })
            }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private func with(_ change: (inout Glass) -> Void) -> Glass {
        var g = glass
        change(&g)
        return g
    }
}

extension GlassControls where Button == EmptyView {
    init(glass: Glass, edit: EditCallbacks<Glass>) {
        self.init(glass: glass, edit: edit) { EmptyView() }
    }
}

/// A small picture of a paint, over the transparency pattern.
struct PaintSwatch: View {
    let paint: Paint
    var size: CGFloat = Theme.control

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusControl)
        ZStack {
            Checkerboard(cell: size / 4)
            switch paint {
            case .solid(let color):
                color.color
            case .linearGradient(let g):
                LinearGradient(stops: g.swiftUIStops, startPoint: UnitPoint(x: g.start.x, y: g.start.y),
                               endPoint: UnitPoint(x: g.end.x, y: g.end.y))
            case .radialGradient(let g):
                RadialGradient(stops: g.swiftUIStops, center: UnitPoint(x: g.start.x, y: g.start.y),
                               startRadius: 0, endRadius: size * hypot(g.end.x - g.start.x, g.end.y - g.start.y))
            case .angularGradient(let g):
                AngularGradient(stops: g.swiftUIStops, center: UnitPoint(x: g.start.x, y: g.start.y),
                                angle: .radians(atan2(g.end.y - g.start.y, g.end.x - g.start.x)))
            case .diamondGradient(let g):
                // A swatch is too small to tell a diamond from a circle.
                RadialGradient(stops: g.swiftUIStops, center: UnitPoint(x: g.start.x, y: g.start.y),
                               startRadius: 0, endRadius: size * hypot(g.end.x - g.start.x, g.end.y - g.start.y))
            case .image:
                Theme.fillHighlightStrong
                IconView(.image, size: size * 0.6)
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.edge, lineWidth: Theme.hairline))
    }
}

extension MotionModel.Gradient {
    var swiftUIStops: [SwiftUI.Gradient.Stop] {
        stops.sorted { $0.position < $1.position }.map { SwiftUI.Gradient.Stop(color: $0.color.color, location: $0.position) }
    }
}

extension Icon {
    /// The icon for a kind of fill in the Solid, Linear, Radial, Angular and Image
    /// segments, whose names become their tooltips.
    static func fillKind(_ kind: String) -> Icon {
        switch kind {
        case "Linear": .fillLinear
        case "Radial": .fillRadial
        case "Angular": .fillAngular
        case "Diamond": .fillDiamond
        case "Image": .fillImage
        default: .fillSolid
        }
    }
}
