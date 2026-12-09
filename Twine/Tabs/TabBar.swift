import SwiftUI
import AppKit
import Theme

/// The bar along the window's top (8 December 2026): the traffic lights,
/// Home's tab, a tab for each open project, the plus button, which opens
/// the New project tab (`NewTab.swift`), and search
/// at the right end.
///
/// Home and every project draw one of these at their top, so each tab's
/// views cover the whole window as before, menus and all: the bars read the
/// same list (`OpenProjects`), so swapping tabs shows no change in the bar.
///
/// Its cells run the bar's full height with a hairline between each
/// (9 December 2026, the user's drawing), on a ground a little lighter
/// than the canvas. A project's tab is as wide as its name, with room for
/// the close button that hovering shows.
struct TabBar: View {
    @State private var hovered: ObjectIdentifier?
    @State private var homeHover = false
    @State private var newTabHover = false
    /// Each tab's width as laid out, for working out where a dragged tab is.
    @State private var widths: [ObjectIdentifier: CGFloat] = [:]
    /// The tab being dragged, where its left edge was when picked up (from
    /// the first tab's left edge) and how far it has gone.
    @State private var dragged: ObjectIdentifier?
    @State private var dragOrigin: CGFloat = 0
    @State private var dragX: CGFloat = 0

    private var open: OpenProjects { .shared }

    var body: some View {
        // Renames redraw the names.
        let _ = open.names
        HStack(spacing: 0) {
            divider
            homeTab
            divider
            ForEach(Array(open.tabs.enumerated()), id: \.element.id) { index, document in
                projectTab(document, at: index)
            }
            if open.hasNewTab {
                newProjectTab
            }
            cell(icon: .plus, help: "New Tab (⌘T)") { open.showNewTab() }
            divider
            Spacer(minLength: 0)
            divider
            cell(icon: .search, help: "Search (⌘K)") { Self.showSearch() }
        }
        .padding(.leading, Theme.tabBarLead)
        .frame(height: Theme.tabBarHeight)
        // Kept to the left when there are more tabs than fit, so Home and
        // the first tabs never slide under the window's buttons.
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(WindowDragArea())
        .background(Theme.tabBar.grained())
        .background(CursorArea())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: Theme.hairline)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.border).frame(width: Theme.hairline)
    }

    // MARK: Cells

    /// A square cell holding one icon: the plus and search.
    private func cell(icon: Icon, help: String, action: @escaping () -> Void) -> some View {
        IconCell(icon: icon, help: help, on: false, action: action)
    }

    private var homeTab: some View {
        IconCell(icon: .home, help: "Home (⌘1)", on: open.showsHome) { open.showHome() }
            .accessibilityLabel("Home")
    }

    // MARK: Project tabs

    /// A named tab with the close button that hovering shows, and the
    /// hairline after it.
    private func namedTab(_ name: String, on: Bool, over: Bool, closes: Bool, dot: Bool = false,
                          show: @escaping () -> Void, close: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Button(action: show) {
                    HStack(spacing: Theme.space6) {
                        // A project tagged Production on Home: a dot before
                        // its name, the accent on the showing tab, grey on
                        // the others.
                        if dot {
                            Circle()
                                .fill(on ? Theme.accent : Theme.textTertiary)
                                .frame(width: Theme.tabDot, height: Theme.tabDot)
                        }
                        Text(name)
                            .font(ThemeFont.label)
                            .foregroundStyle(on ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: Theme.tabWidestName, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                        .padding(.leading, Theme.tabPad)
                        // The close button's room, kept whether or not it
                        // shows, so a tab never changes width under the pointer.
                        .padding(.trailing, Theme.tabClose + Theme.space10)
                        .frame(height: Theme.tabBarHeight)
                        .background(on ? Theme.canvas : over ? Theme.rowHover : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)

                if closes {
                    IconButton(icon: .close, help: "Close Tab (⌘W)", size: Theme.tabClose, iconBox: Theme.iconSmall, action: close)
                        .padding(.trailing, Theme.space6)
                }
            }
            divider
        }
    }

    /// The New project tab, after the last project: never dragged.
    private var newProjectTab: some View {
        namedTab("New project", on: open.showsNewTab, over: newTabHover, closes: newTabHover,
                 show: { open.showNewTab() }, close: { open.closeNewTab() })
            .onHover { newTabHover = $0 }
    }

    private func projectTab(_ document: ProjectDocument, at index: Int) -> some View {
        let id = document.id
        let over = hovered == id
        let isDragged = dragged == id
        return namedTab(document.name, on: open.active === document, over: over, closes: over && !isDragged,
                        dot: HomeWindowController.shared.library.isLatest(document.fileURL),
                        show: { open.show(document) }, close: { open.close(document) })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[id] = $0 }
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .offset(x: isDragged ? dragOrigin + dragX - left(of: index) : 0)
        .zIndex(isDragged ? 1 : 0)
        // Dragged sideways, a tab changes places with a neighbour once it
        // is past that neighbour's middle; Home stays first.
        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag in
                guard let now = open.tabs.firstIndex(of: document) else { return }
                if dragged != id {
                    dragged = id
                    dragOrigin = left(of: now)
                }
                dragX = drag.translation.width
                let leading = dragOrigin + dragX
                let trailing = leading + width(at: now)
                var wanted = now
                if now + 1 < open.tabs.count, trailing > left(of: now + 1) + width(at: now + 1) / 2 {
                    wanted = now + 1
                } else if now > 0, leading < left(of: now - 1) + width(at: now - 1) / 2 {
                    wanted = now - 1
                }
                if wanted != now {
                    withAnimation(.easeOut(duration: 0.15)) { open.move(from: now, to: wanted) }
                }
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    dragged = nil
                    dragX = 0
                }
            })
    }

    private func width(at index: Int) -> CGFloat {
        guard open.tabs.indices.contains(index) else { return 0 }
        return widths[open.tabs[index].id] ?? 0
    }

    /// Where the tab at `index` starts, from the first tab's left edge.
    private func left(of index: Int) -> CGFloat {
        (0..<index).reduce(0) { $0 + width(at: $1) }
    }

    // MARK: Search

    /// The ⌘K search card of the tab showing: a project's, the New project
    /// tab's, or Home's.
    static func showSearch() {
        if let editor = OpenProjects.shared.activeEditor {
            editor.showSearch(nil)
        } else if OpenProjects.shared.showsNewTab {
            NewTabController.shared.showSearch(nil)
        } else {
            HomeWindowController.shared.showSearch(nil)
        }
    }
}

/// A square cell of the tab bar with one icon: Home, the plus, search.
private struct IconCell: View {
    let icon: Icon
    let help: String
    let on: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(on || hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: Theme.tabSquare, height: Theme.tabBarHeight)
                .background(on ? Theme.canvas : hovering ? Theme.rowHover : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

extension ProjectDocument: Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// The bar's empty stretches move the window, as a title bar does, and a
/// double-click there zooms it.
private struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .onTapGesture(count: 2) { MainWindow.window.performZoom(nil) }
    }
}
