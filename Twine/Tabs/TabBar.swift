import SwiftUI
import AppKit
import Theme

/// The bar along the window's top (8 December 2026): the traffic lights,
/// Home's tab, a tab for each open project and the plus button, whose menu
/// opens a new project or an existing one in a tab of its own.
///
/// Home and every project draw one of these at their top, so each tab's
/// views cover the whole window as before, menus and all: the bars read the
/// same list (`OpenProjects`), so swapping tabs shows no change in the bar.
struct TabBar: View {
    @Environment(MenuHost.self) private var menus

    @State private var width: CGFloat = 0
    @State private var hovered: ObjectIdentifier?
    /// The tab being dragged, where it was picked up and how far it has gone.
    @State private var dragged: ObjectIdentifier?
    @State private var dragFrom = 0
    @State private var dragX: CGFloat = 0

    private var open: OpenProjects { .shared }

    var body: some View {
        // Renames redraw the names.
        let _ = open.names
        HStack(spacing: Theme.tabGap) {
            homeTab
            ForEach(Array(open.tabs.enumerated()), id: \.element.id) { index, document in
                projectTab(document, at: index)
            }
            IconButton(icon: .plus, help: "New Tab (⌘T)", size: Theme.tab) {
                Self.showPlusMenu()
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { open.plusFrame = $0 }
            .padding(.leading, Theme.space4)
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.tabBarLead)
        .padding(.trailing, Theme.space8)
        .frame(height: Theme.tabBarHeight)
        // Kept to the left when there are more tabs than fit, so Home and
        // the first tabs never slide under the window's buttons.
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(WindowDragArea())
        .background(Theme.panel.grained())
        .background(CursorArea())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: Theme.hairline)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: Tabs

    private var homeTab: some View {
        let on = open.active == nil
        return Button { open.showHome() } label: {
            IconView(.home, size: Theme.iconRow)
                .foregroundStyle(on ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: Theme.tab + Theme.space8, height: Theme.tab)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .fill(on ? Theme.panelRaised : homeHover ? Theme.rowHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { homeHover = $0 }
        .help("Home (⌘1)")
        .accessibilityLabel("Home")
    }

    @State private var homeHover = false

    /// As wide as the bar allows: the widest name's width when there is
    /// room, narrower as tabs are added, never below the narrowest.
    private var tabWidth: CGFloat {
        let count = CGFloat(max(open.tabs.count, 1))
        let fixed = Theme.tabBarLead + Theme.space8 + (Theme.tab + Theme.space8) + Theme.space4 + Theme.tab
            + Theme.tabGap * (count + 1)
        let room = (width - fixed) / count
        return min(max(room, Theme.tabNarrowest), Theme.tabWidestName)
    }

    private func projectTab(_ document: ProjectDocument, at index: Int) -> some View {
        let id = document.id
        let on = open.active === document
        let over = hovered == id
        let isDragged = dragged == id
        let step = tabWidth + Theme.tabGap
        return ZStack(alignment: .trailing) {
            Button { open.show(document) } label: {
                Text(document.name)
                    .font(ThemeFont.label)
                    .foregroundStyle(on ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, Theme.space10)
                    // Room for the close button, so the name never runs under it.
                    .padding(.trailing, Theme.control + Theme.space4)
                    .frame(width: tabWidth, height: Theme.tab, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                        .fill(on ? Theme.panelRaised : over ? Theme.rowHover : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(document.name)
            .accessibilityLabel(document.name)

            if over && !isDragged {
                IconButton(icon: .close, help: "Close Tab (⌘W)", size: Theme.control - Theme.space4, iconBox: Theme.iconSmall) {
                    open.close(document)
                }
                .padding(.trailing, Theme.space4)
            }
        }
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .offset(x: isDragged ? dragX - CGFloat(index - dragFrom) * step : 0)
        .zIndex(isDragged ? 1 : 0)
        // Dragged sideways, a tab takes the place it is over, and the others
        // close up around it; Home stays first.
        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag in
                if dragged != id {
                    dragged = id
                    dragFrom = index
                }
                dragX = drag.translation.width
                let wanted = min(max(dragFrom + Int((dragX / step).rounded()), 0), open.tabs.count - 1)
                if let now = open.tabs.firstIndex(of: document), wanted != now {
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

    // MARK: Plus

    /// The plus button's menu, under it: from Command-T as well as a click,
    /// so its first item is ready for Return.
    static func showPlusMenu(fromKeyboard: Bool = false) {
        guard let menus = MainWindow.window.menus else { return }
        let frame = OpenProjects.shared.plusFrame
        menus.show([
            .item("New Project", shortcut: "⌘N") {
                (NSDocumentController.shared as? DocumentController)?.newDocument(nil)
            },
            .item("Open Project…", shortcut: "⌘O") {
                NSDocumentController.shared.openDocument(nil)
            },
        ], at: CGPoint(x: frame.minX, y: frame.maxY + Theme.space4))
        if fromKeyboard { menus.highlighted = 0 }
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
