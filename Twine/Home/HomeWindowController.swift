import AppKit
import SwiftUI

/// The home screen: the first tab of the app's one window (`MainWindow`),
/// shown at launch and whenever Home is chosen. Showing it leaves every open
/// project open, in its tab. Like a project's editor it holds no window of
/// its own; the window's controller passes the menus' commands here while it
/// shows.
final class HomeWindowController: NSWindowController {
    static let shared = HomeWindowController()

    let library = Library()
    let menus = MenuHost()
    /// The home screen's views, made once and kept, so it comes back as it
    /// was left.
    var content: NSView {
        if let made { return made }
        let view = NSHostingView(rootView: HomeView(library: library).environment(menus))
        made = view
        return view
    }
    private var made: NSView?

    private init() {
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    /// Shows the home tab.
    override func showWindow(_ sender: Any?) {
        OpenProjects.shared.showHome()
    }

    /// The home tab has come into the window: the list refreshes, for new
    /// files and the thumbnails of projects saved since.
    func didShow() {
        library.refresh()
        // Pictures saved smaller than cards now show them are drawn again.
        library.sharpenThumbnails()
    }

    /// Raises the ⌘K search card, or with it up, puts it away.
    @objc func showSearch(_ sender: Any?) {
        guard library.search == nil else {
            library.search = nil
            MainWindow.window.makeFirstResponder(nil)
            return
        }
        guard !OnboardingState.shared.isShowing else { return }
        menus.dismiss()
        library.info = nil
        library.showVersionHistory = false
        library.search = library.searchSource()
    }

    /// A project's tab takes the window: menus and the search card close.
    func setAside() {
        menus.dismiss()
        library.search = nil
    }

    /// The window is closing, which quits.
    func windowClosing() {
        menus.dismiss()
        library.showVersionHistory = false
        library.search = nil
    }
}
