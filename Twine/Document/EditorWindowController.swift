import AppKit
import Theme
import SwiftUI
import MotionEditing
import MotionExport

/// A project's editor: its tab in the app's one window (`MainWindow`). It
/// holds no window of its own (AppKit's documents want a window controller,
/// and closing one with a window would close the app's): its views, kept for
/// as long as the project is open, are put in the window while its tab
/// shows (`OpenProjects`). The window's controller passes the menus'
/// commands here, so the View menu's commands find the editor.
final class EditorWindowController: NSWindowController, NSMenuItemValidation {
    private let editor: EditorModel
    let controller: EditorController
    let menus = MenuHost()
    /// The tab's views, made once: kept while the tab is set aside, so it
    /// comes back with its scroll places, open groups and zoom as they were.
    let content: NSView

    init(document: ProjectDocument, store: ProjectStore) {
        editor = document.editor
        controller = EditorController(store: store, editor: document.editor)
        controller.document = document
        let root = EditorView(document: document, store: store, editor: editor, controller: controller)
            .environment(menus)
        content = NSHostingView(rootView: root)
        super.init(window: nil)
        shouldCascadeWindows = false
        editor.exports.request = { [weak self] in self?.export($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    /// AppKit shows a document's windows when it opens, and again when it
    /// is opened while already open: either way its tab shows.
    override func showWindow(_ sender: Any?) {
        guard let document = document as? ProjectDocument else { return }
        OpenProjects.shared.show(document)
    }

    /// The window the tab shows in, the app's one.
    private var hostWindow: NSWindow { MainWindow.window }

    // MARK: The project's own commands

    /// The File menu's commands that are the project's (`NSDocument`'s) to
    /// answer. AppKit finds a document through the window's own controller,
    /// which has none now, so the showing tab's editor answers for its
    /// project and hands each one on.
    private nonisolated static let projectCommands: Set<Selector> = [
        #selector(NSDocument.save(_:)), #selector(NSDocument.duplicate(_:)), #selector(NSDocument.rename(_:)),
        #selector(NSDocument.move(_:)), #selector(NSDocument.browseVersions(_:)), #selector(NSDocument.showInFinder(_:)),
    ]

    /// The project, read on the main thread, where menus ask.
    private nonisolated var projectForCommands: AnyObject? {
        guard Thread.isMainThread else { return nil }
        nonisolated(unsafe) var found: AnyObject?
        MainActor.assumeIsolated { found = document }
        return found
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        if let selector, Self.projectCommands.contains(selector) { return projectForCommands != nil }
        return super.responds(to: selector)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        if let selector, Self.projectCommands.contains(selector) { return projectForCommands }
        return super.forwardingTarget(for: selector)
    }

    /// The tab is put aside for another: typing finishes, menus close and
    /// playback stops. Everything else stays as it is for its return. An
    /// export carries on.
    func setAside() {
        menus.dismiss()
        editor.search = nil
        controller.finishEditing()
        controller.stop()
        // The export screen's preview too: a tab out of sight plays nothing.
        editor.exportPlayer?.pause()
        // Home may show next: a picture that saves have left behind is drawn.
        (document as? ProjectDocument)?.refreshThumbnailIfStale()
        // Left out of sight, it gives its pictures' memory back.
        lettingGo?.invalidate()
        let timer = Timer(timeInterval: Self.asideBeforeLettingGo, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGoOfPictures() }
        }
        RunLoop.main.add(timer, forMode: .common)
        lettingGo = timer
    }

    /// A tab out of sight this long lets go of its pictures and video
    /// (11 December 2026): each heavy project kept several hundred
    /// megabytes of them for as long as it was open, shown or not. Not at
    /// once, so going Home and straight back finds everything as it was.
    private static let asideBeforeLettingGo = 30.0
    private var lettingGo: Timer?

    /// The tab is showing again.
    func cameBack() {
        lettingGo?.invalidate()
        lettingGo = nil
    }

    /// Lets go of the pictures and video the canvas holds, now: its time
    /// out of sight is up, or the system is short of memory. They are read
    /// again, aside, when the tab shows.
    func letGoOfPictures() {
        lettingGo?.invalidate()
        lettingGo = nil
        controller.letGoOfPictures()
    }

    /// Closes the tab's project: typing finishes, playback, menus and any
    /// export stop, and the project closes once it has saved.
    func leave(then: @escaping () -> Void) {
        menus.dismiss()
        controller.finishEditing()
        controller.closeDown()
        controller.stop()
        editor.exports.cancel()
        let document = document as? ProjectDocument
        document?.removeWindowController(self)
        if let document { document.closeAfterSaving(then: then) } else { then() }
    }

    /// The window is closing, which quits. The project is saved here, not
    /// left to the quit: a window of its own used to save it as it closed,
    /// and every open project has changes of its own to keep.
    func windowClosing() {
        menus.dismiss()
        controller.finishEditing()
        controller.closeDown()
        editor.exports.cancel()
        // The save is written on a background thread: the quit that
        // follows waits for it (`AppDelegate.whenProjectsSaved`).
        (document as? ProjectDocument)?.whenSaved {}
    }

    // MARK: Dropped files

    /// Pictures, video, sound and SVGs dropped on the timeline or a panel
    /// come in at the middle of the composition. The canvas takes its own
    /// drops, where they land. (The window hands these to its delegate.)
    @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? [] : .copy
    }

    @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFiles(sender)
        guard !urls.isEmpty else { return false }
        controller.importMedia(urls)
        return true
    }

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { MediaImport.kind(of: $0) != nil }
    }

    // MARK: File menu

    /// Brings up the export panel, or with it up, exports as it is set.
    @objc func exportFile(_ sender: Any?) {
        if editor.showExport { export(nil) } else { controller.openExport() }
    }
    /// A PNG of what the canvas shows, whatever the Export section has chosen.
    @objc func exportFrame(_ sender: Any?) { export(.png) }

    private func export(_ format: ExportFormat?) {
        controller.stop()
        editor.exports.begin(format: format, project: controller.project, time: editor.time,
                             design: editor.mode == .design, name: exportName,
                             media: (document as? ProjectDocument)?.mediaURLs ?? [:], window: hostWindow)
    }

    /// Asks for pictures, video or sound to bring in as layers.
    @objc func importMedia(_ sender: Any?) {
        let window = hostWindow
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MediaImport.types
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self, weak panel] response in
            guard response == .OK, let urls = panel?.urls else { return }
            self?.controller.importMedia(urls)
        }
    }

    /// The project's name without its extension, which Finder shows in
    /// `displayName` when extensions are on.
    private var exportName: String { projectName }

    /// The project's name, for the window's title.
    var projectName: String {
        let document = document as? NSDocument
        return document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "Untitled"
    }

    // MARK: View menu

    @objc func toggleLayersPanel(_ sender: Any?) { editor.showLayers.toggle() }
    @objc func toggleInspectorPanel(_ sender: Any?) { editor.showInspector.toggle() }
    @objc func switchToDesignMode(_ sender: Any?) { controller.setMode(.design) }
    @objc func switchToAnimateMode(_ sender: Any?) { controller.setMode(.animate) }
    @objc func toggleMode(_ sender: Any?) { controller.toggleMode() }

    // MARK: Edit menu

    @objc func delete(_ sender: Any?) { controller.deleteSelection() }
    @objc override func selectAll(_ sender: Any?) { controller.selectAll() }
    @objc func copy(_ sender: Any?) { controller.copySelection() }
    @objc func cut(_ sender: Any?) { controller.cutSelection() }
    @objc func paste(_ sender: Any?) { controller.paste() }
    @objc func duplicateLayers(_ sender: Any?) { controller.duplicateSelection() }
    @objc func renameLayer(_ sender: Any?) {
        guard controller.selection.count == 1 else { return }
        editor.showLayers = true
        editor.renaming = controller.selection.first
    }
    @objc func copyStyle(_ sender: Any?) { controller.copyStyle() }
    @objc func pasteStyle(_ sender: Any?) { controller.pasteStyle() }
    @objc func copyEasing(_ sender: Any?) { controller.copyEasing() }
    @objc func pasteEasing(_ sender: Any?) { controller.pasteEasing() }
    @objc func groupLayers(_ sender: Any?) { controller.groupSelection() }
    @objc func ungroupLayers(_ sender: Any?) { controller.ungroupSelection() }
    @objc func frameLayers(_ sender: Any?) { controller.frameSelection() }
    @objc func useAsMask(_ sender: Any?) { controller.useSelectionAsMask() }
    @objc func toggleGuide(_ sender: Any?) { controller.toggleGuideSelection() }
    @objc func bringForward(_ sender: Any?) { controller.restack(.forward) }
    @objc func sendBackward(_ sender: Any?) { controller.restack(.backward) }
    @objc func bringToFront(_ sender: Any?) { controller.restack(.front) }
    @objc func sendToBack(_ sender: Any?) { controller.restack(.back) }
    @objc func toggleLock(_ sender: Any?) { controller.toggleLockSelection() }
    @objc func toggleHide(_ sender: Any?) { controller.toggleHideSelection() }
    @objc func flipHorizontal(_ sender: Any?) { controller.flipSelection(horizontal: true) }
    @objc func flipVertical(_ sender: Any?) { controller.flipSelection(horizontal: false) }

    // MARK: Playback menu

    @objc func togglePlayback(_ sender: Any?) { controller.togglePlay() }
    @objc func previousFrame(_ sender: Any?) { controller.step(-1) }
    @objc func nextFrame(_ sender: Any?) { controller.step(1) }
    @objc func goToStart(_ sender: Any?) { controller.jumpToStart() }
    @objc func previousEdge(_ sender: Any?) { controller.jumpToEdge(forward: false) }
    @objc func nextEdge(_ sender: Any?) { controller.jumpToEdge(forward: true) }

    /// Raises the stagger card over the top of the timeline.
    @objc func staggerActions(_ sender: Any?) {
        guard let height = hostWindow.contentView?.bounds.height else { return }
        let origin = CGPoint(x: Theme.floatGap,
                             y: height - editor.timelineHeight + Theme.barRow + 4)
        menus.showPopup(at: origin) {
            StaggerCard(controller: controller) { [menus] in menus.dismiss() }
        }
    }
    @objc func goToEnd(_ sender: Any?) { controller.jumpToEnd() }
    @objc func toggleLoop(_ sender: Any?) { editor.loops.toggle() }
    @objc func toggleSnapping(_ sender: Any?) { editor.snaps.toggle() }
    @objc func toggleShortcuts(_ sender: Any?) { editor.showShortcuts.toggle() }

    /// Raises the ⌘K search card, or with it up, puts it away. What it
    /// offers is gathered first, while the canvas has the keyboard, so the
    /// menu commands are judged as the menus would judge them.
    @objc func showSearch(_ sender: Any?) {
        guard editor.search == nil else {
            editor.search = nil
            hostWindow.makeFirstResponder((hostWindow as? ChromelessWindow)?.preferredResponder)
            return
        }
        guard !OnboardingState.shared.isShowing, !editor.showExport else { return }
        menus.dismiss()
        controller.finishEditing()
        editor.showShortcuts = false
        editor.search = controller.searchSource()
    }

    // MARK: Arrange

    /// The menu item's tag is the edge's place in `Alignment.Edge.allCases`.
    @objc func alignLayers(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, Alignment.Edge.allCases.indices.contains(tag) else { return }
        controller.align(Alignment.Edge.allCases[tag])
    }
    @objc func distributeHorizontally(_ sender: Any?) { controller.distribute(.x) }
    @objc func distributeVertically(_ sender: Any?) { controller.distribute(.y) }

    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) { controller.canvas?.zoom(by: 2) }
    @objc func zoomOut(_ sender: Any?) { controller.canvas?.zoom(by: 0.5) }
    @objc func zoomToFit(_ sender: Any?) { controller.canvas?.fitToWindow(animated: true) }
    @objc func zoomToActualSize(_ sender: Any?) { controller.canvas?.zoomToActualSize() }
    @objc func zoomToSelection(_ sender: Any?) { controller.canvas?.zoomToSelection() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasSelection = !controller.selection.isEmpty
        switch item.action {
        case #selector(exportFile(_:)), #selector(exportFrame(_:)):
            return !editor.exports.isExporting
        case #selector(delete(_:)), #selector(copy(_:)), #selector(cut(_:)), #selector(duplicateLayers(_:)),
             #selector(groupLayers(_:)), #selector(frameLayers(_:)), #selector(useAsMask(_:)), #selector(toggleGuide(_:)),
             #selector(toggleLock(_:)), #selector(toggleHide(_:)),
             #selector(flipHorizontal(_:)), #selector(flipVertical(_:)), #selector(bringForward(_:)), #selector(sendBackward(_:)),
             #selector(bringToFront(_:)), #selector(sendToBack(_:)):
            return hasSelection
        case #selector(zoomToSelection(_:)):
            return hasSelection
        case #selector(renameLayer(_:)):
            return controller.selection.count == 1
        case #selector(ungroupLayers(_:)):
            return controller.selectedLayers.contains(where: \.isGroup)
        case #selector(paste(_:)):
            return controller.canPaste
        case #selector(togglePlayback(_:)):
            item.title = (editor.isPlaying ? "Pause" : "Play") + "    Space"
            return editor.mode == .animate
        case #selector(previousFrame(_:)), #selector(nextFrame(_:)), #selector(goToStart(_:)), #selector(goToEnd(_:)),
             #selector(previousEdge(_:)), #selector(nextEdge(_:)):
            return editor.mode == .animate
        case #selector(copyStyle(_:)):
            return controller.canCopyStyle
        case #selector(pasteStyle(_:)):
            return controller.canPasteStyle
        case #selector(copyEasing(_:)):
            return controller.canCopyEasing
        case #selector(pasteEasing(_:)):
            return controller.canPasteEasing
        case #selector(staggerActions(_:)):
            return editor.mode == .animate && controller.selectedActions.count > 1
        case #selector(toggleLoop(_:)):
            item.state = editor.loops ? .on : .off
        case #selector(toggleSnapping(_:)):
            item.state = editor.snaps ? .on : .off
        case #selector(toggleShortcuts(_:)):
            item.state = editor.showShortcuts ? .on : .off
        case #selector(alignLayers(_:)):
            return controller.canAlign
        case #selector(distributeHorizontally(_:)), #selector(distributeVertically(_:)):
            return controller.canDistribute
        case #selector(selectAll(_:)):
            return !controller.project.layers.isEmpty
        case #selector(toggleLayersPanel(_:)):
            item.title = editor.showLayers ? "Hide Layers" : "Show Layers"
        case #selector(toggleInspectorPanel(_:)):
            item.title = editor.showInspector ? "Hide Inspector" : "Show Inspector"
        case #selector(switchToDesignMode(_:)):
            item.state = editor.mode == .design ? .on : .off
        case #selector(switchToAnimateMode(_:)):
            item.state = editor.mode == .animate ? .on : .off
        default:
            break
        }
        return true
    }
}
