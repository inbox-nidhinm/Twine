import AppKit
import MotionModel
import MotionEditing
import MotionEvaluation
import MotionRendering
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// One open project (a `.twine` package).
///
/// Saving is autosave in place: macOS writes the package back a moment after
/// each change and again on close and quit, keeps older versions for File >
/// Revert To, and never asks before closing. The undo manager is the
/// document's own, which is what drives that: every command the store records
/// counts as a change to save.
///
/// A save is written on a background thread (11 December 2026). On the main
/// thread it only takes a copy of the project, which costs nothing, as the
/// project is a value (`Saving`, taken in `changeCountToken(for:)`); turning
/// it into text and writing the package happen away from it. Done on the
/// main thread, as it was, every edit in a large project was followed a
/// second later by a freeze of 150 to 260 ms.
@objc(ProjectDocument)
final class ProjectDocument: NSDocument {
    /// Nil only between `init` and the first read.
    private(set) var store: ProjectStore?
    let editor = EditorModel()

    /// The package as it was read. Kept and updated in place on save rather
    /// than rebuilt, so the media inside it, which can run to gigabytes, is
    /// carried across saves untouched instead of being read and rewritten.
    ///
    /// Outside the main actor because `FileWrapper` cannot cross into it. Only
    /// `read` and `fileWrapper(ofType:)` touch it: a read on the main thread,
    /// a save on the thread that writes it, and never both at once, as
    /// `NSDocument` lets one thing at a time at a document's file.
    nonisolated(unsafe) private var package: FileWrapper?

    nonisolated override class var autosavesInPlace: Bool { true }

    /// Reads stay on the main thread, where the store lives: `read` steps
    /// onto the main actor.
    nonisolated override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { false }

    /// Saves are written on a background thread, from the copy taken as
    /// each one starts.
    nonisolated override func canAsynchronouslyWrite(to url: URL, ofType typeName: String,
                                                     for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    /// What one save writes, gathered on the main thread as the save starts,
    /// so the writing needs nothing more from it.
    private struct Saving: Sendable {
        var project: Project
        /// The thumbnail to write, or nil to keep the one in the package.
        var thumbnail: Data?
        /// Files imported this session, by name, where they wait.
        var staged: [String: URL]
        /// The saved package's media folder, to take files from.
        var savedMedia: URL?
    }

    /// The copy taken for the latest save to start, kept until no save is
    /// under way, and the one being written. Behind a lock since the first
    /// is set on the main thread and both are read on the thread that writes.
    private struct Saves: Sendable {
        var next: Saving?
        var writing: Saving?
    }
    private let saves = Mutex(Saves())

    /// The start of every save, on the main thread, before anything is
    /// written: `NSDocument` asks here for a mark of how far the changes
    /// have got, to count the document saved up to it afterwards. The
    /// project is copied at the same moment, so what is written is exactly
    /// what the mark stands for: a change made while the save is still
    /// being written belongs to the next one.
    override func changeCountToken(for saveOperation: NSDocument.SaveOperationType) -> Any {
        if let store {
            let project = store.project
            let saving = Saving(project: project, thumbnail: thumbnailForSaving(project), staged: stagedMedia,
                                savedMedia: fileURL?.appendingPathComponent(ProjectFormat.mediaFolderName))
            saves.withLock { $0.next = saving }
            changedSinceSave = false
        }
        return super.changeCountToken(for: saveOperation)
    }

    /// Counts the saves under way, so quitting can wait for them
    /// (`whenSaved`), and lets go of the copy once none is.
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        savesUnderWay += 1
        // The handler is called on the main thread, as `NSDocument` promises.
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            completionHandler(error)
            guard let self else { return }
            // A picture drawn for a save that failed went nowhere.
            if error != nil {
                self.thumbnailIsStale = true
                self.changedSinceSave = true
            }
            self.savesUnderWay -= 1
            guard self.savesUnderWay == 0 else { return }
            self.saves.withLock { $0.next = nil }
            let waiting = self.afterSaves
            self.afterSaves = []
            for then in waiting { then() }
        }
    }

    private var savesUnderWay = 0
    private var afterSaves: [() -> Void] = []

    /// Saves what is not yet saved, waits for any save still being written,
    /// then calls `then`. Closing the window and quitting go through here:
    /// a save now carries on after the call that started it returns, and an
    /// app that quit at once would leave it half done, with the last
    /// changes lost. This last save draws the thumbnail however slow it is,
    /// as the home screen shows it next, and nobody feels a pause in a
    /// window that is closing.
    func whenSaved(_ then: @escaping () -> Void) {
        let settled = { [weak self] in
            guard let self, self.savesUnderWay > 0 else { return then() }
            self.afterSaves.append(then)
        }
        guard !isClosed else { return settled() }
        // A save already being written that holds every change is only
        // waited for: the window's closing starts one, and the quit that
        // follows asks again.
        let edited = hasUnautosavedChanges || isDocumentEdited
        var saves = edited && (savesUnderWay == 0 || changedSinceSave)
        if !saves, thumbnailIsStale, savesUnderWay == 0 {
            updateChangeCount(.changeDone)
            saves = true
        }
        guard saves else { return settled() }
        drawsThumbnailNext = true
        autosave(withImplicitCancellability: false) { _ in settled() }
    }

    /// Whether anything has changed since the last save started.
    private var changedSinceSave = false

    /// The copy the save now being written works from. On the writing
    /// thread that is the one taken as the save started; on the main thread
    /// (a save `NSDocument` chose to write there) it is taken now, if none
    /// was.
    nonisolated private func savingNow() throws -> Saving {
        if let saving = saves.withLock({ $0.writing ?? $0.next }) { return saving }
        guard Thread.isMainThread else { throw ProjectFileError.missingDocument }
        return try MainActor.assumeIsolated {
            guard let store else { throw ProjectFileError.missingDocument }
            return Saving(project: store.project, thumbnail: thumbnailForSaving(store.project), staged: stagedMedia,
                          savedMedia: fileURL?.appendingPathComponent(ProjectFormat.mediaFolderName))
        }
    }

    nonisolated override func read(from fileWrapper: FileWrapper, ofType typeName: String) throws {
        // Only an ordinary file is read: asked for its contents, a link or
        // a folder in the document's place raises an exception, which
        // stopped the app in place of saying the project cannot be opened.
        guard fileWrapper.isDirectory,
              let file = fileWrapper.fileWrappers?[ProjectFormat.documentFileName], file.isRegularFile,
              let data = file.regularFileContents
        else { throw ProjectFileError.missingDocument }
        // A sound or video that lost its Play bar gets one back, so it shows
        // in the timeline, and an older Typewriter types rather than fades;
        // the file changes only when next saved.
        // Masks kept the old way become mask groups (`MaskConversion`).
        // Older templates' slot lists become their frames' children first, so
        // no Play bar is given to a slot's video.
        var project = MaskConversion.converted(Presets.withTypewriters(MediaPlays.withPlayBars(
            TemplateSlots.converted(try ProjectFormat.decode(data)))))
        // Files nothing in the project uses any more (their layer deleted,
        // their picture replaced) leave it here, where no undo step can
        // want them back: they used to stay in the project for good. As
        // above, the file itself changes only when next saved.
        let unused = Set(project.unusedMedia.map(\.id))
        if !unused.isEmpty { project.media.removeAll { unused.contains($0.id) } }
        let listed = Set(project.media.map(\.fileName))
        // Anything in the media folder that is not an ordinary file with a
        // plain name (a link could lead anywhere on the Mac), or that the
        // project does not list, is let go, so no save carries it on.
        if let media = fileWrapper.fileWrappers?[ProjectFormat.mediaFolderName], media.isDirectory {
            for (name, file) in media.fileWrappers ?? [:]
            where !file.isRegularFile || !FileSafety.isPlainName(name) || !listed.contains(name) {
                media.removeFileWrapper(file)
            }
        }
        package = fileWrapper
        MainActor.assumeIsolated {
            if let store {
                store.load(project)
            } else if let undo = undoManager {
                store = ProjectStore(project: project, undoManager: undo)
            }
        }
    }

    nonisolated override func fileWrapper(ofType typeName: String) throws -> FileWrapper {
        let saving = try savingNow()
        let json = try ProjectFormat.encode(saving.project)
        let thumbnail = saving.thumbnail
        let root = package ?? FileWrapper(directoryWithFileWrappers: [:])

        if let thumbnail {
            if let old = root.fileWrappers?[ProjectFormat.thumbnailFileName] { root.removeFileWrapper(old) }
            let file = FileWrapper(regularFileWithContents: thumbnail)
            file.preferredFilename = ProjectFormat.thumbnailFileName
            root.addFileWrapper(file)
        }

        if let old = root.fileWrappers?[ProjectFormat.documentFileName] { root.removeFileWrapper(old) }
        let document = FileWrapper(regularFileWithContents: json)
        document.preferredFilename = ProjectFormat.documentFileName
        root.addFileWrapper(document)

        if root.fileWrappers?[ProjectFormat.mediaFolderName] == nil {
            let media = FileWrapper(directoryWithFileWrappers: [:])
            media.preferredFilename = ProjectFormat.mediaFolderName
            root.addFileWrapper(media)
        }
        // Files imported this session are cloned into the written package
        // once it is written (`write(to:ofType:for:originalContentsURL:)`),
        // rather than carried in the wrapper, which copied every byte on the
        // main thread: three seconds of frozen app for an 844 MB video. One
        // cloned by an earlier save is taken into the wrapper from the saved
        // package, as a file read from there is, so it is linked across as
        // the rest of the media is, never copied again.
        let saved = saving.project.media.map(\.fileName)
        if let folder = root.fileWrappers?[ProjectFormat.mediaFolderName], let savedFolder = saving.savedMedia {
            for name in saved where folder.fileWrappers?[name] == nil {
                guard let file = Self.packageFile(name, in: savedFolder),
                      let wrapper = try? FileWrapper(url: file, options: []) else { continue }
                wrapper.preferredFilename = name
                folder.addFileWrapper(wrapper)
            }
        }
        package = root
        return root
    }

    /// Writes the package, then clones into it every file the project uses
    /// that it does not yet hold: those imported since it was last saved,
    /// from their staged copies, and any the wrapper did not carry, from the
    /// package as it was. On the Mac's own drive a clone takes no time and
    /// no space. A file found in neither place is left out, with a notice.
    nonisolated override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                                    originalContentsURL: URL?) throws {
        // The copy is this write's own from here to its end, and the main
        // thread, which waits for a save being written elsewhere, is let
        // go: nothing below needs it.
        let saving = try savingNow()
        saves.withLock { $0.writing = saving }
        defer { saves.withLock { $0.writing = nil } }
        if !Thread.isMainThread { unblockUserInteraction() }
        try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: originalContentsURL)
        let wanted = saving.project.media.map { (name: $0.fileName, staged: saving.staged[$0.fileName], shown: $0.originalName) }
        let fm = FileManager.default
        let folder = url.appendingPathComponent(ProjectFormat.mediaFolderName)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let before = originalContentsURL?.appendingPathComponent(ProjectFormat.mediaFolderName)
        var lost: [String] = []
        for (name, staged, shown) in wanted where FileSafety.isPlainName(name) {
            let target = folder.appendingPathComponent(name)
            guard !fm.fileExists(atPath: target.path) else { continue }
            let sources = [staged, before.flatMap { Self.packageFile(name, in: $0) }].compactMap { $0 }
            guard let source = sources.first(where: { fm.fileExists(atPath: $0.path) }) else {
                if staged != nil { lost.append(shown) }
                continue
            }
            try fm.copyItem(at: source, to: target)
        }
        if !lost.isEmpty {
            let notice = "Couldn't keep \(lost.joined(separator: ", ")) in the project."
            DispatchQueue.main.async { [weak self] in
                self?.editorController?.editor.showNotice(notice)
            }
        }
    }

    // MARK: Media

    /// Files imported this session, by their name in the package, copied
    /// aside the moment they are imported so the original can move or go.
    private var stagedMedia: [String: URL] = [:]
    private lazy var stagingFolder: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("Twine-media", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    /// Where to read an imported file: its staged copy if it came in this
    /// session, otherwise its place in the saved package. Nil if it is in
    /// neither, and the layer shows grey.
    func mediaURL(for id: UUID) -> URL? {
        guard let asset = store?.project.media.first(where: { $0.id == id }) else { return nil }
        if let staged = stagedMedia[asset.fileName] { return staged }
        guard let fileURL else { return nil }
        return Self.packageFile(asset.fileName, in: fileURL.appendingPathComponent(ProjectFormat.mediaFolderName))
    }

    /// The file `name` in a package's media `folder`, or nil when the name
    /// is not a plain file name (`FileSafety.isPlainName`: a name with a
    /// path in it reached outside the package) or what is there is not an
    /// ordinary file, such as a link, which could lead anywhere on the Mac.
    nonisolated static func packageFile(_ name: String, in folder: URL) -> URL? {
        guard FileSafety.isPlainName(name) else { return nil }
        let url = folder.appendingPathComponent(name)
        guard let kind = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              kind.isRegularFile == true, kind.isSymbolicLink != true else { return nil }
        return url
    }

    /// Every file the project uses, for an export to read on its own thread.
    var mediaURLs: [UUID: URL] {
        Dictionary((store?.project.media ?? []).compactMap { a in mediaURL(for: a.id).map { (a.id, $0) } },
                   uniquingKeysWith: { a, _ in a })
    }

    /// Copies `source` aside under `fileName`, on a worker thread.
    func stage(_ source: URL, as fileName: String) async throws {
        guard !isClosed else { throw CancellationError() }
        let folder = stagingFolder
        let target = folder.appendingPathComponent(fileName)
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: source, to: target)
        }.value
        stagedMedia[fileName] = target
    }

    /// Writes `data` aside under `fileName`, as `stage` copies a file: for
    /// pictures that come inside another file, such as an SVG's.
    func stage(_ data: Data, as fileName: String) async throws {
        guard !isClosed else { throw CancellationError() }
        let folder = stagingFolder
        let target = folder.appendingPathComponent(fileName)
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
        }.value
        stagedMedia[fileName] = target
    }

    // MARK: Saving soon

    /// macOS autosaves in its own time, which can be fifteen seconds or more
    /// after a change. That is fifteen seconds of work a crash would take, so
    /// each change also schedules a save for a second after the changes stop.
    /// A drag writes once when it ends rather than on every step.
    private var saveSoon: Timer?

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        if change != .changeCleared { changedSinceSave = true }
        scheduleSaveSoon()
    }

    private func scheduleSaveSoon() {
        saveSoon?.invalidate()
        guard !isClosed else { return }
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A drag begun within the second is left to finish: its
                // end counts as a change and brings the save back.
                if self.store?.isChanging == true { return self.scheduleSaveSoon() }
                // Undo and redo count as changes too, so a delete undone or
                // redone lets go of what it no longer needs here.
                self.editorController?.releaseUnusedMedia()
                guard self.isDocumentEdited else { return }
                self.autosave(withImplicitCancellability: false) { [weak self] error in
                    MainActor.assumeIsolated {
                        self?.noteSave(error)
                        // The home screen, if it is what shows, reads the
                        // picture just saved: the project is still open in
                        // its tab, so nothing else would tell it.
                        if error == nil, OpenProjects.shared.active == nil {
                            HomeWindowController.shared.library.refresh()
                        }
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        saveSoon = timer
    }

    /// When a save last failed and was said to have, nil while saves work.
    private var saveFailedAt: Date?

    /// Says when the save after a change fails (a full disk, a drive gone,
    /// a value that cannot be written), and when saves work again. Said once,
    /// then once a minute while it goes on: a save follows every change, and
    /// without a word every one of them could fail unseen until the project
    /// was closed, with nothing to go back to.
    private func noteSave(_ error: Error?) {
        guard let editor = editorController?.editor else { return }
        guard let error else {
            if saveFailedAt != nil { editor.showNotice("Changes are being saved again.") }
            saveFailedAt = nil
            return
        }
        if let last = saveFailedAt, Date().timeIntervalSince(last) < 60 { return }
        saveFailedAt = Date()
        editor.showNotice("Changes are not being saved. \((error as NSError).localizedDescription)")
    }

    /// Set once closed, when nothing may be staged or saved any more.
    private(set) var isClosed = false

    /// Whether the thumbnail took long enough to draw to be felt as a pause
    /// in every save (in a project of thousands of layers, a fifth of a
    /// second or more), and whether a save has since left it as it was.
    private var thumbnailIsSlow = false
    private var thumbnailIsStale = false
    /// Longer than this, and saves while editing leave the thumbnail alone.
    private static let slowThumbnail = 0.05
    /// More layers than this, and the thumbnail is taken to be slow before
    /// it has ever been drawn.
    private static let manyLayers = 400
    /// The frame the picture last drawn shows (nil inside for the first
    /// frame), unknown until one is drawn; and whether the next save draws
    /// the picture however slow it is.
    private var drawnThumbnailTime: Double??
    private var drawsThumbnailNext = false

    /// The project's tab has been set aside, so the home screen may be
    /// showing its picture: one left as it was by saves is drawn now, by a
    /// save of its own, a moment on.
    func refreshThumbnailIfStale() {
        guard thumbnailIsStale, !isClosed else { return }
        drawsThumbnailNext = true
        updateChangeCount(.changeDone)
    }

    /// The thumbnail to save, or nil to keep the one in the package. Only
    /// the home screen shows it, and only once the project is closed, so
    /// while it is slow it is drawn once, on closing, rather than with every
    /// save a second after each edit.
    ///
    /// Two things draw it all the same (10 December 2026): a new frame
    /// chosen for it from the playhead's menu, and the project's tab being
    /// set aside (`refreshThumbnailIfStale`). With tabs a project stays
    /// open while the home screen shows, so a slow project's picture never
    /// caught up: the user chose a frame for one and Home kept the old one.
    private func thumbnailForSaving(_ project: Project) -> Data? {
        // How long it takes is known only once it has been drawn, and in a
        // heavy project that first drawing was a freeze of a third of a
        // second, a moment after the session's first edit. A project of
        // many layers is taken to be slow from the start (11 December 2026).
        if drawnThumbnailTime == nil {
            var layers = 0
            project.forEachLayer { _ in layers += 1 }
            if layers > Self.manyLayers {
                thumbnailIsSlow = true
                drawnThumbnailTime = .some(project.thumbnailTime)
            }
        }
        let chosenAnew = drawnThumbnailTime.map { $0 != project.thumbnailTime } ?? false
        // Nor is it drawn while the project plays: drawing it is the one
        // part of a save still on the main thread, and even a quick one is
        // a frame or two lost.
        if thumbnailIsSlow || editor.isPlaying, !drawsThumbnailNext, !chosenAnew {
            thumbnailIsStale = true
            return nil
        }
        drawsThumbnailNext = false
        drawnThumbnailTime = .some(project.thumbnailTime)
        let began = CACurrentMediaTime()
        let made = thumbnail(of: project)
        thumbnailIsSlow = CACurrentMediaTime() - began > Self.slowThumbnail
        thumbnailIsStale = false
        return made
    }

    private func thumbnail(of project: Project) -> Data? {
        let pictures = editorController?.media ?? MediaLibrary(locate: { [mediaURLs] in mediaURLs[$0] })
        return Thumbnail.png(of: project, pictures: pictures, media: mediaURLs)
    }

    override func close() {
        saveSoon?.invalidate()
        // Saved by now, but with the thumbnail of some time before, if
        // drawing it was slow: written into the package as the project
        // closes, which is when the home screen comes to show it.
        if thumbnailIsStale, !isClosed, !hasUnautosavedChanges, let url = fileURL, let project = store?.project,
           let png = thumbnail(of: project) {
            try? png.write(to: url.appendingPathComponent(ProjectFormat.thumbnailFileName), options: .atomic)
            thumbnailIsStale = false
        }
        isClosed = true
        super.close()
        // The copies made aside are in the package now, or were never
        // wanted; left in the temporary folder, they piled up by the
        // gigabyte, one folder a session.
        if !stagedMedia.isEmpty { try? FileManager.default.removeItem(at: stagingFolder) }
    }

    /// The editor showing this document, whose pictures the thumbnail
    /// borrows and whose unused media is let go.
    private var editorController: EditorController? {
        windowControllers.lazy.compactMap { ($0 as? EditorWindowController)?.controller }.first
    }

    /// Saves anything not yet saved, then closes: for when the window turns
    /// to something else rather than closing, which would have saved itself.
    ///
    /// A save that fails keeps the project open and asks, on the window,
    /// whether to try again or close without saving: closing anyway lost
    /// the changes without a word.
    func closeAfterSaving(then: @escaping () -> Void) {
        guard hasUnautosavedChanges || isDocumentEdited else {
            close()
            return then()
        }
        autosave(withImplicitCancellability: false) { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return then() }
                guard let error else {
                    self.close()
                    return then()
                }
                self.askAfterFailedSave(error, then: then)
            }
        }
    }

    private func askAfterFailedSave(_ error: Error, then: @escaping () -> Void) {
        let nsError = error as NSError
        let reason = [nsError.localizedDescription, nsError.localizedFailureReason].compactMap { $0 }.joined(separator: " ")
        Dialog.ask("\u{201C}\(name)\u{201D} couldn't be saved.", reason, [
            .init(title: "Close Without Saving", kind: .danger) { [weak self] in
                self?.close()
                then()
            },
            .init(title: "Try Again", kind: .primary, isDefault: true) { [weak self] in
                guard let self else { return then() }
                self.closeAfterSaving(then: then)
            },
        ])
    }

    override func makeWindowControllers() {
        guard let store else { return }
        // A project with nothing in it opens in Design, where the tools
        // are: in Animate an empty project showed an empty canvas, an empty
        // timeline and no tool bar, and nothing to say where to begin. Any
        // other project opens in Animate, as before.
        if store.project.layers.isEmpty { editor.mode = .design }
        addWindowController(EditorWindowController(document: self, store: store))
    }

    /// File > Duplicate: a copy of the project beside it, "Name copy", as
    /// the home screen's Duplicate makes, opened in the window. The system's
    /// own Duplicate opens an untitled copy with no file, which in Twine has
    /// no pictures or videos (they are found through the file), is not in
    /// the projects folder, and so never shows on the home screen.
    override func duplicate(_ sender: Any?) {
        guard let url = fileURL else { return NSSound.beep() }
        editorController?.finishEditing()
        let copy = { [weak self] in
            guard let self else { return }
            let target = Creations.uniqueURL(for: "\(self.name) copy", in: url.deletingLastPathComponent())
            do {
                try FileManager.default.copyItem(at: url, to: target)
            } catch {
                return self.presentError(error, modalFor: MainWindow.window, delegate: nil, didPresent: nil, contextInfo: nil)
            }
            NSDocumentController.shared.openDocument(withContentsOf: target, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
        // The copy is of the file, so what has not been saved is saved first.
        guard hasUnautosavedChanges || isDocumentEdited else { return copy() }
        autosave(withImplicitCancellability: false) { [weak self] error in
            MainActor.assumeIsolated {
                guard let error else { return copy() }
                self?.presentError(error, modalFor: MainWindow.window, delegate: nil, didPresent: nil, contextInfo: nil)
            }
        }
    }

    /// The project's name, as the home screen and the layers panel show it.
    var name: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? displayName
    }

    /// The folder the project is kept in, as the layers panel shows it under
    /// the name (the user's request, 13 December 2026): a Home folder's
    /// name, or All Projects for one loose in the projects folder or not yet
    /// saved. A project kept somewhere else names its Finder folder.
    var folderName: String {
        guard let parent = fileURL?.deletingLastPathComponent().standardizedFileURL,
              parent.path != Creations.folder.standardizedFileURL.path else { return "All Projects" }
        return parent.lastPathComponent
    }

    /// Renames the package on disk. The document follows its file, so the
    /// window, the recent list and autosave all carry on under the new name.
    /// The move finishes a moment later (a few seconds when it saves
    /// first), so `done` says when, and whether it took.
    func rename(to newName: String, done: @escaping (Bool) -> Void = { _ in }) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = fileURL, !trimmed.isEmpty, trimmed != name, !trimmed.contains("/") else { return done(false) }
        let target = url.deletingLastPathComponent()
            .appendingPathComponent(trimmed).appendingPathExtension(url.pathExtension)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            editorController?.editor.showNotice("There is already a project called \u{201C}\(trimmed)\u{201D} here.")
            return done(false)
        }
        move(to: target) { error in
            if let error { NSApp.presentError(error) } else {
                HomeWindowController.shared.library.carry(from: url, to: target)
            }
            OpenProjects.shared.noteRenamed()
            done(error == nil)
        }
    }
}

/// The home screen's picture of a project: its first frame, through the same
/// renderer as the canvas and export.
enum Thumbnail {
    /// The longer side, in pixels. Cards are 296pt wide (9 December 2026,
    /// twice what they were), so this is sharp at 2x.
    static let longSide = 640.0

    private static var renderer: OffscreenRenderer?
    /// Video decoders of the thumbnail's own: sharing the canvas's would send
    /// its decoder back to the start on every save, and reading from there
    /// again costs the next frame on the canvas a noticeable pause.
    static let videos = MediaLibrary(locate: { located[$0] })
    private static var located: [UUID: URL] = [:]

    /// Pictures come from `pictures` (the editor's, already read, so a save
    /// never reads them all again), videos from the thumbnail's own.
    static func png(of project: Project, pictures: MediaLibrary, media: [UUID: URL] = [:]) -> Data? {
        let size = project.composition.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = longSide / max(size.width, size.height)
        let width = max(Int((size.width * scale).rounded()), 1), height = max(Int((size.height * scale).rounded()), 1)
        if renderer?.pixelWidth != width || renderer?.pixelHeight != height {
            renderer = OffscreenRenderer(pixelWidth: width, pixelHeight: height)
        }
        located = media
        // Only this project's videos stay open: kept across projects, the
        // readers of every video thumbnailed in a session piled up.
        videos.keep(only: Set(project.media.map(\.id)))
        renderer?.media = ThumbnailMedia(pictures: pictures, videos: videos)
        defer { renderer?.media = nil }
        // The frame chosen from the playhead's menu, or the first; one past
        // the end, after the scene was shortened, is the last.
        let rate = project.composition.frameRate
        let last = rate.time(ofFrame: max(project.composition.frameCount - 1, 0))
        let moment = min(max(project.thumbnailTime ?? 0, 0), last)
        guard let image = renderer?.image(of: evaluate(project, at: moment)) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// The editor's pictures with the thumbnail's own video decoders.
private final class ThumbnailMedia: MediaProvider {
    let pictures: MediaLibrary
    let videos: MediaLibrary

    init(pictures: MediaLibrary, videos: MediaLibrary) {
        self.pictures = pictures
        self.videos = videos
    }

    func image(_ mediaID: UUID) -> CGImage? { pictures.image(mediaID) }
    func contents(_ mediaID: UUID) -> AnyObject? { pictures.contents(mediaID) }
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? { videos.videoFrame(mediaID, at: time) }
}
