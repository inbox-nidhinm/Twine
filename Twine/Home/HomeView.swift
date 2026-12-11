import SwiftUI
import AppKit
import MotionModel
import Theme

/// What the app opens onto: every project in `Twine Creations`, as a shelf,
/// with its folders down the sidebar, laid out as re-Flip's home screen is.
/// Cards drag onto a folder, or onto All Projects to come out of one.
struct HomeView: View {
    @Bindable var library: Library

    @Environment(MenuHost.self) private var menus
    @State private var hovered: URL?
    /// The sidebar row under the pointer, by its title (folder names are
    /// unique on disk, and none can be called All Projects).
    @State private var hoveredRow: String?
    @State private var renaming: URL?
    @State private var draft = ""
    @FocusState private var renameFocused: Bool
    /// The New Folder row, turned into a field for the new folder's name.
    @State private var addingFolder = false
    /// The folder being renamed in the sidebar.
    @State private var renamingFolder: URL?
    @State private var folderDraft = ""
    @FocusState private var folderFocused: Bool
    /// The sidebar row a card is being dragged over: a folder, or the
    /// creations folder itself for All Projects.
    @State private var dropTarget: URL?

    /// `panelWidth`, the column the
    /// editor's layers panel takes, so the two screens share a left edge.
    private let sidebar: CGFloat = Theme.panelWidth
    /// How tall the band holding the titles is, under the tab bar: the
    /// sidebar's wordmark, the shelf's title and Settings' share it, each
    /// centred in it, so they sit on one line over one rule across the
    /// window (9 December 2026: 54 before, with the titles on its foot).
    private let titleBlock: CGFloat = Theme.homeTitleBand
    /// The card: at least 306 wide (twice re-Flip's 158 less its insets, 9
    /// December 2026) and as much wider as shares the shelf out evenly (10 December
    /// 2026), a thumbnail inset 5, the name and
    /// date inset 12 under it, and 12 of foot.
    private let card: CGFloat = 306
    private let cardPad: CGFloat = 5
    private let cardFoot: CGFloat = 12
    private let captionInset: CGFloat = 12
    private let thumbRadius: CGFloat = 6
    private let gutter: CGFloat = 24
    private let margin: CGFloat = 18

    var body: some View {
        VStack(spacing: 0) {
            TabBar()
            HStack(spacing: 0) {
                sidebarColumn
                if library.showsSettings {
                    SettingsPage(library: library, margin: margin, titleBlock: titleBlock)
                } else {
                    shelf
                }
            }
            .background(Theme.surfaceGround.grained())
            // The app's arrow everywhere, never the system's.
            .background(CursorArea())
            .overlay(alignment: .top) {
                if let text = library.notice {
                    NoticeCard(notice: Notice(text: text, state: .note)) { library.say(nil) }
                        .padding(Theme.floatInset)
                        .transition(.opacity)
                }
            }
        }
        .overlay {
            if library.showVersionHistory {
                VersionHistoryCard { library.showVersionHistory = false }
                    .transition(.opacity)
            }
        }
        .overlay {
            if let item = library.info {
                ProjectInfoCard(item: item, library: library) { library.info = nil }
                    .transition(.opacity)
            }
        }
        .overlay {
            if library.pickingTemplate {
                TemplateGalleryCard(library: library)
                    .transition(.opacity)
            }
        }
        .overlay {
            if let search = library.search {
                SearchCard(source: search) { [library] in
                    library.search = nil
                    MainWindow.window.makeFirstResponder(nil)
                }
                .transition(.opacity)
            }
        }
        .overlay { MenuLayer() }
        // Over everything: on a first launch it is the whole of what shows.
        .overlay {
            if OnboardingState.shared.isShowing {
                OnboardingView {
                    library.selectedFolder = nil
                    library.refresh()
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: library.showVersionHistory)
        .animation(.easeOut(duration: 0.14), value: library.info?.url)
        .animation(.easeOut(duration: 0.14), value: library.pickingTemplate)
        .animation(.easeOut(duration: 0.12), value: library.search != nil)
        .animation(.easeOut(duration: 0.2), value: OnboardingState.shared.isShowing)
        .ignoresSafeArea()
        .tint(Theme.fillAccent)
    }

    // MARK: Sidebar

    /// The symbol's artwork, read once.
    private static let symbol: NSImage? = Bundle.main.url(forResource: "twine-symbol", withExtension: "svg").flatMap(NSImage.init(contentsOf:))

    private var sidebarColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The wordmark, back over the rows (9 December 2026), with a
            // rule under it across the whole panel, level with the shelf's.
            // Twine's symbol before it (10 December 2026): the designer's,
            // Figma node 471:1343 of `RRnath7INm7WH7CGLOfLdH`, kept as
            // `Resources/twine-symbol.svg` and drawn in the words' colour.
            HStack(spacing: Theme.space8) {
                if let symbol = Self.symbol {
                    Image(nsImage: symbol)
                        .resizable()
                        .renderingMode(.template)
                        .aspectRatio(contentMode: .fit)
                        .frame(height: Theme.homeSymbol)
                        .accessibilityHidden(true)
                }
                Text("Twine")
                    .displayTitle(21)
            }
            .foregroundStyle(Theme.inkPrimary)
            .padding(.horizontal, Theme.panelPad + Theme.homeSidebarInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: titleBlock)

            Rectangle().fill(Theme.borderHairline)
                .frame(height: Theme.hairline)
                .padding(.bottom, Theme.rowGap)

            // The folders scroll when there are more than fit (5 October
            // 2026): before, every one made the sidebar taller and the window
            // grew to hold it. Settings stays at the foot, outside.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sidebarRow("All Projects", icon: .dashboard, on: library.showsAll) { library.selectedFolder = nil }
                        .background(dropHighlight(Creations.folder.standardizedFileURL))
                        .dropDestination(for: URL.self) { urls, _ in drop(urls, into: nil) } isTargeted: {
                            target(Creations.folder.standardizedFileURL, $0)
                        }
                    // Twine's own Trash, under All Projects (11 December
                    // 2026); cards dropped on it go in.
                    sidebarRow("Trash", icon: .trash, on: library.showsTrash) { library.showTrash() }
                        .background(dropHighlight(Creations.trashFolder.standardizedFileURL))
                        .dropDestination(for: URL.self) { urls, _ in dropInTrash(urls) } isTargeted: {
                            target(Creations.trashFolder.standardizedFileURL, $0)
                        }
                    // Parts the two from the folders. Inset as far as the
                    // rows' words, not across the whole sidebar.
                    Rectangle().fill(Theme.borderHairline)
                        .frame(height: Theme.hairline)
                        .padding(.horizontal, Theme.panelPad + Theme.homeSidebarInset)
                        .padding(.vertical, Theme.rowGap)
                    ForEach(library.folders) { folder in folderRow(folder) }

                    // Under the folders: a row that turns into the new one's name.
                    if addingFolder {
                        nameField(placeholder: "Folder name", onSubmit: endNewFolder, onCancel: {
                            folderDraft = ""
                            addingFolder = false
                        })
                    } else {
                        sidebarRow("New Folder", icon: .plus) {
                            folderDraft = ""
                            renamingFolder = nil
                            addingFolder = true
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            // Parts the list from Settings, as the title is parted from it.
            Rectangle().fill(Theme.borderHairline)
                .frame(height: Theme.hairline)
                .padding(.top, Theme.rowGap)
                .padding(.bottom, Theme.homeFootPad)

            // Opens Settings; picking a folder is what comes back. Alone at
            // the foot, it has no gap, and stays level with Settings' own foot.
            sidebarRow("Settings", icon: .settings, on: library.showsSettings, gap: 0) {
                endNewFolder()
                library.showsSettings = true
            }
            .padding(.bottom, Theme.homeFootPad)
        }
        .frame(width: sidebar)
        .frame(maxHeight: .infinity)
        // Flush with the tab bar and the shelf, as the editor's panels are
        // (9 December 2026): it was a floating card under a wordmark.
        .flushPanel(edge: .trailing)
    }

    /// One line in the sidebar, at the layer row's measurements: 32 tall, the
    /// fill inset 4 with a 4 pt corner. Its icon and words sit further in
    /// than a layer row's (`homeSidebarInset`), under the wordmark, while the
    /// fill keeps the sidebar's width (10 December 2026). `gap` is the space
    /// between its fill and the next row's: half of it over and half under,
    /// inside the row, so the pointer crossing from one row to the next is
    /// never over neither.
    private func sidebarRow(_ title: String, icon: Icon? = nil, dim: Bool = false,
                            on: Bool = false, gap: CGFloat = Theme.homeSidebarGap,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.homeSidebarIconGap) {
                if let icon { IconView(icon, size: Theme.homeSidebarIcon) }
                Text(title)
                    .font(ThemeFont.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.inkPrimary : dim ? Theme.inkTertiary : Theme.inkSecondary)
            // As far in on the right as on the left.
            .padding(.horizontal, Theme.panelPad + Theme.homeSidebarInset)
            .frame(height: Theme.listRow)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                .fill(on ? Theme.fillHighlight : hoveredRow == title ? Theme.fillHighlight : .clear)
                .padding(.horizontal, Theme.rowGap))
            .padding(.vertical, gap / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredRow = title } else if hoveredRow == title { hoveredRow = nil }
        }
    }

    /// A field in a row's place, the same size, for naming a folder.
    private func nameField(placeholder: String, onSubmit: @escaping () -> Void, onCancel: @escaping () -> Void) -> some View {
        // The folder's icon stays where the row had it, so the name does not
        // jump when the field takes the row's place.
        HStack(spacing: Theme.homeSidebarIconGap) {
            IconView(.folder, size: Theme.homeSidebarIcon)
            TextField(placeholder, text: $folderDraft)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .focused($folderFocused)
        }
        .foregroundStyle(Theme.inkPrimary)
        // As far in on the right as on the left.
        .padding(.horizontal, Theme.panelPad + Theme.homeSidebarInset)
        .frame(height: Theme.listRow)
        .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
            .fill(Theme.surfaceElevated)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusRow).strokeBorder(Theme.borderField, lineWidth: Theme.hairline))
            .padding(.horizontal, Theme.rowGap))
        .padding(.vertical, Theme.homeSidebarGap / 2)
        .onAppear { DispatchQueue.main.async { folderFocused = true } }
        .onSubmit(onSubmit)
        // Clicking away keeps what was typed.
        .onChange(of: folderFocused) { _, now in if !now { onSubmit() } }
        .onExitCommand(perform: onCancel)
    }

    /// Makes the folder if a name was typed; an empty field costs nothing.
    private func endNewFolder() {
        guard addingFolder else { return }
        addingFolder = false
        let name = folderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        folderDraft = ""
        guard !name.isEmpty, let url = library.newFolder(named: name) else { return }
        library.selectedFolder = url
    }

    // MARK: Folders

    @ViewBuilder private func folderRow(_ folder: Library.Folder) -> some View {
        if renamingFolder == folder.url {
            nameField(placeholder: "Folder name", onSubmit: { commitFolderRename(folder) },
                      onCancel: { renamingFolder = nil })
        } else {
            sidebarRow(folder.name, icon: .folder, on: !library.showsSettings && !library.showsTrash && library.selectedFolder == folder.url) {
                library.selectedFolder = folder.url
            }
            .background(dropHighlight(folder.url))
            .dropDestination(for: URL.self) { urls, _ in drop(urls, into: folder.url) } isTargeted: {
                target(folder.url, $0)
            }
            .rightClickMenu {
                let n = library.count(in: folder)
                return [
                    .item("Rename") {
                        addingFolder = false
                        folderDraft = folder.name
                        renamingFolder = folder.url
                    },
                    .item("Show in Finder") { library.reveal(folder) },
                    .separator,
                    // The count says what goes with it, before the click.
                    .item(n > 0 ? "Move Folder to Trash  (\(n) project\(n == 1 ? "" : "s"))" : "Move Folder to Trash", danger: true) {
                        library.moveToTrash(folder)
                    },
                ]
            }
        }
    }

    private func commitFolderRename(_ folder: Library.Folder) {
        guard renamingFolder == folder.url else { return }
        renamingFolder = nil
        library.rename(folder, to: folderDraft)
    }

    /// A row lights up while a card is held over it.
    private func dropHighlight(_ url: URL) -> some View {
        RoundedRectangle(cornerRadius: Theme.radiusRow)
            .strokeBorder(Theme.inkAccent, lineWidth: Theme.line)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow).fill(Theme.fillHighlight))
            .padding(.horizontal, Theme.rowGap)
            .padding(.vertical, Theme.homeSidebarGap / 2)
            .opacity(dropTarget == url ? 1 : 0)
    }

    private func target(_ url: URL, _ over: Bool) {
        if over { dropTarget = url } else if dropTarget == url { dropTarget = nil }
    }

    /// Cards dropped on the Trash go into it.
    private func dropInTrash(_ urls: [URL]) -> Bool {
        dropTarget = nil
        let projects = urls.map(\.standardizedFileURL).compactMap { url in library.items.first { $0.url == url } }
        guard !projects.isEmpty else { return false }
        for item in projects { library.moveToTrash(item) }
        return true
    }

    /// Cards dropped on a folder go into it; on All Projects, out of theirs.
    private func drop(_ urls: [URL], into folder: URL?) -> Bool {
        dropTarget = nil
        let projects = urls.map(\.standardizedFileURL).filter(library.isProject)
        guard !projects.isEmpty else { return false }
        for url in projects { library.move(url, to: folder) }
        return true
    }

    // MARK: Shelf

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(library.showsTrash ? "Trash" : library.folders.first { $0.url == library.selectedFolder }?.name ?? "All Projects")
                    .displayTitle(21)
                    .foregroundStyle(Theme.inkPrimary)
                Spacer(minLength: 0)
                // Search is the tab bar's, at its right end (9 December
                // 2026): the field that narrowed the shelf went with it.
                // The order, as an icon whose menu ticks the one in force
                // (9 December 2026: it was a field naming it).
                HeaderMenuButton(icon: .swap, title: nil, primary: false,
                                 help: "The order the projects are shown in: \(library.order.title)") {
                    Library.Order.allCases.map { order in
                        .item(order.title, checked: library.order == order) { library.order = order }
                    }
                }
                // Cards or a list, beside the order.
                HStack(spacing: 0) {
                    ViewModeButton(icon: .group, help: "Show as cards", on: !library.showsList) { library.showsList = false }
                    ViewModeButton(icon: .textAlignLeft, help: "Show as a list", on: library.showsList) { library.showsList = true }
                }
                .background(Capsule().fill(Theme.surfaceSunken))
                .overlay(Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))
                if library.showsTrash {
                    // Asks before deleting anything.
                    PanelButton(title: "Empty Trash", icon: .trash, disabled: library.trashed.isEmpty) { library.emptyTrash() }
                        .fixedSize()
                        .help("Delete every project in the Trash for good")
                } else {
                    // The one button that starts a project, in the accent, with
                    // both ways under it (it was two buttons).
                    HeaderMenuButton(icon: .plus, title: "Create new", primary: true, help: "A new project") {
                        [.item("Blank file", shortcut: "⌘N") { library.newProject() },
                         .item("Start from template") { library.pickingTemplate = true }]
                    }
                }
            }
            .padding(.leading, margin)
            // Wider than the title's own inset: a filled control that close to
            // the edge reads as though it is about to fall off it.
            .padding(.trailing, margin + 10)
            .frame(height: titleBlock)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())

            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)

            if library.showsTrash && library.shownItems.isEmpty {
                Text(library.filter.isEmpty ? "Trash is empty" : "Nothing in the Trash by that name")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            ScrollView {
                if library.showsList && !library.shownItems.isEmpty {
                    LazyVStack(spacing: Theme.space2) {
                        ForEach(library.shownItems) { item in projectRow(item) }
                    }
                    .padding(margin)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: card), spacing: gutter,
                                                 alignment: .topLeading)],
                              alignment: .leading, spacing: gutter) {
                        // An empty shelf shows where a project starts, in the
                        // place the first card will take.
                        if library.shownItems.isEmpty && library.filter.isEmpty { newProjectTile }
                        ForEach(library.shownItems) { item in projectCard(item) }
                    }
                    .padding(margin)
                }
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A card's worth of dashed outline with a plus: New Project, on an
    /// empty shelf.
    private var newProjectTile: some View {
        let side = card - cardPad * 2
        return Button { library.newProject() } label: {
            VStack(spacing: Theme.space8) {
                IconView(.plus, size: Theme.icon)
                Text("New Project").font(ThemeFont.label)
            }
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: thumbRadius)
                .strokeBorder(Theme.edge, style: StrokeStyle(lineWidth: Theme.hairline, dash: [5, 4])))
            .contentShape(Rectangle())
            .padding(.horizontal, cardPad)
            .padding(.top, cardPad)
        }
        .buttonStyle(.plain)
        .help("New Project (⌘N)")
    }

    private func projectCard(_ item: Library.Item) -> some View {
        let lit = hovered == item.url || renaming == item.url
        return VStack(alignment: .leading, spacing: 0) {
            // No ground of its own: the picture keeps its shape, as wide as
            // the card and as tall as that makes it, up to a square for a
            // tall one, with nothing filling around it.
            ProjectThumbnail(item: item, side: card - cardPad * 2, radius: thumbRadius, fillsWidth: true)

            Group {
                if renaming == item.url {
                    renameField(item)
                        .padding(.top, Theme.space8)
                } else {
                    // The Latest tag sits after the name, not on the picture.
                    HStack(spacing: Theme.space6) {
                        Text(item.name)
                            .font(ThemeFont.label)
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                        if library.isLatest(item) { LatestTag() }
                    }
                    .frame(height: Theme.latestTag)
                    .padding(.top, Theme.space8)
                    // The date only; in All Projects, after the folder it is in.
                    // In the Trash, the folder it came from and how long it
                    // has left there.
                    Text([library.selectedFolder == nil ? item.folder?.lastPathComponent : nil,
                          when(item)].compactMap { $0 }.joined(separator: " · "))
                        .font(ThemeFont.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .padding(.top, Theme.space3)
                }
            }
            .padding(.horizontal, captionInset)
        }
        .padding(.horizontal, cardPad)
        .padding(.top, cardPad)
        .padding(.bottom, cardFoot)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The soft highlight under the pointer, and nothing otherwise.
        .background(RoundedRectangle(cornerRadius: Theme.radiusPanel).fill(lit ? Theme.fillHighlight : .clear))
        .projectActions(item, in: self)
    }

    /// A project as one line of the list view (9 December 2026): a small
    /// picture, the name, then its folder and date at the right.
    private func projectRow(_ item: Library.Item) -> some View {
        let lit = hovered == item.url || renaming == item.url
        return HStack(spacing: Theme.space12) {
            ProjectThumbnail(item: item, side: Theme.homeListThumb, radius: Theme.radiusRow, tallest: Theme.homeListThumb * 9 / 16)
                .frame(width: Theme.homeListThumb, height: Theme.homeListThumb * 9 / 16)
            if renaming == item.url {
                renameField(item)
                    .frame(maxWidth: Theme.cardWidth)
            } else {
                Text(item.name)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)
                if library.isLatest(item) { LatestTag() }
            }
            Spacer(minLength: Theme.space12)
            Text(library.selectedFolder == nil ? item.folder?.lastPathComponent ?? "" : "")
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
            Text(when(item))
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .frame(width: Theme.homeListDate, alignment: .trailing)
        }
        .padding(.horizontal, Theme.space8)
        .padding(.vertical, Theme.space6)
        .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(lit ? Theme.fillHighlight : .clear))
        .projectActions(item, in: self)
    }

    /// When it was last edited; in the Trash, the days it has left there,
    /// or when it went in if the Trash keeps everything.
    private func when(_ item: Library.Item) -> String {
        guard library.isTrashed(item) else { return item.modified.formatted(date: .abbreviated, time: .omitted) }
        if let days = library.daysLeft(item) { return "\(days) day\(days == 1 ? "" : "s") left" }
        return (item.trashedOn ?? item.modified).formatted(date: .abbreviated, time: .omitted)
    }

    /// The field a project's name becomes while it is renamed.
    private func renameField(_ item: Library.Item) -> some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(ThemeFont.label)
            .foregroundStyle(Theme.inkPrimary)
            .focused($renameFocused)
            .padding(.horizontal, Theme.space6)
            .frame(height: Theme.panelRow - 2)
            .fieldGround()
            .onAppear { DispatchQueue.main.async { renameFocused = true } }
            .onSubmit { commitRename(item) }
            .onExitCommand { renaming = nil }
            .onChange(of: renameFocused) { _, now in if !now, renaming == item.url { commitRename(item) } }
    }

    /// What a project answers to, as a card or as a line of the list: the
    /// pointer, a click to open, a drag into a folder and its menu.
    fileprivate func actions<Content: View>(_ content: Content, for item: Library.Item) -> some View {
        content
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? item.url : (hovered == item.url ? nil : hovered) }
        // One in the Trash does not open: it has to be put back first.
        .onTapGesture { if renaming != item.url, !library.isTrashed(item) { library.open(item) } }
        // A tap gesture, as the card is also dragged into folders: told to
        // accessibility as a button that opens the project.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if renaming != item.url, !library.isTrashed(item) { library.open(item) } }
        .draggable(item.url)
        .rightClickMenu {
            library.isTrashed(item) ? [
                .item("Put Back") { library.putBack(item) },
                .item("Show in Finder") { library.reveal(item) },
                .item("Info") { library.info = item },
                .separator,
                .item("Delete for Good…", danger: true) { library.deleteForever(item) },
            ] : [
                .item("Open") { library.open(item) },
                .item("Rename") {
                    draft = item.name
                    renaming = item.url
                },
                .item("Duplicate") { library.duplicate(item) },
            ] + moveEntries(item) + [
                .item(library.isLatest(item) ? "Remove Production Tag" : "Tag as Production") {
                    library.setLatest(item, !library.isLatest(item))
                },
                .item("Show in Finder") { library.reveal(item) },
                .item("Info") { library.info = item },
                .separator,
                .item("Move to Trash", danger: true) { library.moveToTrash(item) },
            ]
        }
    }

    /// Move to, a submenu of every folder (11 December 2026, the user's
    /// request; it was a header over the folders in the menu itself), the
    /// one it is in ticked, and out of that one.
    private func moveEntries(_ item: Library.Item) -> [MenuEntry] {
        guard !library.folders.isEmpty else { return [] }
        var entries: [MenuEntry] = library.folders.map { folder in
            .item(folder.name, checked: item.folder == folder.url) { library.move(item.url, to: folder.url) }
        }
        if item.folder != nil {
            entries += [.separator, .item("Out of the Folder") { library.move(item.url, to: nil) }]
        }
        return [.submenu("Move to", entries)]
    }

    private func commitRename(_ item: Library.Item) {
        renaming = nil
        library.rename(item, to: draft)
    }
}

/// The saved thumbnail when there is one; otherwise the composition's shape
/// and ground, so an empty project still looks like its own frame. Fitted
/// inside the card's square with its own rounded corners and nothing behind.
struct ProjectThumbnail: View {
    let item: Library.Item
    /// The widest and tallest it may be.
    let side: CGFloat
    let radius: CGFloat
    /// The tallest it may be, when that is less than `side`.
    var tallest: CGFloat? = nil

    /// Width over height: the picture's, or the composition's.
    private var aspect: CGFloat {
        if let size = item.thumbnail?.size, size.width > 0, size.height > 0 { return size.width / size.height }
        if let c = item.composition, c.width > 0, c.height > 0 { return CGFloat(c.width) / CGFloat(c.height) }
        return 16 / 9
    }

    /// Sized from its proportions rather than by fitting into a square, which
    /// would hold the whole square open around a wide picture.
    private var size: CGSize {
        let fitted = aspect >= 1 ? CGSize(width: side, height: side / aspect) : CGSize(width: side * aspect, height: side)
        // In a list, never taller than a wide picture would be, so a tall
        // project does not make its line taller than the rest.
        guard let tallest, fitted.height > tallest else { return fitted }
        return CGSize(width: fitted.width * tallest / fitted.height, height: tallest)
    }

    /// As wide as the room it is given, whatever that is, and as tall as
    /// its proportions make it, up to 3 wide by 4 tall (the user's limit,
    /// 10 December 2026; nine sixteenths of its width for a day before): a taller picture
    /// is cut off there, its top showing (10 December 2026). `side` is
    /// not used then.
    var fillsWidth = false

    /// The tallest a width-filling picture's box goes, as width over height.
    private static let tallestBox: CGFloat = 3.0 / 4

    var body: some View {
        if fillsWidth {
            Color.clear
                .aspectRatio(max(aspect, Self.tallestBox), contentMode: .fit)
                .overlay(alignment: .top) {
                    picture.aspectRatio(aspect, contentMode: .fill)
                }
                .clipShape(RoundedRectangle(cornerRadius: radius))
        } else {
            picture
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: radius))
        }
    }

    @ViewBuilder private var picture: some View {
        if let thumbnail = item.thumbnail {
            Image(nsImage: thumbnail).resizable()
        } else if let composition = item.composition, composition.background.isTransparent {
            Checkerboard(cell: 4)
        } else if let composition = item.composition {
            Rectangle().fill(composition.background.color.opaque)
        } else {
            Rectangle().fill(Theme.fillHighlight)
        }
    }
}

/// A button in the shelf's header that opens a menu under itself: an icon
/// alone, or the accent-filled one with an icon and a name.
private struct HeaderMenuButton: View {
    let icon: Icon
    let title: String?
    let primary: Bool
    let help: String
    let entries: () -> [MenuEntry]

    @Environment(MenuHost.self) private var menus
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    var body: some View {
        // A real button, so a click always lands.
        Button {
            menus.show(entries(), at: CGPoint(x: frame.minX, y: frame.maxY + Theme.space4))
        } label: {
            HStack(spacing: Theme.space6) {
                IconView(icon, size: Theme.iconRow)
                if let title {
                    Text(title).font(primary ? ThemeFont.labelStrong : ThemeFont.label)
                    // It opens a menu, and says so.
                    if primary { IconView(.chevronDown, size: Theme.iconRow) }
                }
            }
            .foregroundStyle(primary ? Theme.inkPrimaryInverse : hovering ? Theme.inkPrimary : Theme.inkSecondary)
            .padding(.horizontal, title == nil ? 0 : Theme.space14)
            .frame(minWidth: Theme.button)
            .frame(height: Theme.button)
            .background(Capsule().fill(fill))
            .overlay { if !primary { Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title ?? help)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    private var fill: Color {
        if primary { return hovering ? Theme.fillPrimaryHover : Theme.fillPrimary }
        return hovering ? Theme.fillHighlight : .clear
    }
}

private extension View {
    /// A project's clicks, drag and menu, for its card and its list line.
    func projectActions(_ item: Library.Item, in home: HomeView) -> some View {
        home.actions(self, for: item)
    }
}

/// One of the two buttons that choose cards or a list: lit when in force.
private struct ViewModeButton: View {
    let icon: Icon
    let help: String
    let on: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(on ? Theme.inkSecondaryStrong : hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(width: Theme.button + Theme.space8, height: Theme.button)
                .background(Capsule().fill(on ? Theme.borderControl : .clear))
                .overlay(Capsule().strokeBorder(on ? Theme.borderControl : .clear, lineWidth: Theme.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The mark on a project tagged as the one in production: the current one
/// of its folder's versions. It read Latest for its first day (10 December
/// 2026), which the code's names still say.
struct LatestTag: View {
    var body: some View {
        // As the user drew it (9 December 2026): PROD in capitals inside
        // an outlined, round-cornered box, with no fill. Small and grey,
        // like the line under the name, so it takes little room.
        Text("PROD")
            .font(ThemeFont.tag)
            .kerning(Theme.hairline / 2)
            .foregroundStyle(Theme.inkTertiary)
            .padding(.horizontal, Theme.space4)
            .frame(height: Theme.latestTag)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusRow)
                .strokeBorder(Theme.inkTertiary, lineWidth: Theme.hairline))
            .fixedSize()
            .accessibilityLabel("Production")
    }
}
