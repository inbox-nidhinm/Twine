import SwiftUI
import MotionModel
import Theme

/// The tool bar, in Design and in Animate (where it floats over the canvas,
/// just above the timeline, since 12 December 2026): the tools, straight
/// on the floating bar. One hover
/// highlight slides from tool to tool under the pointer, and the tool in
/// hand's grey slides to the next tool picked, rather than each lighting
/// up by itself (the user's choice, 30 September 2026, with the
/// tray behind the tools, which Flip needed to part two rows, taken away).
struct ToolBar: View {
    @Bindable var editor: EditorModel

    @Environment(MenuHost.self) private var menus
    @State private var chevronFrame: CGRect = .zero
    /// What the pointer is over (a tool, or the shapes chevron), and where
    /// the highlight sits.
    @State private var glide = GlideHover<Spot>()
    /// Each spot's box in the bar.
    @State private var frames: [Spot: CGRect] = [:]

    private enum Spot: Hashable {
        case tool(Tool), chevron
    }

    nonisolated private static let space = "toolbar"

    var body: some View {
        HStack(spacing: Theme.trayPad) {
            tool(.select)
            tool(.frame)
            HStack(spacing: 0) {
                tool(editor.lastShape)
                shapeChevron
            }
            tool(.pen)
            tool(.text)
            tool(.comment)
        }
        .coordinateSpace(.named(Self.space))
        // One highlight for the whole row, moved to the spot under the
        // pointer. A highlight per tool, handed on by a matched geometry
        // effect, stuck going right to left: the one fading out came later
        // in the row and pulled the new one back to itself.
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let place = glide.place, let box = frames[place] {
                    RoundedRectangle(cornerRadius: radius(place))
                        .fill(Theme.fillHighlight)
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .opacity(glide.hovered == nil ? 0 : 1)
                }
                // The tool in hand, over the hover highlight, sliding to
                // the next tool however it is picked (a click or its key).
                if let box = frames[.tool(editor.tool)] {
                    RoundedRectangle(cornerRadius: radius(.tool(editor.tool)))
                        .fill(Theme.fillHighlight)
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                }
            }
        }
        // The tool in hand's grey and its white icon change together.
        .animation(Theme.hoverGlide, value: editor.tool)
        // The re-DS tool bar: 4 of padding, 12 round.
        .padding(Theme.menuPad)
        .floatingPanel(corner: Theme.radiusMenu)
    }

    private func tool(_ tool: Tool) -> some View {
        // The grey is drawn behind the row, so it can slide, not by the button.
        BarButton(icon: tool.icon, help: "\(tool.title) (\(tool.key))", isOn: editor.tool == tool,
                  size: Theme.modeButton, iconBox: Theme.icon, hoverFill: .clear, onFill: .clear) {
            pick(tool)
        }
        .onHover { $glide.hover(.tool(tool), $0) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[.tool(tool)] = $0 }
    }

    private func radius(_ spot: Spot) -> CGFloat {
        spot == .chevron ? Theme.radiusRow : Theme.radius(forButton: Theme.modeButton)
    }

    private func pick(_ tool: Tool) {
        editor.tool = tool
        if tool.isShape { editor.lastShape = tool }
    }

    /// Outside the tool's square, so it never lights up with the accent when
    /// that tool is in hand. The menu it raises names the shapes, since five
    /// bare glyphs would make you guess.
    private var shapeChevron: some View {
        let chevronGlyph: CGFloat = 13
        return Button {
            let entries = Tool.shapes.map { shape in
                MenuEntry.choice(shape.title, icon: shape.icon, key: shape.key, current: editor.tool == shape) { pick(shape) }
            }
            // The menu's icons stand over the shape button's: a row's icon
            // is centred the menu's padding and a row's inset in, the
            // button's in its middle.
            let button = chevronFrame.minX - Theme.modeButton
            let rowIconMiddle = Theme.menuPad + Theme.space8 + Theme.iconRow / 2
            menus.show(entries, at: CGPoint(x: button + Theme.modeButton / 2 - rowIconMiddle, y: chevronFrame.minY - 6),
                       growsUp: true)
        } label: {
            IconView(.chevronDown, size: chevronGlyph)
                .foregroundStyle(glide.hovered == .chevron ? Theme.inkPrimary : Theme.inkTertiary)
                .frame(width: Theme.iconRow, height: Theme.modeButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { $glide.hover(.chevron, $0) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[.chevron] = $0 }
        .tip("More shapes")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { chevronFrame = $0 }
    }
}
