import SwiftUI
import Theme

/// Twine's own shortcuts, grouped by where they work, on a card over the
/// window (Help > Keyboard Shortcuts, ⌘/). Only the app's: Copy, Paste,
/// Undo and the like work as everywhere on the Mac and are left out.
struct ShortcutsCard: View {
    let dismiss: () -> Void

    /// The group whose shortcuts show; the first when the card opens.
    @State private var shown = ShortcutsCard.groups.first?.title ?? ""
    /// Held while the card is up, so the arrow keys and Escape reach it.
    @FocusState private var focused: Bool

    private let pad: CGFloat = 18

    var body: some View {
        ZStack {
            Theme.badge
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Keyboard Shortcuts")
                        .font(ThemeFont.labelStrong)
                        .foregroundStyle(Theme.inkPrimary)
                    Spacer(minLength: 0)
                    IconButton(icon: .close, help: "Close (Esc or ⌘/)", action: dismiss)
                }
                .padding(.leading, pad)
                .padding(.trailing, Theme.sheetCloseInset)
                .frame(height: Theme.sheetHeader)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }

                // The groups down the left, which stay put, and the chosen
                // one's shortcuts on the right, as Version History has its
                // builds (the user's request, 12 December 2026; the groups
                // were three columns side by side).
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: Theme.homeSidebarGap) {
                            ForEach(Self.groups, id: \.title) { group in
                                SheetSidebarRow(title: group.title, isOn: group.title == shown) { shown = group.title }
                            }
                        }
                        .padding(Theme.homeSidebarInset)
                    }
                    .frame(width: Theme.readingSidebar)
                    Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
                    if let group = Self.groups.first(where: { $0.title == shown }) {
                        ScrollView {
                            ShortcutGroupView(group: group)
                                .padding(pad)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .id(group.title)
                    }
                }
            }
            .frame(width: Theme.readingSidebar + Theme.shortcutsColumn, height: Theme.shortcutsHeight)
            .floatingPanel(corner: Theme.radiusDialog)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onExitCommand(perform: dismiss)
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                step(press.key == .upArrow ? -1 : 1)
                return .handled
            }
        }
    }

    /// The group above or below the one shown, by the arrow keys.
    private func step(_ by: Int) {
        let groups = Self.groups
        guard let i = groups.firstIndex(where: { $0.title == shown }) else { return }
        shown = groups[min(max(i + by, 0), groups.count - 1)].title
    }

    // MARK: The list

    struct Shortcut {
        let keys: [String]
        let what: String
    }

    struct Group {
        let title: String
        let items: [Shortcut]
    }

    private static func s(_ what: String, _ keys: String...) -> Shortcut { Shortcut(keys: keys, what: what) }

    /// A nudge as Settings has it, in whole pixels where it is whole.
    private static func pixels(_ v: Double) -> String {
        (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " px"
    }

    /// Every group, in the order the sidebar lists them.
    static var groups: [Group] { columns.flatMap { $0 } }

    /// Worked out each time it shows, since the nudge comes from Settings.
    static var columns: [[Group]] {
        [
            [
                Group(title: "Modes and tools", items: [
                    s("Animate or Design", "M"),
                    s("Select", "V"),
                    s("Frame", "F"),
                    s("Rectangle, ellipse, line", "R", "O", "L"),
                    s("Polygon, star", "Y", "S"),
                    s("Pen", "P"),
                    s("Text", "T"),
                    s("Put the tool away", "Esc"),
                    s("Type into a text layer", "Return"),
                ]),
                Group(title: "Points", items: [
                    s("Edit a shape's points, in Design", "Return"),
                    s("Finish a path, stop editing", "Esc", "Return"),
                    s("Sharp or smooth point", "⌘", "click"),
                    s("Pull out handles", "⌘", "drag"),
                    s("Move one handle alone", "⌥", "drag"),
                    s("Delete points", "⌫"),
                ]),
                Group(title: "Pictures", items: [
                    s("Crop a picture", "double-click"),
                    s("Finish cropping", "Esc", "Return"),
                ]),
                Group(title: "View", items: [
                    s("Search", "⌘K"),
                    s("Pan, in Design", "Space", "drag"),
                    s("Zoom to fit, actual size", "⌘0", "⌥⌘0"),
                    s("The same, as in Figma", "⇧1", "⇧0"),
                    s("Zoom in, out", "⌘=", "⌘-"),
                    s("Zoom at the pointer", "pinch", "⌘ scroll"),
                    s("Zoom to the selection", "⇧2"),
                    s("Hide layers, inspector", "⌥⌘1", "⌥⌘2"),
                    s("Full screen", "⌃⌘F"),
                    s("Keyboard shortcuts", "⌘/"),
                ]),
            ],
            [
                Group(title: "On the canvas", items: [
                    s("Keep to one axis, square", "⇧", "drag"),
                    s("Duplicate as you drag", "⌥", "drag"),
                    s("Place without snapping", "⌘", "drag"),
                    s("Resize from the centre", "⌥", "handle"),
                    s("Distance to another layer", "⌥", "hover"),
                    s("Move the anchor", "⌘", "anchor"),
                    s("Select inside a group", "⌘", "click"),
                    s("Into a group, out of it", "Return", "⇧Return"),
                    s("Next layer, previous", "Tab", "⇧Tab"),
                    s("Flip across, down", "⇧H", "⇧V"),
                    s("Opacity: 40%, 45%, 100%", "4", "4 5", "0"),
                    s("Pick a fill from the screen", "I"),
                    s("Swap fill and stroke", "⇧X"),
                    s("Remove fills, strokes", "⌥/", "⇧/"),
                    s("Nudge \(Self.pixels(AppSettings.shared.nudge)), \(Self.pixels(AppSettings.shared.shiftNudge))", "arrows", "⇧ arrows"),
                    s("Select all, none", "⌘A", "Esc"),
                    s("Delete", "⌫"),
                ]),
                Group(title: "Numbers", items: [
                    s("Step a number, by eight", "↑↓", "⇧↑↓"),
                    s("Drag across a number", "drag"),
                    s("Sums, and changes to a number", "100+20", "*2"),
                    s("Ten times, a tenth as fast", "⇧", "⌥"),
                    s("Leave without changing", "Esc"),
                ]),
                // Its own group, so "in Design" is said once, in the title:
                // on each line it left no room for the keys.
                Group(title: "Align, in Design", items: [
                    s("Left, centres, right", "⌥A", "⌥H", "⌥D"),
                    s("Top, middles, bottom", "⌥W", "⌥V", "⌥S"),
                    s("Distribute across, down", "⌃⌥H", "⌃⌥V"),
                    s("Copy, paste style", "⌥⌘C", "⌥⌘V"),
                ]),
                Group(title: "Arrange", items: [
                    s("Group", "⌘G"),
                    s("Ungroup groups and frames", "⇧⌘G", "⌘⌫"),
                    s("Frame selection", "⌥⌘G"),
                    s("Use as mask", "⌃⌘M"),
                    s("Forward, backward", "⌘]", "⌘["),
                    s("To front, to back", "⌥⌘]", "⌥⌘["),
                    s("To front, to back, one key", "]", "["),
                    s("Lock or unlock, hide or show", "⇧⌘L", "⇧⌘H"),
                ]),
                Group(title: "Gradients", items: [
                    s("Turn in 15° steps", "⇧", "drag"),
                    s("Add a stop on the line", "click"),
                    s("Remove the picked stop", "⌫"),
                    s("Hide the gradient's handles", "Esc"),
                ]),
            ],
            [
                Group(title: "Playback", items: [
                    s("Play or pause, in Animate", "Space"),
                    s("Frame back, forward", ",", "."),
                    s("Ten frames", "⇧,", "⇧."),
                    s("Previous, next action edge", "⌥,", "⌥."),
                    s("Start, end", "Home", "End"),
                ]),
                Group(title: "Timeline", items: [
                    s("Add or take away an action", "⌘", "click"),
                    s("Select the actions between", "⇧", "click"),
                    s("Move actions a frame", "←→", "⇧←→"),
                    s("Trim both ends", "⌥", "drag end"),
                    s("Pan", "⌥", "drag"),
                    s("Zoom", "⌘", "scroll"),
                    s("Move without snapping", "⌘", "drag"),
                    s("Copy, paste easing", "⇧⌘C", "⇧⌘V"),
                ]),
                Group(title: "Project", items: [
                    s("Import", "⌘I"),
                    s("Export, current frame", "⌘E", "⇧⌘E"),
                    s("Duplicate, rename layer", "⌘D", "⌘R"),
                    s("Rename in the layers panel", "double-click"),
                    s("Add a layer, or the layers between", "⌘ click", "⇧ click"),
                    s("Duplicate project", "⇧⌘S"),
                ]),
                Group(title: "Tabs", items: [
                    s("New tab", "⌘T"),
                    s("Close the tab", "⌘W"),
                    s("Home", "⌘1", "⌃⌘H"),
                    s("A project by its place, the last", "⌘2…8", "⌘9"),
                    s("Next tab, previous", "⌃Tab", "⌃⇧Tab"),
                ]),
            ],
        ]
    }
}

private struct ShortcutGroupView: View {
    let group: ShortcutsCard.Group

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space10) {
            Text(group.title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.bottom, Theme.space2)
            ForEach(group.items, id: \.what) { item in
                HStack(spacing: Theme.space6) {
                    Text(item.what)
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 4)
                    ForEach(item.keys, id: \.self) { key in KeyCap(key) }
                }
            }
        }
    }
}

/// One key, or a word for what the mouse does, on a small raised cap.
private struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    /// Mouse words read as words, not keys.
    private var isGesture: Bool { key.first?.isLowercase == true }

    var body: some View {
        Text(key)
            .font(isGesture ? ThemeFont.caption : ThemeFont.label)
            .foregroundStyle(isGesture ? Theme.inkTertiary : Theme.inkPrimary)
            .padding(.horizontal, isGesture ? 0 : 5)
            .frame(minWidth: isGesture ? 0 : 20, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                .fill(isGesture ? .clear : Theme.fillHighlightStrong))
    }
}
