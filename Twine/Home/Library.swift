import AppKit
import Observation
import MotionModel

/// Everything in `Twine Creations`, for the home screen: the projects,
/// loose or in folders, and the folders. A folder is a real one in the
/// Finder, one level down; anything the Finder does to it shows up here.
@MainActor
@Observable
final class Library {
    struct Item: Identifiable, Equatable {
        let url: URL
        let modified: Date
        /// Read from the file, so a card can show the frame's shape and ground
        /// before there is a thumbnail. Nil if the file could not be read.
        let composition: Composition?
        let thumbnail: NSImage?
        /// The folder it is in, nil when loose.
        let folder: URL?

        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    struct Folder: Identifiable, Equatable {
        let url: URL
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    private(set) var items: [Item] = []
    private(set) var folders: [Folder] = []
    /// The folder the shelf shows, nil for All Projects.
    /// The folder the shelf shows, nil for All Projects. Picking one is also
    /// how Settings is left, as in re-Flip: every sidebar row takes you
    /// somewhere, and none has to be remembered as switched on.
    var selectedFolder: URL? {
        didSet { showsSettings = false }
    }
    /// The Settings page in the shelf's place.
    var showsSettings = false
    var showVersionHistory = false
    /// A note for the home screen, shown for a few seconds: why a rename
    /// or a new folder did not take, which used to be a beep alone.
    private(set) var notice: String?
    @ObservationIgnored private var noticeTimer: Timer?

    func say(_ text: String?) {
        notice = text
        noticeTimer?.invalidate()
        guard text != nil else { return }
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.notice = nil }
        }
    }
    /// The project whose Info card is up.
    var info: Item?
    /// The New from Template card is up.
    var pickingTemplate = false
    /// The ⌘K search card is up, with what it offers.
    var search: SearchSource?

    /// What the shelf shows: everything, or one folder's projects.
    var shownItems: [Item] {
        var shown = selectedFolder.map { folder in items.filter { $0.folder == folder } } ?? items
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { shown = shown.filter { $0.name.localizedCaseInsensitiveContains(wanted) } }
        switch order {
        case .edited:
            // `items` is newest first already.
            break
        case .opened:
            // The ones opened, latest first, then the rest as they were.
            let opened = opened
            shown.sort { a, b in
                let (x, y) = (opened[a.url.standardizedFileURL.path], opened[b.url.standardizedFileURL.path])
                if x != y { return (x ?? -.infinity) > (y ?? -.infinity) }
                return a.modified > b.modified
            }
        case .name:
            shown.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return shown
    }

    /// What is typed in the shelf's search field.
    var filter = ""

    /// The order the shelf shows projects in.
    enum Order: String, CaseIterable {
        case edited, opened, name

        var title: String {
            switch self {
            case .edited: "Last edited"
            case .opened: "Last opened"
            case .name: "Name"
            }
        }
    }

    /// Home as a list rather than cards, kept between launches.
    var showsList = UserDefaults.standard.bool(forKey: "homeShowsList") {
        didSet { UserDefaults.standard.set(showsList, forKey: "homeShowsList") }
    }

    /// Kept between launches (`homeOrder`; `homeSortsByName` before Last
    /// opened was added on 9 December 2026).
    var order: Order = UserDefaults.standard.string(forKey: "homeOrder").flatMap(Order.init(rawValue:))
        ?? (UserDefaults.standard.bool(forKey: "homeSortsByName") ? .name : .edited) {
        didSet { UserDefaults.standard.set(order.rawValue, forKey: "homeOrder") }
    }

    /// When each project was last opened in Twine, by its path, kept in
    /// defaults (`homeLastOpened`). A project renamed or moved starts again.
    private(set) var opened: [String: Double] = UserDefaults.standard.dictionary(forKey: "homeLastOpened") as? [String: Double] ?? [:]

    /// A project has been opened in a tab.
    func noteOpened(_ url: URL) {
        opened[url.standardizedFileURL.path] = Date().timeIntervalSinceReferenceDate
        // Paths that are gone are let go, so the list never only grows.
        if opened.count > 400 { opened = opened.filter { FileManager.default.fileExists(atPath: $0.key) } }
        UserDefaults.standard.set(opened, forKey: "homeLastOpened")
    }

    // MARK: The Latest tag

    /// The projects tagged Latest, by path, kept in defaults (`homeLatest`).
    /// A tag says which of a folder's versions is the current one (10
    /// December 2026, the user's request), so a folder has at most one, and
    /// it shows wherever the project does, All Projects included. Kept
    /// outside the project's file: Home shows it without reading the file.
    private(set) var latest: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "homeLatest") ?? []) {
        didSet { UserDefaults.standard.set(latest.sorted(), forKey: "homeLatest") }
    }

    func isLatest(_ item: Item) -> Bool { latest.contains(item.url.standardizedFileURL.path) }
    /// The same for a project by its file, as the tab bar asks.
    func isLatest(_ url: URL?) -> Bool { url.map { latest.contains($0.standardizedFileURL.path) } ?? false }

    /// Tags `item` Latest, taking the tag from any other project beside it
    /// (in its folder, or loose with it), or takes its tag away.
    func setLatest(_ item: Item, _ on: Bool) {
        var now = latest
        if on {
            for other in items where other.folder == item.folder { now.remove(other.url.standardizedFileURL.path) }
            now.insert(item.url.standardizedFileURL.path)
        } else {
            now.remove(item.url.standardizedFileURL.path)
        }
        // Tags of projects that are gone are let go.
        latest = now.filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// A project renamed or moved in Twine keeps what is remembered of it
    /// by its path: its Latest tag and when it was last opened.
    func carry(from old: URL, to new: URL) {
        let (a, b) = (old.standardizedFileURL.path, new.standardizedFileURL.path)
        guard a != b else { return }
        if latest.contains(a) {
            var now = latest
            now.remove(a)
            now.insert(b)
            latest = now
        }
        if let date = opened[a] {
            opened[a] = nil
            opened[b] = date
            UserDefaults.standard.set(opened, forKey: "homeLastOpened")
        }
    }

    func count(in folder: Folder) -> Int { items.filter { $0.folder == folder.url }.count }

    /// Lets go of what was read of `url`, so the next `refresh` reads its
    /// picture again though its date is the same.
    func forget(_ url: URL) { read[url] = nil }

    /// What each project's files held when last read, by when it was saved.
    @ObservationIgnored private var read: [URL: (modified: Date, composition: Composition?, thumbnail: NSImage?)] = [:]

    func refresh() {
        let fm = FileManager.default
        try? Creations.ensureFolder()
        func contents(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                          options: [.skipsHiddenFiles])) ?? []).map(\.standardizedFileURL)
        }
        func isProject(_ url: URL) -> Bool { ProjectFormat.readableExtensions.contains(url.pathExtension) }
        func isFolder(_ url: URL) -> Bool {
            !isProject(url) && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        let top = contents(Creations.folder)
        let found = top.filter(isFolder).map(Folder.init(url:))
        folders = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // A project is a folder, so it is picked out by its extension rather
        // than by whether it is a directory.
        let projects = top.filter(isProject).map { ($0, nil as URL?) }
            + found.flatMap { folder in contents(folder.url).filter(isProject).map { ($0, folder.url as URL?) } }
        let made = projects.map { url, folder in
            func modification(_ name: String) -> Date {
                (try? url.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
            }
            // The thumbnail counts too: a large project's is written on its
            // own as it closes, after its last save.
            let modified = max(modification(ProjectFormat.documentFileName), modification(ProjectFormat.thumbnailFileName))
            // Read again only when saved since: the whole document is read
            // for its size, which with many projects stuttered each time
            // the window came to the front.
            if let known = read[url], known.modified == modified {
                return Item(url: url, modified: modified, composition: known.composition, thumbnail: known.thumbnail, folder: folder)
            }
            let thumb = ProjectDocument.packageFile(ProjectFormat.thumbnailFileName, in: url).flatMap(NSImage.init(contentsOf:))
            // The document is read only for a project with no picture yet,
            // whose card shows its frame's shape and ground instead. With a
            // picture the card needs nothing else, and reading every
            // project whole, on the main thread, at every launch, held the
            // home screen up for as long as a few large projects take.
            let composition = thumb == nil ? (try? Creations.read(url))?.composition : nil
            read[url] = (modified, composition, thumb)
            return Item(url: url, modified: modified, composition: composition, thumbnail: thumb, folder: folder)
        }
        read = read.filter { url, _ in projects.contains { $0.0 == url } }
        // Most recently touched first: the thing you were last working on is
        // the thing you are most likely coming back for.
        items = made.sorted { $0.modified > $1.modified }
        if let selectedFolder, !folders.contains(where: { $0.url == selectedFolder }) { self.selectedFolder = nil }
    }

    // MARK: Folders

    /// A new folder called `name`, returned so the sidebar can show it. A
    /// name already taken, or one that would read as a project, beeps.
    @discardableResult
    func newFolder(named name: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"),
              !ProjectFormat.readableExtensions.contains((trimmed as NSString).pathExtension) else { NSSound.beep(); return nil }
        let url = Creations.folder.appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            say("There is already a folder called \u{201C}\(trimmed)\u{201D}.")
            return nil
        }
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) } catch {
            NSApp.presentError(error)
            return nil
        }
        refresh()
        return url.standardizedFileURL
    }

    func rename(_ folder: Folder, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.name, !trimmed.contains("/"),
              !ProjectFormat.readableExtensions.contains((trimmed as NSString).pathExtension) else { return }
        let target = folder.url.deletingLastPathComponent().appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            return say("There is already a folder called \u{201C}\(trimmed)\u{201D}.")
        }
        do {
            try FileManager.default.moveItem(at: folder.url, to: target)
        } catch {
            NSApp.presentError(error)
            return
        }
        if selectedFolder == folder.url { selectedFolder = target.standardizedFileURL }
        refresh()
    }

    func reveal(_ folder: Folder) {
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }

    /// The folder and the projects in it go to the Trash, where they can
    /// still be put back.
    ///
    /// Any ordinary folder in the projects folder shows as one of Twine's,
    /// and the menu's count is of projects only. One holding anything else
    /// (the projects folder set to Documents, say) asks first, saying how
    /// much else is in it.
    func moveToTrash(_ folder: Folder) {
        let inside = (try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        let others = inside.filter { !ProjectFormat.readableExtensions.contains($0.pathExtension) }.count
        guard others > 0 else { return trash(folder) }
        let alert = NSAlert()
        alert.messageText = "\u{201C}\(folder.name)\u{201D} holds \(others) other item\(others == 1 ? "" : "s") that \(others == 1 ? "is not a Twine project" : "are not Twine projects")."
        alert.informativeText = "Everything in the folder goes to the Trash with it, where it can be put back."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Move to Trash")
        alert.beginSheetModal(for: MainWindow.window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.trash(folder) }
        }
    }

    private func trash(_ folder: Folder) {
        do { try FileManager.default.trashItem(at: folder.url, resultingItemURL: nil) } catch { NSApp.presentError(error) }
        refresh()
    }

    /// Moves a project into `folder`, or out to the top when nil. A name
    /// already taken there gets a number.
    func move(_ url: URL, to folder: URL?) {
        let destination = folder ?? Creations.folder.standardizedFileURL
        guard url.deletingLastPathComponent().standardizedFileURL != destination.standardizedFileURL else { return }
        let base = url.deletingPathExtension().lastPathComponent
        var target = destination.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = destination.appendingPathComponent("\(base) \(n)").appendingPathExtension(url.pathExtension)
            n += 1
        }
        if let open = openDocument(at: url) {
            open.move(to: target) { [weak self] error in
                if let error { NSApp.presentError(error) } else { self?.carry(from: url, to: target) }
            }
        } else {
            do {
                try FileManager.default.moveItem(at: url, to: target)
                carry(from: url, to: target)
            } catch { NSApp.presentError(error) }
        }
        refresh()
    }

    /// Whether a dragged URL is a project this library can move.
    func isProject(_ url: URL) -> Bool {
        ProjectFormat.readableExtensions.contains(url.pathExtension)
            && items.contains { $0.url == url.standardizedFileURL }
    }

    // MARK: Projects

    func open(_ item: Item) {
        NSDocumentController.shared.openDocument(withContentsOf: item.url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }

    /// Into the folder showing, if one is.
    func newProject() {
        (NSDocumentController.shared as? DocumentController)?.createAndOpenProject(in: selectedFolder)
    }

    /// New from Template: a project named after the template, holding it.
    func newProject(from kind: TemplateKind) {
        pickingTemplate = false
        (NSDocumentController.shared as? DocumentController)?.createAndOpenProject(in: selectedFolder, template: kind)
    }

    /// An open project renames through its document, so its window follows.
    func rename(_ item: Item, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name, !trimmed.contains("/") else { return }
        if let open = openDocument(at: item.url) {
            open.rename(to: trimmed)
        } else {
            let target = item.url.deletingLastPathComponent()
                .appendingPathComponent(trimmed).appendingPathExtension(item.url.pathExtension)
            guard !FileManager.default.fileExists(atPath: target.path) else {
                return say("There is already a project called \u{201C}\(trimmed)\u{201D} here.")
            }
            do {
                try FileManager.default.moveItem(at: item.url, to: target)
                carry(from: item.url, to: target)
            } catch { NSApp.presentError(error) }
        }
        refresh()
    }

    /// Beside the original, in its folder if it has one.
    func duplicate(_ item: Item) {
        let target = Creations.uniqueURL(for: "\(item.name) copy", in: item.folder ?? Creations.folder)
        do { try FileManager.default.copyItem(at: item.url, to: target) } catch { NSApp.presentError(error) }
        refresh()
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// To the Trash, where it can still be put back. An open project closes first.
    func moveToTrash(_ item: Item) {
        openDocument(at: item.url)?.close()
        do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil) } catch { NSApp.presentError(error) }
        refresh()
    }

    /// What the Info card shows, read off the main thread: an open project's
    /// as it stands, with its unsaved changes, otherwise its saved file.
    func details(of item: Item) async -> ProjectDetails {
        let open = openDocument(at: item.url)?.store?.project
        let url = item.url
        return await Task.detached(priority: .userInitiated) {
            ProjectDetails(url: url, open: open)
        }.value
    }

    private func openDocument(at url: URL) -> ProjectDocument? {
        NSDocumentController.shared.documents
            .first { $0.fileURL?.standardizedFileURL == url.standardizedFileURL } as? ProjectDocument
    }
}
