import SwiftUI
import MotionModel
import MotionEditing
import Theme

/// The left panel: the project's name in the strip beside the traffic lights,
/// then the layer tree. The tree is for groupings and stacking order; the
/// timeline, a separate surface, is for actions.
struct LayersPanel: View {
    let document: ProjectDocument
    let store: ProjectStore
    @Bindable var editor: EditorModel
    let controller: EditorController

    @State private var renamingFile = false
    @State private var fileDraft = ""
    /// A new name shown at once while the file is moved to it, which takes a
    /// moment; the panel went back to the old name until it was done.
    @State private var pendingName: String?
    @State private var nameHover = false
    @FocusState private var fileFocused: Bool

    /// The groups and frames that are open, kept by the editor so they
    /// outlast the panel being hidden.
    private var expanded: Set<UUID> {
        get { editor.expandedLayers }
        nonmutating set { editor.expandedLayers = newValue }
    }
    /// Where a shift-click extends a run from.
    @State private var lastClicked: UUID?
    /// Where the list is scrolled to, set to bring a row into view.
    @State private var scroll = ScrollPosition()
    /// The stretch of the list in sight. Not watched: only read when a row
    /// is to be brought into view.
    @State private var sight = ListSight()
    /// Each row's own word on whether it is selected or under the pointer.
    @State private var lights = RowLights()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            PanelDivider()
            SectionHeader(title: "Layers", inset: Theme.layersHeadInset)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 0) {
                        soloSwitch
                        if !expanded.isEmpty {
                            IconButton(icon: .chevronUp, help: "Collapse all") { expanded = [] }
                        }
                    }
                    .padding(.trailing, Theme.buttonInset)
                }
            ScrollView {
                // Worked out once, not by every row scanning every layer.
                let masks = controller.project.maskIDs
                let animated = animatedLayers
                LazyVStack(spacing: Theme.homeSidebarGap) {
                    ForEach(rows) { row in
                        LayerRow(row: row, editor: editor, controller: controller, light: lights.light(for: row.id),
                                 isMask: masks.contains(row.id),
                                 isAnimated: animated.contains(row.id),
                                 isExpanded: expanded.contains(row.id),
                                 toggleExpanded: { toggle(row.id) },
                                 click: { click(row.id, NSEvent.modifierFlags) })
                            .id(row.id)
                    }
                }
                // As Home's sidebar has them: the same height, gap and
                // inset (the user's request, 11 December 2026).
                .padding(.horizontal, Theme.homeSidebarInset)
                .padding(.bottom, Theme.panelPad)
            }
            .frame(maxHeight: .infinity)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: ClosedRange<CGFloat>.self) { $0.visibleRect.minY...max($0.visibleRect.maxY, $0.visibleRect.minY) } action: { _, now in
                sight.rows = now
            }
            // A layer picked on the canvas, or one about to be renamed, has
            // its groups opened and is brought into view. Watched from a
            // view of its own (see `SelectionWatch`).
            .background(SelectionWatch(editor: editor, lights: lights, selected: selectionChanged, renaming: reveal))
        }
    }

    /// Selecting something inside a folded group opens the group, so the
    /// selection is never hidden in the list, and the first selected row is
    /// brought into view.
    private func selectionChanged() {
        let selection = editor.selection
        if !selection.isEmpty {
            // Every layer's parent from one walk: asking for each selected
            // layer's own way up searched the whole tree for every one.
            let parents = store.project.parents
            var open = expanded
            for id in selection {
                var current = id
                while let up = parents[current] {
                    open.insert(up)
                    current = up
                }
            }
            if open != expanded { expanded = open }
        }
        reveal()
    }

    /// Scrolls just far enough to show the first selected row (or the one
    /// being renamed), if it is out of sight: a turn on, once its group has
    /// opened. Rows are all one height, so where a row lies is its place in
    /// the list times that: asking the list to scroll to a row by its id
    /// had it measure every row before it, a third of the time a selection
    /// took in a project of thousands of layers (12 December 2026).
    private func reveal() {
        DispatchQueue.main.async {
            let wanted: Set<UUID> = editor.renaming.map { [$0] } ?? editor.selection
            guard let place = rowPlace(ofFirst: wanted) else { return }
            let pitch = Theme.listRow + Theme.homeSidebarGap
            let top = CGFloat(place) * pitch, bottom = top + Theme.listRow
            let seen = sight.rows
            if top < seen.lowerBound {
                scroll.scrollTo(y: top)
            } else if bottom > seen.upperBound {
                scroll.scrollTo(y: bottom - (seen.upperBound - seen.lowerBound))
            }
        }
    }

    /// Where in the list, counted from its top, the first of `ids` to show
    /// is. The same walk as `rows`, reading the layers where they are.
    private func rowPlace(ofFirst ids: Set<UUID>) -> Int? {
        guard !ids.isEmpty else { return nil }
        let open = expanded
        var place = 0
        func walk(_ layers: [Layer]) -> Bool {
            for i in layers.indices.reversed() {
                if ids.contains(layers[i].id) { return true }
                place += 1
                if layers[i].isGroup, open.contains(layers[i].id), walk(layers[i].children) { return true }
            }
            return false
        }
        return walk(store.project.layers) ? place : nil
    }

    /// Shown while any layer is soloed, lit, and switches them all off: a
    /// solo left on inside a folded group hid everything else on the canvas
    /// with nothing to say why, and is kept with the file.
    @ViewBuilder private var soloSwitch: some View {
        let soloed = soloedLayers
        if !soloed.isEmpty {
            Button { controller.perform(.setSoloed(soloed, false)) } label: {
                IconView(.solo, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkPrimary)
                    .frame(width: Theme.rowIconButton, height: Theme.listRow)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tip("Show all")
        }
    }

    /// Every layer with an action of its own, and every group or frame
    /// holding one, so a closed group still shows there is movement inside.
    /// One pass over the actions and one map of parents, never a search a row.
    private var animatedLayers: Set<UUID> {
        let project = store.project
        guard !project.actions.isEmpty else { return [] }
        let parents = project.parents
        var ids: Set<UUID> = []
        for action in project.actions {
            var current: UUID? = action.targetLayerID
            // Stops at the first one already in: its way up is in too.
            while let id = current, ids.insert(id).inserted { current = parents[id] }
        }
        return ids
    }

    private var soloedLayers: Set<UUID> {
        var ids: Set<UUID> = []
        store.project.forEachLayer { if $0.isSoloed { ids.insert($0.id) } }
        return ids
    }

    // MARK: Rows

    /// The tree flattened in the order the panel shows it: front at the top.
    private var rows: [LayerRowItem] {
        var out: [LayerRowItem] = []
        func walk(_ layers: [Layer], depth: Int, inTemplate: Bool = false) {
            for layer in layers.reversed() {
                out.append(LayerRowItem(layer: layer, depth: depth, isSlot: inTemplate))
                if layer.isGroup, expanded.contains(layer.id) { walk(layer.children, depth: depth + 1, inTemplate: layer.isTemplate) }
            }
        }
        walk(store.project.layers, depth: 0)
        return out
    }

    private func toggle(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    /// Click selects; Command adds or removes one; Shift selects the run from
    /// the last one clicked.
    private func click(_ id: UUID, _ modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift), let from = lastClicked, let a = rows.firstIndex(where: { $0.id == from }),
           let b = rows.firstIndex(where: { $0.id == id }) {
            // Through the controller, which lets go of the actions of
            // layers that leave the selection.
            controller.select(rows[min(a, b)...max(a, b)].map(\.id))
        } else if modifiers.contains(.command) {
            controller.select([id], extending: true)
            lastClicked = id
        } else {
            controller.select([id])
            lastClicked = id
        }
        // Delete, Duplicate and Copy are for layers after a click here, as
        // after one on the canvas, not for the actions last clicked.
        editor.focus = .canvas
    }

    // MARK: The file

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            if renamingFile {
                TextField("", text: $fileDraft)
                    .textFieldStyle(.plain)
                    .font(ThemeFont.title)
                    .foregroundStyle(Theme.inkPrimary)
                    .focused($fileFocused)
                    .onAppear { DispatchQueue.main.async { fileFocused = true } }
                    .onSubmit(commitFileName)
                    .onExitCommand { renamingFile = false }
                    .onChange(of: fileFocused) { _, now in if !now, renamingFile { commitFileName() } }
            } else {
                HStack(spacing: Theme.space6) {
                    Text(pendingName ?? document.name)
                        .font(ThemeFont.title)
                        .foregroundStyle(Theme.inkPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, Theme.space4)
                        .padding(.vertical, Theme.space1)
                        .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                            .fill(nameHover ? Theme.fillHighlight : .clear))
                        .padding(.horizontal, -Theme.space4)
                        .contentShape(Rectangle())
                        .onHover { nameHover = $0 }
                        .tip("Rename")
                        .highPriorityGesture(TapGesture().onEnded {
                            fileDraft = document.name
                            renamingFile = true
                        })
                    // Its own view, so only it is drawn again as AI apps
                    // come and go.
                    AgentMark()
                }
            }
            Text(document.folderName)
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.layersHeadInset)
        // The panel's header, under the tab bar, which has the window's
        // buttons and Home now (8 December 2026).
        .padding(.vertical, Theme.space14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commitFileName() {
        renamingFile = false
        let wanted = fileDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wanted.isEmpty, wanted != document.name, !wanted.contains("/") { pendingName = wanted }
        document.rename(to: fileDraft) { _ in pendingName = nil }
        UnitField.leaveField()
    }
}

/// The stretch of the layer list in sight, top and bottom, in the list's
/// own space. A plain object, so the panel is not drawn again as it scrolls.
private final class ListSight {
    var rows: ClosedRange<CGFloat> = 0...0
}

/// Whether one row is selected, and whether its layer is under the pointer
/// on the canvas: all a row needs to know of either.
@Observable private final class RowLight {
    var selected = false
    var hovered = false
}

/// Every row's `RowLight`, switched as the selection and the hovered layer
/// change. Each row read the editor's whole selection and its hovered layer
/// for itself, so every row in sight was drawn again whenever either
/// changed, for one row's look or two: with the panel worked out again too
/// (see `SelectionWatch`), 23 ms of the 31 a selection took in the user's
/// Revamp 08 (12 December 2026), and the same again for every layer the
/// pointer crossed on the canvas. Now only the rows that change are told.
private final class RowLights {
    private var lights: [UUID: RowLight] = [:]
    private var selection: Set<UUID> = []
    private var hovered: UUID?

    func light(for id: UUID) -> RowLight {
        if let made = lights[id] { return made }
        let made = RowLight()
        made.selected = selection.contains(id)
        made.hovered = hovered == id
        lights[id] = made
        return made
    }

    func select(_ now: Set<UUID>) {
        for id in selection.symmetricDifference(now) { lights[id]?.selected = now.contains(id) }
        selection = now
    }

    func hover(_ now: UUID?) {
        guard now != hovered else { return }
        if let hovered { lights[hovered]?.hovered = false }
        if let now { lights[now]?.hovered = true }
        hovered = now
    }
}

/// Watches the selection, the hovered layer and the layer being renamed
/// for the layers panel. A view of its own so that the panel does not read
/// them itself: reading the selection had the whole panel worked out again
/// at every selection (its rows, the masks, which layers are animated,
/// each a walk of the project).
private struct SelectionWatch: View {
    let editor: EditorModel
    let lights: RowLights
    let selected: () -> Void
    let renaming: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: editor.selection, initial: true) { _, now in
                lights.select(now)
                selected()
            }
            .onChange(of: editor.hoveredLayer, initial: true) { _, now in lights.hover(now) }
            .onChange(of: editor.renaming) { _, id in if id != nil { renaming() } }
    }
}

struct LayerRowItem: Identifiable {
    let layer: Layer
    let depth: Int
    /// One of a template's slots.
    var isSlot = false
    var id: UUID { layer.id }
}

/// One layer in the list: its kind, its name, and the switches that act on
/// it. The switches show under the pointer, or while they are on, so a list
/// of ordinary layers stays quiet.
private struct LayerRow: View {
    let row: LayerRowItem
    let editor: EditorModel
    let controller: EditorController
    /// Whether the row is selected, or its layer hovered on the canvas.
    let light: RowLight
    /// Used as another layer's mask.
    let isMask: Bool
    /// It has actions, or holds a layer that does.
    var isAnimated = false
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    let click: () -> Void

    @State private var hovering = false
    @State private var draft = ""
    /// Where a drag over this row would land, while one is.
    @State private var dropEdge: DropEdge?
    @FocusState private var nameFocused: Bool

    private var layer: Layer { row.layer }
    private var selected: Bool { light.selected }
    /// Hovered here or on the canvas: either way the row shows its hover
    /// state, switches and all.
    private var lit: Bool { hovering || light.hovered }


    var body: some View {
        HStack(spacing: Theme.space4) {
            Color.clear.frame(width: CGFloat(row.depth) * 12, height: 1)
            if layer.isGroup {
                Button(action: toggleExpanded) {
                    IconView(.chevronRight, size: Theme.iconSmall)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: Theme.disclosure, height: Theme.listRow)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: Theme.disclosure, height: Theme.hairline)
            }
            // An empty slot reads as a picture still to come.
            IconView(isMask ? .mask : layer.isGuide ? .guide : row.isSlot && layer.slotMedia == nil ? .image : layer.icon, size: Theme.iconRow)
                .opacity(row.isSlot && layer.slotMedia == nil ? 0.45 : 1)
                .foregroundStyle(selected ? Theme.inkPrimary : Theme.inkSecondary)
                .tip(isMask ? "Mask" : layer.isGuide ? "Guide" : "")
            name
            Spacer(minLength: 0)
            if isAnimated {
                Circle()
                    .fill(selected ? Theme.inkPrimary : Theme.inkTertiary)
                    .frame(width: Theme.space5, height: Theme.space5)
                    .frame(width: Theme.space12, height: Theme.listRow)
                    .tip("Has actions")
                    .accessibilityLabel("Animated")
            }
            if layer.isSoloed || lit {
                toggle(.solo, on: layer.isSoloed, help: layer.isSoloed ? "Unsolo" : "Solo: show only this") {
                    controller.perform(.setSoloed(switched, !layer.isSoloed))
                }
            }
            if layer.isLocked || lit {
                toggle(layer.isLocked ? .lock : .unlock, on: layer.isLocked, help: layer.isLocked ? "Unlock" : "Lock") {
                    controller.perform(.setLocked(switched, !layer.isLocked))
                }
            }
            if !layer.isVisible || lit {
                toggle(layer.isVisible ? .eye : .eyeSlash, on: !layer.isVisible, help: layer.isVisible ? "Hide" : "Show") {
                    controller.perform(.setVisible(switched, !layer.isVisible))
                }
            }
        }
        .padding(.leading, Theme.space2)
        .padding(.trailing, Theme.space4)
        .frame(height: Theme.listRow)
        .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
            .fill(selected ? Theme.fillHighlight : lit ? Theme.fillHighlight : .clear))
        // Where a dragged layer will land: a line along the top for in
        // front of this row, along the bottom for behind it, and the row
        // outlined for inside a group. One outline for all three left the
        // result to be guessed.
        .overlay(alignment: dropEdge == .below ? .bottom : .top) {
            switch dropEdge {
            case .into: RoundedRectangle(cornerRadius: Theme.radiusRow).strokeBorder(Theme.inkAccent, lineWidth: Theme.line)
            case .above, .below: Capsule().fill(Theme.inkAccent).frame(height: 2)
            case nil: EmptyView()
            }
        }
        .opacity(layer.isVisible ? 1 : 0.5)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            // Shared with the canvas, which outlines the layer. Leaving only
            // clears it if nothing else has taken it since.
            if inside { editor.hoveredLayer = layer.id } else if editor.hoveredLayer == layer.id { editor.hoveredLayer = nil }
        }
        // A double-click renames, as in Figma. Read from the click itself
        // rather than a second tap gesture, which would hold every single
        // click back until it knew no second one was coming.
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { editor.renaming = layer.id } else { click() }
        }
        // The row is a tap gesture, not a button (it is also dragged, and
        // holds buttons of its own), so it is told to accessibility as one:
        // VoiceOver reads the layer's name and can press it, and so can a
        // test that presses by accessibility.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(layer.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { click() }
        .rightClickMenu(menu)
        .draggable(dragged.map(\.uuidString).joined(separator: ",")) {
            DragLabel(row: self)
        }
        .onDrop(of: [.utf8PlainText], delegate: RowDrop(edge: { edge(at: $0) }, shown: $dropEdge) { ids, edge in
            _ = drop(ids, edge: edge)
        })
    }

    /// What is under the pointer as the row is dragged: its name, or how
    /// many layers go with it. A view of its own, so that the count is
    /// worked out when a drag shows it: in the row's own body it was a walk
    /// of the whole project for every selected row, at every selection.
    private struct DragLabel: View {
        let row: LayerRow

        var body: some View {
            let count = row.dragged.count
            Text(count > 1 ? "\(count) layers" : row.layer.name)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.horizontal, Theme.space8)
                .frame(height: Theme.control)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(Theme.surfaceElevated))
        }
    }

    /// What a drag of this row carries: every selected layer when the row
    /// is one of them, otherwise the row's own.
    private var dragged: [UUID] {
        selected && editor.selection.count > 1 ? controller.selectedLayers.map(\.id) : [layer.id]
    }

    @ViewBuilder private var name: some View {
        if editor.renaming == layer.id {
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .focused($nameFocused)
                .onAppear {
                    draft = layer.name
                    DispatchQueue.main.async { nameFocused = true }
                }
                .onSubmit(commit)
                .onExitCommand { editor.renaming = nil }
                .onChange(of: nameFocused) { _, now in if !now, editor.renaming == layer.id { commit() } }
        } else {
            // The re-DS layer row: the strong secondary ink, and the primary
            // a step heavier when selected, as Home's sidebar rows.
            Text(layer.name)
                .font(selected ? ThemeFont.labelMedium : ThemeFont.label)
                .foregroundStyle(selected ? Theme.inkPrimary : Theme.inkSecondaryStrong)
                .lineLimit(1)
        }
    }

    private func commit() {
        editor.renaming = nil
        if draft != layer.name { controller.perform(.renameLayer(layer.id, draft)) }
        // The field goes, so the keyboard goes back to the canvas: left
        // nowhere, Space and the tool keys did nothing until a click.
        UnitField.leaveField()
    }

    /// The layers a switch on this row changes: every selected layer when
    /// the row is one of them, as the timeline's eye and the layer menu do.
    private var switched: Set<UUID> { controller.switched(by: layer) }

    private func toggle(_ icon: Icon, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(on ? Theme.inkPrimary : Theme.inkTertiary)
                .frame(width: Theme.rowIconButton, height: Theme.listRow)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tip(help)
        .accessibilityLabel(help)
    }

    private func edge(at location: CGPoint) -> DropEdge {
        let h = Theme.listRow
        if layer.isGroup, location.y > h / 3, location.y < h * 2 / 3 { return .into }
        return location.y < h / 2 ? .above : .below
    }

    /// Above a row is in front of it, below is behind it, and the middle of a
    /// group is inside it, in front of what it holds.
    private func drop(_ ids: [UUID], edge: DropEdge) -> Bool {
        let project = controller.project
        let moving = ids.filter { $0 != layer.id }
        guard !moving.isEmpty else { return false }
        // Moved so they stay where they are on the canvas, whatever group or
        // frame they leave or join.
        if edge == .into {
            return controller.perform(Arrangement.move(moving, to: layer.id, index: nil, in: project))
        }
        guard let location = project.location(of: layer.id) else { return false }
        let siblings = (location.parentID.flatMap { project.layer(withID: $0)?.children } ?? project.layers)
            .filter { !moving.contains($0.id) }
        guard let at = siblings.firstIndex(where: { $0.id == layer.id }) else { return false }
        return controller.perform(Arrangement.move(moving, to: location.parentID, index: edge == .above ? at + 1 : at, in: project))
    }

    private func menu() -> [MenuEntry] {
        if !selected { controller.select([layer.id]) }
        editor.focus = .canvas
        return controller.layerMenu(for: layer)
    }
}

extension EditorController {
    /// What a right-click on a layer offers, in the layers panel and on the
    /// canvas alike. The layer is selected first.
    func layerMenu(for layer: Layer) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            // The name is edited in its row, so the panel is shown first.
            .item("Rename", shortcut: "⌘R") {
                self.editor.showLayers = true
                self.editor.renaming = layer.id
            },
            .item("Duplicate", shortcut: "⌘D") { self.duplicateSelectedLayers() },
            .separator,
            .item("Cut", shortcut: "⌘X") { self.copySelectedLayers(); self.deleteSelectedLayers() },
            .item("Copy", shortcut: "⌘C") { self.copySelectedLayers() },
            .item("Paste", disabled: !canPaste, shortcut: "⌘V") { self.paste() },
            .separator,
            .item("Bring to Front", shortcut: "⌥⌘]") { self.restack(.front) },
            .item("Bring Forward", shortcut: "⌘]") { self.restack(.forward) },
            .item("Send Backward", shortcut: "⌘[") { self.restack(.backward) },
            .item("Send to Back", shortcut: "⌥⌘[") { self.restack(.back) },
            .separator,
            .item("Flip Horizontal", shortcut: "⇧H") { self.flipSelection(horizontal: true) },
            .item("Flip Vertical", shortcut: "⇧V") { self.flipSelection(horizontal: false) },
            .separator,
            .item("Group Selection", shortcut: "⌘G") { self.groupSelection() },
            .item("Frame Selection", shortcut: "⌥⌘G") { self.frameSelection() },
        ]
        if layer.isGroup { entries.append(.item("Ungroup", shortcut: "⇧⌘G") { self.ungroupSelection() }) }
        entries.append(layer.isMask ? .item("Remove Mask") { self.removeMask(layer.id) }
                                    : .item("Use as Mask", shortcut: "⌃⌘M") { self.useSelectionAsMask() })
        if canBeGuide(layer) {
            let guides = switched(by: layer)
            entries.append(.item(layer.isGuide ? "Remove Guide" : "Use as Guide") { self.perform(.setGuide(guides, !layer.isGuide)) })
        }
        // Style is the design's, so it is copied and pasted in Design.
        if editor.mode == .design, LayerStyle.takes(layer) {
            entries += [.separator, .item("Copy Style", shortcut: "⌥⌘C") { self.copyStyle(of: layer) }]
            if canPasteStyle { entries.append(.item("Paste Style", shortcut: "⌥⌘V") { self.pasteStyle() }) }
        }
        // Copied actions go onto this layer, or every selected one it is among.
        if editor.mode == .animate, canPasteActions {
            let onto = editor.selection.contains(layer.id) ? selectedLayers : [layer]
            entries += [.separator, .item(copiedActionCount == 1 ? "Paste Action" : "Paste Actions") { self.pasteActions(onto: onto) }]
        }
        // Every selected layer when this is one of them, as Delete,
        // Duplicate and Group in this menu already take the selection.
        let ids = switched(by: layer)
        entries += [
            .separator,
            .item(layer.isSoloed ? "Unsolo" : "Solo") { self.perform(.setSoloed(ids, !layer.isSoloed)) },
            .item(layer.isLocked ? "Unlock" : "Lock", shortcut: "⇧⌘L") { self.perform(.setLocked(ids, !layer.isLocked)) },
            .item(layer.isVisible ? "Hide" : "Show", shortcut: "⇧⌘H") { self.perform(.setVisible(ids, !layer.isVisible)) },
            .separator,
            .item("Delete", shortcut: "⌫", danger: true) { self.deleteSelectedLayers() },
        ]
        return entries
    }

    /// The layers a switch or menu item on `layer` changes: the whole
    /// selection when `layer` is in it, otherwise the layer alone.
    func switched(by layer: Layer) -> Set<UUID> {
        editor.selection.contains(layer.id) ? editor.selection : [layer.id]
    }
}

extension Layer {
    var icon: Icon {
        switch content {
        case .shape(let shape) where shape.pictureIndex != nil && shape.geometry.isRectangle:
            // A picture is a rectangle filled with it, but reads as a
            // picture. Any other shape with one is still that shape.
            return .image
        case .shape(let shape):
            switch shape.geometry {
            case .rectangle: return .rectangle
            case .ellipse: return .ellipse
            case .line: return .line
            case .polygon: return .polygon
            case .star: return .star
            case .path: return .pen
            }
        case .text: return .text
        case .video: return .video
        case .audio: return .audio
        case .model: return .object
        // A template is a frame, but reads as its own kind.
        case .group(let g): return g.template != nil ? .templateLayer : g.frame == nil ? .group : .frame
        }
    }
}

enum TimeFormat {
    /// `5s`, `2.5s`, `1:05.25`.
    static func seconds(_ t: Double) -> String {
        let minutes = Int(t / 60)
        let rest = t - Double(minutes * 60)
        var s = String(format: "%.2f", rest)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        if minutes == 0 { return s + "s" }
        return "\(minutes):" + (rest < 10 ? "0" : "") + s
    }

    /// `0:02.50`, the playhead readout.
    static func clock(_ t: Double) -> String {
        let minutes = Int(t / 60)
        let rest = t - Double(minutes * 60)
        return String(format: "%d:%05.2f", minutes, rest)
    }
}

/// Where a layer dropped on a row lands: in front of it, inside it (a
/// group), or behind it.
private enum DropEdge: Sendable { case above, into, below }

/// A drag of layers over a row: says where it would land as the pointer
/// moves (a plain drop destination only says that it is over the row), and
/// hands over the layers when it is let go.
private struct RowDrop: DropDelegate {
    let edge: (CGPoint) -> DropEdge
    @Binding var shown: DropEdge?
    let perform: @MainActor @Sendable ([UUID], DropEdge) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.utf8PlainText]) }
    func dropEntered(info: DropInfo) { shown = edge(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let now = edge(info.location)
        if shown != now { shown = now }
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { shown = nil }

    func performDrop(info: DropInfo) -> Bool {
        let at = edge(info.location)
        shown = nil
        guard let provider = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            let ids = ((text as? String) ?? "").split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            Task { @MainActor in perform(ids, at) }
        }
        return true
    }
}
