import AppKit
import Observation

/// The projects open in the window, one tab each, in the tab bar's order,
/// and which tab is showing: a project, or Home (`active` nil).
///
/// Every project keeps its whole editor (its `EditorWindowController`, its
/// views and their state) while it is open; only the active one is in the
/// window. A tab set aside stops playing and draws nothing, and comes back
/// exactly as it was left: selection, playhead, zoom, mode, scroll places,
/// open groups and undo all belong to the project.
@MainActor
@Observable
final class OpenProjects {
    static let shared = OpenProjects()

    /// The open projects, as the tab bar shows them after Home.
    private(set) var tabs: [ProjectDocument] = []
    /// The project showing, or nil for Home.
    private(set) var active: ProjectDocument?
    /// Raised when a tab's name may have changed (a rename), so the tab bar
    /// reads the names again.
    private(set) var names = 0

    /// Where the tab bar's plus button is in the window, from its top-left,
    /// for Command-T to open its menu under it.
    @ObservationIgnored var plusFrame: CGRect = .zero

    private init() {}

    var activeEditor: EditorWindowController? { active?.tabController }

    // MARK: Showing

    /// Shows Home, leaving every project open.
    func showHome() {
        setActive(nil)
    }

    /// Shows `document`'s tab, adding it after the others if it is new.
    func show(_ document: ProjectDocument) {
        if !tabs.contains(document) { tabs.append(document) }
        setActive(document)
    }

    /// Command-1 is Home, Command-2 to Command-8 the projects by place and
    /// Command-9 the last, as in a browser.
    func showTab(number: Int) {
        guard number > 1 else { return showHome() }
        guard !tabs.isEmpty else { return }
        if number == 9 { return show(tabs[tabs.count - 1]) }
        guard tabs.indices.contains(number - 2) else { return }
        show(tabs[number - 2])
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
        let all: [ProjectDocument?] = [nil] + tabs.map { $0 }
        let now = all.firstIndex { $0 === active } ?? 0
        let next = (now + (forward ? 1 : -1) + all.count) % all.count
        setActive(all[next])
    }

    private func setActive(_ document: ProjectDocument?) {
        let window = MainWindowController.shared
        guard document !== active || !window.hasContent else {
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
            HomeWindowController.shared.setAside()
        }
        active = document
        if let document, let editor = document.tabController {
            window.show(editor)
        } else {
            window.showHome()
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

    /// Closes the active project's tab (Command-W). Nothing on Home.
    func closeActive() {
        guard let active else { return }
        close(active)
    }

    /// Closes `document`'s tab: an export running there asks first, then the
    /// tab to its right shows (to its left if it was the last, Home if it
    /// was the only one), and the project closes once it has saved.
    func close(_ document: ProjectDocument) {
        guard tabs.contains(document) else { return }
        if document.editor.exports.isExporting, !AppDelegate.exportStopAgreed {
            if active !== document { setActive(document) }
            AppDelegate.askToStopExport(or: "Stop and Close", remember: false) { [weak self] stop in
                if stop { self?.closeNow(document) }
            }
            return
        }
        closeNow(document)
    }

    private func closeNow(_ document: ProjectDocument) {
        guard let index = tabs.firstIndex(of: document) else { return }
        if active === document {
            let next: ProjectDocument? = index + 1 < tabs.count ? tabs[index + 1] : index > 0 ? tabs[index - 1] : nil
            setActive(next)
        }
        tabs.remove(at: index)
        let editor = document.tabController
        if let editor {
            editor.leave { HomeWindowController.shared.library.refresh() }
        } else {
            document.closeAfterSaving {}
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
