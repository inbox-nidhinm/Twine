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
        /// The folder it is in, nil when loose. For a project in the Trash,
        /// the folder it came from, which may be gone.
        let folder: URL?
        /// When it went to Twine's Trash, for a project there.
        var trashedOn: Date? = nil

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
    /// The projects in Twine's Trash, newest first.
    private(set) var trashed: [Item] = []
    /// The folder the shelf shows, nil for All Projects. Picking one is also
    /// how Settings and the Trash are left, as in re-Flip: every sidebar row
    /// takes you somewhere, and none has to be remembered as switched on.
    var selectedFolder: URL? {
        didSet {
            showsSettings = false
            showsTrash = false
        }
    }
    /// The Settings page in the shelf's place.
    var showsSettings = false {
        didSet { if showsSettings { showsTrash = false } }
    }
    /// The shelf shows the Trash. Set through `showTrash()`.
    private(set) var showsTrash = false {
        didSet { if showsTrash { showsSettings = false } }
    }

    /// The Trash in the shelf's place.
    func showTrash() {
        selectedFolder = nil
        showsTrash = true
    }

    /// All Projects is showing: no folder, Trash or Settings.
    var showsAll: Bool { selectedFolder == nil && !showsTrash && !showsSettings }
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
        var shown = showsTrash ? trashed : selectedFolder.map { folder in items.filter { $0.folder == folder } } ?? items
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { shown = shown.filter { $0.name.localizedCaseInsensitiveContains(wanted) } }
        if onlyProduction && !showsTrash { shown = shown.filter(isLatest) }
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

    /// Only the projects tagged Production, in every folder and All
    /// Projects but not the Trash (the user's request, 14 December 2026),
    /// kept between launches (`homeOnlyProduction`). Picked in the order
    /// menu, beside the order, which still applies.
    var onlyProduction = UserDefaults.standard.bool(forKey: "homeOnlyProduction") {
        didSet { UserDefaults.standard.set(onlyProduction, forKey: "homeOnlyProduction") }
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
        purgeTrash()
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
        func item(_ url: URL, in folder: URL?, trashedOn: Date? = nil) -> Item {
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
                return Item(url: url, modified: modified, composition: known.composition, thumbnail: known.thumbnail,
                            folder: folder, trashedOn: trashedOn)
            }
            let thumb = ProjectDocument.packageFile(ProjectFormat.thumbnailFileName, in: url).flatMap(NSImage.init(contentsOf:))
            // The document is read only for a project with no picture yet,
            // whose card shows its frame's shape and ground instead. With a
            // picture the card needs nothing else, and reading every
            // project whole, on the main thread, at every launch, held the
            // home screen up for as long as a few large projects take.
            let composition = thumb == nil ? (try? Creations.read(url))?.composition : nil
            read[url] = (modified, composition, thumb)
            return Item(url: url, modified: modified, composition: composition, thumbnail: thumb,
                        folder: folder, trashedOn: trashedOn)
        }
        let made = projects.map { item($0.0, in: $0.1) }
        let log = readTrashLog()
        let inTrash = contents(Creations.trashFolder).filter(isProject)
        trashed = inTrash.map { url in
            let entry = log[url.lastPathComponent]
            return item(url, in: entry?.folder.map { Creations.folder.appendingPathComponent($0, isDirectory: true).standardizedFileURL },
                        trashedOn: Self.trashDate(of: url, in: log))
        }
        .sorted { ($0.trashedOn ?? .distantPast) > ($1.trashedOn ?? .distantPast) }
        read = read.filter { url, _ in projects.contains { $0.0 == url } || inTrash.contains(url) }
        // Most recently touched first: the thing you were last working on is
        // the thing you are most likely coming back for.
        items = made.sorted { $0.modified > $1.modified }
        if let selectedFolder, !folders.contains(where: { $0.url == selectedFolder }) { self.selectedFolder = nil }
    }

    // MARK: Trash

    /// Twine's own Trash (11 December 2026, the user's request): a hidden
    /// folder in the projects folder, never the Mac's Trash. A project
    /// stays there `AppSettings.trashDays` days, then is deleted for good
    /// as the home screen next looks (`purgeTrash`). What went in when,
    /// and from which folder, is kept beside the projects in `Trashed.json`.
    struct TrashEntry: Codable {
        var trashed: Date
        /// The folder it was in, by name; nil when it was loose.
        var folder: String?
        /// Its file name before it went in, which a clash there may have
        /// numbered.
        var name: String?
    }

    private static var trashLogURL: URL { Creations.trashFolder.appendingPathComponent("Trashed.json") }

    private func readTrashLog() -> [String: TrashEntry] {
        guard let data = try? Data(contentsOf: Self.trashLogURL) else { return [:] }
        return (try? JSONDecoder().decode([String: TrashEntry].self, from: data)) ?? [:]
    }

    private func writeTrashLog(_ log: [String: TrashEntry]) {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: Self.trashLogURL, options: .atomic)
    }

    /// When a project went into the Trash: as the log says, or for one put
    /// there some other way, when it arrived in the folder.
    private static func trashDate(of url: URL, in log: [String: TrashEntry]) -> Date {
        log[url.lastPathComponent]?.trashed
            ?? (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
            ?? Date()
    }

    func isTrashed(_ item: Item) -> Bool { item.trashedOn != nil }

    /// Whole days before a project in the Trash is deleted for good, at
    /// least 1; nil when the Trash keeps everything.
    func daysLeft(_ item: Item) -> Int? {
        let days = AppSettings.shared.trashDays
        guard days > 0, let on = item.trashedOn else { return nil }
        let left = Double(days) - Date().timeIntervalSince(on) / 86_400
        return max(Int(left.rounded(.up)), 1)
    }

    /// Deletes for good each project that has been in the Trash longer
    /// than Settings keeps them, and lets go of the log's lines for
    /// projects no longer there.
    private func purgeTrash() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Creations.trashFolder.path) else { return }
        let found = ((try? fm.contentsOfDirectory(at: Creations.trashFolder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                   options: [.skipsHiddenFiles])) ?? [])
            .filter { ProjectFormat.readableExtensions.contains($0.pathExtension) }
        var log = readTrashLog()
        let before = log.count
        let days = AppSettings.shared.trashDays
        var kept = Set<String>()
        for url in found {
            if days > 0, Date().timeIntervalSince(Self.trashDate(of: url, in: log)) > Double(days) * 86_400,
               (try? fm.removeItem(at: url)) != nil {
                continue
            }
            kept.insert(url.lastPathComponent)
        }
        log = log.filter { kept.contains($0.key) }
        if log.count != before { writeTrashLog(log) }
    }

    /// Moves `url` into the Trash, noting when and from which folder. The
    /// caller refreshes.
    private func trash(_ url: URL, from folder: URL?) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Creations.trashFolder, withIntermediateDirectories: true)
            let target = Self.freeURL(for: url.lastPathComponent, in: Creations.trashFolder)
            try fm.moveItem(at: url, to: target)
            var log = readTrashLog()
            log[target.lastPathComponent] = TrashEntry(trashed: Date(), folder: folder?.lastPathComponent,
                                                       name: url.lastPathComponent)
            writeTrashLog(log)
            carry(from: url, to: target)
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Back where it came from: its folder, made again if it has gone, or
    /// loose. A name taken there gets a number.
    func putBack(_ item: Item) {
        let fm = FileManager.default
        let log = readTrashLog()
        let entry = log[item.url.lastPathComponent]
        var destination = Creations.folder.standardizedFileURL
        if let folder = item.folder {
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                destination = folder
            } catch {
                NSApp.presentError(error)
                return
            }
        }
        let target = Self.freeURL(for: entry?.name ?? item.url.lastPathComponent, in: destination)
        do {
            try fm.moveItem(at: item.url, to: target)
            carry(from: item.url, to: target)
            forgetTrashed(item.url)
        } catch {
            NSApp.presentError(error)
        }
        refresh()
    }

    /// Lets go of the log's line for a project taken out of the Trash.
    private func forgetTrashed(_ url: URL) {
        var log = readTrashLog()
        guard log.removeValue(forKey: url.lastPathComponent) != nil else { return }
        writeTrashLog(log)
    }

    private func inTrash(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL == Creations.trashFolder.standardizedFileURL
    }

    /// Deletes one project in the Trash for good, after asking.
    func deleteForever(_ item: Item) {
        confirmDeleting("Delete \u{201C}\(item.name)\u{201D} for good?", button: "Delete") { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.removeItem(at: item.url)
                self.forgetTrashed(item.url)
            } catch {
                NSApp.presentError(error)
            }
            self.refresh()
        }
    }

    /// Deletes everything in the Trash for good, after asking.
    func emptyTrash() {
        let all = trashed
        guard !all.isEmpty else { return }
        let n = all.count
        confirmDeleting("Delete the \(n == 1 ? "project" : "\(n) projects") in the Trash for good?", button: "Empty Trash") { [weak self] in
            guard let self else { return }
            for item in all { try? FileManager.default.removeItem(at: item.url) }
            self.writeTrashLog(self.readTrashLog().filter { name, _ in !all.contains { $0.url.lastPathComponent == name } })
            self.refresh()
        }
    }

    private func confirmDeleting(_ message: String, button: String, then: @escaping () -> Void) {
        Dialog.ask(message, "This cannot be undone.", [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: button, kind: .danger, isDefault: true, action: then),
        ])
    }

    /// The first of `name`, `name 2`, `name 3` free in `directory`.
    private static func freeURL(for name: String, in directory: URL) -> URL {
        let file = name as NSString
        var target = directory.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = directory.appendingPathComponent("\(file.deletingPathExtension) \(n)").appendingPathExtension(file.pathExtension)
            n += 1
        }
        return target
    }

    /// Closes the open projects among `urls`, tabs and all, once each has
    /// finished saving (a save is written aside, and moving a package under
    /// it would lose it), then goes on. An export the user keeps going
    /// keeps its project where it is.
    private func closing(_ urls: [URL], then: @escaping () -> Void) {
        let open = urls.compactMap(openDocument(at:))
        guard !open.isEmpty else { return then() }
        var left = open.count
        for document in open {
            document.whenSaved {
                let finished = {
                    left -= 1
                    if left == 0 { then() }
                }
                if OpenProjects.shared.tabs.contains(document) {
                    OpenProjects.shared.close(document, then: finished)
                } else {
                    document.closeAfterSaving(then: finished)
                }
            }
        }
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

    /// The projects in the folder go to Twine's Trash, each to be put back
    /// into a folder of the same name, and the folder goes.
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
        Dialog.ask("\u{201C}\(folder.name)\u{201D} holds \(others) other item\(others == 1 ? "" : "s") that \(others == 1 ? "is not a Twine project" : "are not Twine projects").",
                   "Its projects go to Twine\u{2019}s Trash. The folder and everything else in it go to the Mac\u{2019}s Trash.", [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: "Move to Trash", kind: .danger, isDefault: true) { [weak self] in self?.trash(folder) },
        ])
    }

    private func trash(_ folder: Folder) {
        let fm = FileManager.default
        func inside() -> [URL] {
            (try? fm.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        }
        let projects = inside().filter { ProjectFormat.readableExtensions.contains($0.pathExtension) }
        closing(projects) { [weak self] in
            guard let self else { return }
            for url in projects { self.trash(url, from: folder.url) }
            // What is left is not Twine's: the Mac's Trash takes it, where
            // it can be put back. An empty folder simply goes.
            do {
                if inside().isEmpty {
                    try fm.removeItem(at: folder.url)
                } else {
                    try fm.trashItem(at: folder.url, resultingItemURL: nil)
                }
            } catch {
                NSApp.presentError(error)
            }
            self.refresh()
        }
    }

    /// Moves a project into `folder`, or out to the top when nil. A name
    /// already taken there gets a number.
    func move(_ url: URL, to folder: URL?) {
        let destination = folder ?? Creations.folder.standardizedFileURL
        guard url.deletingLastPathComponent().standardizedFileURL != destination.standardizedFileURL else { return }
        // Out of the Trash by a drag, under the name it went in with.
        let fromTrash = inTrash(url)
        let name = fromTrash ? readTrashLog()[url.lastPathComponent]?.name ?? url.lastPathComponent : url.lastPathComponent
        let target = Self.freeURL(for: name, in: destination)
        if fromTrash {
            do {
                try FileManager.default.moveItem(at: url, to: target)
                carry(from: url, to: target)
                forgetTrashed(url)
            } catch { NSApp.presentError(error) }
        } else if let open = openDocument(at: url) {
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
            && (items.contains { $0.url == url.standardizedFileURL } || trashed.contains { $0.url == url.standardizedFileURL })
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

    /// To Twine's Trash, where it can be put back. An open project saves
    /// and closes first.
    func moveToTrash(_ item: Item) {
        guard !isTrashed(item) else { return }
        closing([item.url]) { [weak self] in
            self?.trash(item.url, from: item.folder)
            self?.refresh()
        }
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
