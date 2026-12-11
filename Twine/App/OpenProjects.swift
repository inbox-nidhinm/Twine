import AppKit
import Observation

/// The projects open in the window, one tab each, in the tab bar's order,
/// and which tab is showing: a project, Home, or the New project tab.
///
/// Every project keeps its whole editor (its `EditorWindowController`, its
/// views and their state) while it is open; only the active one is in the
/// window. A tab set aside stops playing and draws nothing, and comes back
/// exactly as it was left: selection, playhead, zoom, mode, scroll places,
/// open groups and undo all belong to the project.
///
/// The New project tab (9 December 2026) is what the plus button opens: a
/// page that starts a project or opens a recent one. There is at most one,
/// always after the last project, and it goes when a project opens from it,
/// the project's tab taking its place.
@MainActor
@Observable
final class OpenProjects {
    static let shared = OpenProjects()

    /// What the window can show.
    enum Tab {
        case home
        case newProject
        case project(ProjectDocument)
    }

    /// The open projects, as the tab bar shows them after Home.
    private(set) var tabs: [ProjectDocument] = []
    /// The project showing, or nil for Home and the New project tab.
    private(set) var active: ProjectDocument?
    /// Whether the New project tab is open, and whether it is showing.
    private(set) var hasNewTab = false
    private(set) var showsNewTab = false
    /// Raised when a tab's name may have changed (a rename), so the tab bar
    /// reads the names again.
    private(set) var names = 0

    private init() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { OpenProjects.shared.memoryIsShort() } }
        source.resume()
        pressure = source
    }

    @ObservationIgnored private var pressure: DispatchSourceMemoryPressure?

    /// The system says memory is short: every project out of sight lets go
    /// of its pictures and video now, without waiting out its time.
    func memoryIsShort() {
        for document in tabs where document !== active { document.tabController?.letGoOfPictures() }
    }

    var activeEditor: EditorWindowController? { active?.tabController }
    /// Home is showing: not a project, and not the New project tab.
    var showsHome: Bool { active == nil && !showsNewTab }

    // MARK: Showing

    /// Shows Home, leaving every project open.
    func showHome() {
        show(.home)
    }

    /// Shows the New project tab, opening it if it is not open (the plus
    /// button, Command-T).
    func showNewTab() {
        hasNewTab = true
        show(.newProject)
    }

    /// Shows `document`'s tab, adding it after the others if it is new. A
    /// project opened from the New project tab takes that tab's place.
    func show(_ document: ProjectDocument) {
        let opening = !tabs.contains(document)
        if opening {
            tabs.append(document)
            if let url = document.fileURL { HomeWindowController.shared.library.noteOpened(url) }
        }
        let fromNewTab = opening && showsNewTab
        show(.project(document))
        if fromNewTab { hasNewTab = false }
    }

    /// Every tab in the bar's order: Home, the projects, the New project tab.
    private var all: [Tab] {
        [.home] + tabs.map { .project($0) } + (hasNewTab ? [.newProject] : [])
    }

    private var showing: Int {
        if showsNewTab { return all.count - 1 }
        guard let active, let index = tabs.firstIndex(of: active) else { return 0 }
        return index + 1
    }

    /// Command-1 is Home, Command-2 to Command-8 the tabs by place and
    /// Command-9 the last, as in a browser.
    func showTab(number: Int) {
        let all = all
        guard number > 1 else { return showHome() }
        guard all.count > 1 else { return }
        if number == 9 { return show(all[all.count - 1]) }
        guard all.indices.contains(number - 1) else { return }
        show(all[number - 1])
    }

    /// The window's own keys for tabs: Command-1 to Command-9 by place,
    /// Control-Tab and Control-Shift-Tab to the next and the one before.
    /// True when the key was one of them.
    func handlesKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if event.keyCode == 48, flags == [.control] || flags == [.control, .shift] {
            showNeighbour(forward: !flags.contains(.shift))
            return true
        }
        if flags == [.command], let key = event.charactersIgnoringModifiers, let number = Int(key), (1...9).contains(number) {
            showTab(number: number)
            return true
        }
        return false
    }

    /// The next tab to the right, or the one before, Home counted first,
    /// round from the end to the start.
    func showNeighbour(forward: Bool) {
        let all = all
        show(all[(showing + (forward ? 1 : -1) + all.count) % all.count])
    }

    private func show(_ tab: Tab) {
        let window = MainWindowController.shared
        let same: Bool
        switch tab {
        case .home: same = showsHome
        case .newProject: same = showsNewTab
        case .project(let document): same = active === document
        }
        guard !same || !window.hasContent else {
            window.showWindow(nil)
            return
        }
        // A field being typed in ends, into the tab it belongs to, before
        // that tab's views leave the window.
        if window.hasContent { MainWindow.window.makeFirstResponder(nil) }
        // The tab set aside stops what it is doing; its state stays.
        if let old = active?.tabController {
            old.setAside()
        } else if window.hasContent {
            if showsNewTab { NewTabController.shared.setAside() } else { HomeWindowController.shared.setAside() }
        }
        switch tab {
        case .home:
            active = nil
            showsNewTab = false
            window.showHome()
        case .newProject:
            active = nil
            showsNewTab = true
            window.showNewTab()
        case .project(let document):
            guard let editor = document.tabController else { return show(.home) }
            active = document
            showsNewTab = false
            editor.cameBack()
            window.show(editor)
        }
    }

    // MARK: Order

    /// Moves the tab at `from` to `to` (places in `tabs`).
    func move(from: Int, to: Int) {
        guard tabs.indices.contains(from), from != to else { return }
        let document = tabs.remove(at: from)
        tabs.insert(document, at: min(max(to, 0), tabs.count))
    }

    func noteRenamed() {
        names += 1
        if let editor = activeEditor { MainWindow.window.title = editor.projectName }
    }

    // MARK: Closing

    /// Closes the showing tab (Command-W): a project's, or the New project
    /// tab. Nothing on Home.
    func closeActive() {
        if showsNewTab { return closeNewTab() }
        guard let active else { return }
        close(active)
    }

    /// Closes the New project tab; if it was showing, the tab before it
    /// shows (the last project, or Home).
    func closeNewTab() {
        guard hasNewTab else { return }
        if showsNewTab {
            if let last = tabs.last { show(.project(last)) } else { show(.home) }
        }
        hasNewTab = false
    }

    /// Closes `document`'s tab: an export running there asks first, then the
    /// tab to its right shows (to its left if it was the last, Home if it
    /// was the only one), and the project closes once it has saved, and
    /// then `then` runs (never, if the user keeps an export going).
    func close(_ document: ProjectDocument, then: @escaping () -> Void = {}) {
        guard tabs.contains(document) else { return then() }
        if document.editor.exports.isExporting, !AppDelegate.exportStopAgreed {
            if active !== document { show(.project(document)) }
            AppDelegate.askToStopExport(or: "Stop and Close", remember: false) { [weak self] stop in
                if stop { self?.closeNow(document, then: then) }
            }
            return
        }
        closeNow(document, then: then)
    }

    private func closeNow(_ document: ProjectDocument, then: @escaping () -> Void = {}) {
        guard let index = tabs.firstIndex(of: document) else { return then() }
        if active === document {
            if index + 1 < tabs.count {
                show(.project(tabs[index + 1]))
            } else if hasNewTab {
                show(.newProject)
            } else if index > 0 {
                show(.project(tabs[index - 1]))
            } else {
                show(.home)
            }
        }
        tabs.remove(at: index)
        let editor = document.tabController
        if let editor {
            editor.leave {
                HomeWindowController.shared.library.refresh()
                then()
            }
        } else {
            document.closeAfterSaving(then: then)
        }
    }

    /// The window is closing, which quits: every project stops typing,
    /// playing and exporting, and is saved as the app quits.
    func windowClosing() {
        for document in tabs { document.tabController?.windowClosing() }
    }
}

extension ProjectDocument {
    /// The editor of this project's tab.
    var tabController: EditorWindowController? {
        windowControllers.lazy.compactMap { $0 as? EditorWindowController }.first
    }
}
