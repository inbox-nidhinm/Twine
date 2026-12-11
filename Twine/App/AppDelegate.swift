import AppKit
import MotionEvaluation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// Home is greyed out while the home screen is what is showing.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(showHome(_:)), #selector(closeProjectOrWindow(_:)):
            return Self.showsProject
        case #selector(showNextTab(_:)), #selector(showPreviousTab(_:)):
            return !OpenProjects.shared.tabs.isEmpty || OpenProjects.shared.hasNewTab
        default:
            return true
        }
    }

    /// Whether the window is showing a tab that can be closed, not Home.
    static var showsProject: Bool { !OpenProjects.shared.showsHome }

    /// File > Close Tab (Command-W): closes the project showing, which
    /// saves, and shows the tab beside it. Home stays: it is not closed.
    /// An export running in the project asks first.
    @objc func closeProjectOrWindow(_ sender: Any?) {
        OpenProjects.shared.closeActive()
    }

    /// File > New Tab (Command-T): the New project tab, as the tab bar's
    /// plus button opens.
    @objc func showNewTabMenu(_ sender: Any?) {
        OpenProjects.shared.showNewTab()
    }

    @objc func showNextTab(_ sender: Any?) { OpenProjects.shared.showNeighbour(forward: true) }
    @objc func showPreviousTab(_ sender: Any?) { OpenProjects.shared.showNeighbour(forward: false) }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before anything reads a setting or the projects folder.
        FormerName.carryOver()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Cursors.useAppArrowEverywhere()
        // The list of installed fonts, read aside so no text waits for it.
        TextLayout.readFontsAhead()
        NSApp.mainMenu = MainMenu.build()
        try? Creations.ensureFolder()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AI apps reach Twine through its socket, while Settings allows it.
        AgentService.shared.update()
        // Clicks on an export's notification come back through this.
        ExportNotice.start()
        // A project double-clicked in the Finder arrives around now. Waiting a
        // turn lets it open first, so the home screen only shows if nothing did.
        DispatchQueue.main.async {
            if NSDocumentController.shared.documents.isEmpty {
                HomeWindowController.shared.showWindow(nil)
            }
        }
    }

    /// No untitled document at launch or when the Dock icon is clicked. The
    /// home screen is where a new project starts.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindowController.shared.hasContent ? MainWindowController.shared.showWindow(nil) : HomeWindowController.shared.showWindow(nil) }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting stops an export that is running, so it asks first: minutes
    /// of a long export used to go with one Command-Q, without a word.
    ///
    /// And it waits for every project to be saved (11 December 2026): a
    /// save is written on a background thread now, so one begun as the
    /// window closed, or a second before, is still being written here.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !Self.exportStopAgreed, Self.isExporting, MainWindow.window.isVisible {
            Self.askToStopExport(or: "Stop and Quit") { stop in
                guard stop else { return NSApp.reply(toApplicationShouldTerminate: false) }
                Self.whenProjectsSaved { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            return .terminateLater
        }
        // Nothing to wait for is the usual case, and quits at once.
        var saved = false, waits = false
        Self.whenProjectsSaved {
            saved = true
            if waits { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        if saved { return .terminateNow }
        waits = true
        return .terminateLater
    }

    /// Calls `then` once every open project is saved and no save is still
    /// being written. A save that has not finished in `longestSave` seconds
    /// is waited for no longer: one stuck for good (a drive gone mid-write)
    /// would otherwise keep Twine from ever quitting, with no window left
    /// to say why.
    static func whenProjectsSaved(_ then: @escaping () -> Void) {
        let projects = NSDocumentController.shared.documents.compactMap { $0 as? ProjectDocument }
        let wait = SaveWait(left: projects.count, then: then)
        guard !projects.isEmpty else { return wait.finish() }
        for project in projects {
            project.whenSaved { wait.oneDone() }
        }
        guard !wait.called else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(longestSave))
            wait.finish()
        }
    }

    /// What `whenProjectsSaved` keeps while it waits.
    private final class SaveWait {
        var left: Int
        var called = false
        let then: () -> Void
        init(left: Int, then: @escaping () -> Void) { self.left = left; self.then = then }

        func oneDone() {
            left -= 1
            if left == 0 { finish() }
        }

        func finish() {
            guard !called else { return }
            called = true
            then()
        }
    }

    private static let longestSave = 15.0

    /// Set once the person has agreed to stop the export, so closing the
    /// window and the quit that follows it ask only once.
    static var exportStopAgreed = false

    static var isExporting: Bool {
        NSDocumentController.shared.documents.contains { ($0 as? ProjectDocument)?.editor.exports.isExporting == true }
    }

    /// Asks, on the window, whether to stop the running export. `done`
    /// hears true when the person chose to stop it.
    static func askToStopExport(or stop: String, remember: Bool = true, done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "An export is still running."
        alert.informativeText = "Stopping now leaves no file."
        alert.addButton(withTitle: "Keep Exporting")
        alert.addButton(withTitle: stop)
        alert.beginSheetModal(for: MainWindow.window) { response in
            let stops = response == .alertSecondButtonReturn
            if stops, remember { exportStopAgreed = true }
            done(stops)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AgentService.shared.stop()
    }

    @objc func showHome(_ sender: Any?) {
        HomeWindowController.shared.showWindow(nil)
    }

    /// Settings live on the home screen, so that is where this goes.
    @objc func showSettings(_ sender: Any?) {
        HomeWindowController.shared.showWindow(nil)
        HomeWindowController.shared.library.showsSettings = true
    }

    @objc func showOnboarding(_ sender: Any?) {
        OnboardingState.shared.show()
    }

    @objc func showVersionHistory(_ sender: Any?) {
        HomeWindowController.shared.showWindow(nil)
        HomeWindowController.shared.library.showVersionHistory = true
    }
}
