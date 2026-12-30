import AppKit
import UniformTypeIdentifiers
import MotionModel
import MotionEditing
import MotionEvaluation
import MotionRendering
import MotionImport

/// Everything the editor can do to a project, in one place: the canvas, the
/// panels and the menus all call in here, and this is what turns their
/// gestures into commands. It holds no state of its own beyond what it is
/// handed; the project lives in the store and the view state in the model.
@MainActor
final class EditorController {
    let store: ProjectStore
    /// The copies Duplicate last made and where their originals stood, so
    /// duplicating a copy that has been moved repeats the move.
    private var lastDuplicate: (copies: Set<UUID>, from: [UUID: Vec2])?
    let editor: EditorModel
    weak var canvas: CanvasNSView?
    /// The document, for reading and storing imported files.
    weak var document: ProjectDocument?
    /// Pictures and video frames for the canvas.
    /// The project's media, and the samples empty template slots show.
    private(set) lazy var media = MediaLibrary(locate: { [weak self] id in TemplateSampleFiles.url(for: id) ?? self?.document?.mediaURL(for: id) },
                                               followsTags: { [weak self] in self?.project.followsTags($0) ?? false })
    /// Sounds' loudness, for the timeline's Play bars.
    let waveforms = Waveforms()

    /// Lets go of the pictures, videos and waveforms of files no layer uses
    /// any more, as after a delete, an undone import or a replace. They stay
    /// in the package, so an undo brings them back from there. Run when
    /// changes settle (`ProjectDocument`), not on every step.
    func releaseUnusedMedia() {
        var used = Set<UUID>()
        project.forEachLayer { used.formUnion($0.mediaIDs) }
        // The samples are the app's own, and cheap to keep.
        media.keep(only: used.union(TemplateSampleFiles.ids))
        waveforms.keep(only: used)
        Thumbnail.videos.keep(only: used)
    }
    /// Starts reading the pictures the project's layers use, behind the
    /// ones the canvas is already waiting for, so those of layers that
    /// show later are there when playback reaches them. Only as many as
    /// fit in `MediaLibrary.mostReadAhead`, in the layers' order: the rest
    /// of a project holding more are read when they first show, still on
    /// a background thread, and appear a moment late.
    func readPicturesAhead() {
        var sizes: [UUID: Int] = [:]
        for asset in project.media where asset.kind == .image {
            sizes[asset.id] = (asset.pixelWidth ?? 0) * (asset.pixelHeight ?? 0) * 4
        }
        media.readObjectsAhead(objectsInUse)
        guard !sizes.isEmpty else { return }
        var wanted: [UUID] = []
        var seen = Set<UUID>()
        var bytes = 0
        project.forEachLayer { layer in
            for id in layer.mediaIDs {
                guard let size = sizes[id], seen.insert(id).inserted, bytes + size <= MediaLibrary.mostReadAhead else { continue }
                bytes += size
                wanted.append(id)
            }
        }
        media.readAhead(wanted)
    }

    /// The files of the 3D objects the project's layers show.
    private var objectsInUse: Set<UUID> {
        guard project.hasModels else { return [] }
        var ids = Set<UUID>()
        project.forEachLayer { if let model = $0.model { ids.insert(model.mediaID) } }
        return ids
    }

    /// Lets go of every picture and video frame held for the canvas, and
    /// closes the video files: the tab has been out of sight a while, or
    /// memory is short. All of it is read again from the files when the
    /// canvas next shows.
    func letGoOfPictures() {
        media.letGo()
        canvas?.letGoOfPictures()
    }

    /// The sound while playing.
    private lazy var audio = AudioPreview { [weak self] id in self?.document?.mediaURL(for: id) }

    #if SELFTEST
    var audioState: String { audio.state }
    #endif

    private func followAudio() {
        audio.follow(project, time: editor.time, playing: editor.isPlaying)
    }

    /// The imported file a layer plays, if it has one: its video, its sound
    /// or its 3D object.
    func asset(ofLayer id: UUID) -> MediaAsset? {
        let mediaID: UUID
        switch project.layer(withID: id)?.content {
        case .video(let c): mediaID = c.mediaID
        case .audio(let c): mediaID = c.mediaID
        case .model(let c): mediaID = c.mediaID
        default: return nil
        }
        return project.media.first { $0.id == mediaID }
    }

    init(store: ProjectStore, editor: EditorModel) {
        self.store = store
        self.editor = editor
    }

    var project: Project { store.project }

    /// What the canvas shows: the design in Design mode, the moment at the
    /// playhead in Animate mode. Cheap enough to work out on demand.
    var scene: ResolvedScene {
        editor.mode == .animate ? evaluate(store.project, at: editor.time, cache: evaluation)
            : evaluateDesign(store.project, cache: evaluation)
    }
    /// Keeps the layers no action moves from one scene to the next, which in
    /// a large project is most of the work.
    private let evaluation = EvaluationCache()

    // MARK: Modes

    /// Design builds the layout and shows it with no animation; Animate adds
    /// actions and shows the playhead's moment. Playback stops on the way
    /// into Design. The tool in hand stays: the tool bar shows in both
    /// modes (12 December 2026; before, Animate had none and the tool went
    /// back to the arrow).
    func setMode(_ mode: EditorModel.Mode) {
        guard editor.mode != mode else { return }
        if mode == .design {
            stop()
            // The timeline goes away, so the keyboard's edits go back to layers.
            editor.focus = .canvas
        }
        editor.mode = mode
    }

    func toggleMode() {
        setMode(editor.mode == .design ? .animate : .design)
    }

    // MARK: Selection

    /// The selection with anything that no longer exists left out, such as a
    /// layer an undo just took away.
    /// The selected layers' ids, in the layers' order. Read by walking the
    /// tree in place: copying every layer out to filter them took a
    /// millisecond a call in a large project, and the panels ask often.
    var selection: [UUID] {
        let picked = editor.selection
        guard !picked.isEmpty else { return [] }
        var out: [UUID] = []
        project.forEachLayer { if picked.contains($0.id) { out.append($0.id) } }
        return out
    }

    var selectedLayers: [Layer] {
        let picked = editor.selection
        guard !picked.isEmpty else { return [] }
        var out: [Layer] = []
        project.forEachLayer { if picked.contains($0.id) { out.append($0) } }
        return out
    }

    func select(_ ids: [UUID], extending: Bool = false) {
        if extending {
            var next = editor.selection
            for id in ids {
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
            }
            editor.selection = next
        } else {
            editor.selection = Set(ids)
        }
        // Actions on layers no longer selected are let go of, so they do not
        // come back selected the next time their layer is picked.
        let selectedLayers = editor.selection
        let keep = project.actions.filter { editor.selectedActions.contains($0.id) && selectedLayers.contains($0.targetLayerID) }
        editor.selectedActions = Set(keep.map(\.id))
    }

    /// Select All goes by where the person is: after a click in the
    /// timeline, every bar it shows; with the selection inside one group or
    /// frame, that group's layers; otherwise the top level's.
    func selectAll() {
        if timelineHasFocus {
            let shown = editor.timelineOnlySelected
                ? project.actions.filter { editor.selection.contains($0.targetLayerID) } : project.actions
            if !shown.isEmpty { return selectActions(Set(shown.map(\.id))) }
        }
        let parents = Set(editor.selection.map { project.location(of: $0)?.parentID })
        if parents.count == 1, let parent = parents.first.flatMap({ $0 }), let group = project.layer(withID: parent) {
            editor.selection = Set(group.children.filter { !$0.isLocked }.map(\.id))
            return
        }
        editor.selection = Set(project.layers.filter { !$0.isLocked }.map(\.id))
    }

    func deselectAll() {
        editor.selection = []
        editor.selectedActions = []
    }

    /// Whether a layer or anything above it is locked, so it cannot be picked
    /// on the canvas.
    func isLocked(_ id: UUID) -> Bool { project.isLocked(id) }

    // MARK: Running commands

    /// Runs a command as one undo step. A command that cannot apply beeps
    /// rather than failing silently.
    @discardableResult
    func perform(_ command: EditorCommand) -> Bool {
        guard !isClosed else { return false }
        do {
            try store.perform(command)
            return true
        } catch {
            NSSound.beep()
            return false
        }
    }

    /// Changes one layer through a copy of it, as one undo step.
    func edit(_ id: UUID, _ change: (inout Layer) -> Void) {
        guard var layer = project.layer(withID: id) else { return }
        change(&layer)
        perform(layerUpdate([layer]))
    }

    /// Rounds a shape's corners: the points `refs`, or every corner when
    /// nil, as one undo step, its Path actions following
    /// (`CornerEditing.setting`).
    func setCornerRadius(_ radius: Double, of id: UUID, at refs: Set<PointRef>?) {
        guard let layer = project.layer(withID: id) else { return }
        let (edited, moved) = CornerEditing.setting(radius, at: refs, of: layer, actions: project.actions)
        let update = layerUpdate([edited])
        perform(moved.isEmpty ? .batch([update], name: "Corner Radius") : .batch([update, .updateActions(moved)], name: "Corner Radius"))
    }

    /// Layer edits as one command, carrying Move actions with a moved
    /// layer (`Project.updating`).
    func layerUpdate(_ layers: [Layer]) -> EditorCommand { project.updating(layers) }

    /// A canvas resize or turn in Animate: the layers' design changes and
    /// their animation follows (the user's choice, 5 October 2026): their
    /// Move actions as `layerUpdate` carries them, and their Rotate, Resize
    /// and Scale actions' absolute values turned or grown by as much
    /// (`AnimateEditing.following`).
    func animatedUpdate(_ layers: [Layer]) -> EditorCommand {
        var carried: [Action] = []
        for layer in layers {
            guard let old = project.layer(withID: layer.id) else { continue }
            carried += AnimateEditing.following(project.actions(on: layer.id), from: old, to: layer)
        }
        let moved = layerUpdate(layers)
        return carried.isEmpty ? moved : .batch([moved, .updateActions(carried)], name: "Edit Layer")
    }

    /// Changes every selected layer the same way, as one undo step.
    func editSelection(_ change: (inout Layer) -> Void) {
        let edited = selectedLayers.map { layer -> Layer in
            var l = layer
            change(&l)
            return l
        }
        guard !edited.isEmpty else { return }
        perform(layerUpdate(edited))
    }

    // MARK: Continuous changes (drags and sliders)

    func begin(_ name: String) { store.beginContinuousChange(name) }

    /// Opens a change that takes ordinary edits as its steps, for a drag
    /// across a number field, whose every step is the field's usual commit.
    func beginScrub(_ name: String) { store.beginContinuousChange(name, folding: true) }

    /// What the inspector's number fields report their drags to.
    var scrubbing: Scrubbing { Scrubbing(begin: { [weak self] in self?.beginScrub($0) }, end: { [weak self] in self?.end() }) }

    func update(_ layers: [Layer]) {
        guard !isClosed else { return }
        try? store.updateContinuousChange(layerUpdate(layers))
    }

    func update(_ command: EditorCommand) {
        guard !isClosed else { return }
        try? store.updateContinuousChange(command)
    }

    func end() { store.endContinuousChange() }

    /// Opens the one step a new text from the Text tool and its typing
    /// make together, so a text left empty, and so taken away, leaves no
    /// step behind.
    func beginNewText() { store.beginContinuousChange(Self.newText, folding: true) }

    /// Closes the step `beginNewText` opened, if nothing has closed it since.
    func endNewText() { if store.changeName == Self.newText { end() } }

    private static let newText = "Add Text"

    /// A step of typing on the canvas, joining the steps before it with the
    /// same `key` (see `ProjectStore.perform(_:joining:)`). A joined step
    /// records nothing, so it also tells the document it has something to
    /// save: otherwise quitting or a crash mid-sentence would find nothing
    /// edited and lose the words.
    func type(_ layers: [Layer], joining key: String) {
        guard !isClosed else { return }
        try? store.perform(.batch([layerUpdate(layers)], name: "Edit Text"), joining: key)
        document?.updateChangeCount(.changeDone)
    }

    /// Finishes what is half done on the canvas, typing above all, so it is
    /// an undo step in the project before the editor gives up the window.
    func finishEditing() {
        canvas?.endTextEditing()
        end()
    }

    /// Set once the project has closed: an import still under way when it
    /// closes finishes into nothing, rather than changing a project that
    /// is gone, whose next save could write over a fresh copy of it.
    private(set) var isClosed = false

    /// Closes the editor to changes, stopping conversions under way.
    func closeDown() {
        isClosed = true
        WebMConversion.stopAll()
    }

    func cancel() { store.cancelContinuousChange() }

    // MARK: Playback

    var duration: Double { project.composition.duration }
    var frameRate: FrameRate { project.composition.frameRate }
    /// The start of the last frame: the latest moment the playhead can show.
    var lastFrameTime: Double { frameRate.time(ofFrame: max(project.composition.frameCount - 1, 0)) }

    func togglePlay() {
        cancelGlide()
        if !editor.isPlaying, editor.time >= lastFrameTime { editor.time = 0 }
        editor.isPlaying.toggle()
        followAudio()
    }

    func stop() {
        // A playhead still gliding to an action's end is let go, or the
        // next tick would put it back (Go to Start within a second of
        // adding an action did nothing).
        cancelGlide()
        if editor.isPlaying {
            editor.isPlaying = false
            // Paused on a frame, never between two.
            editor.time = min(max(frameRate.snapped(editor.time), 0), lastFrameTime)
        }
        followAudio()
    }

    /// Brings the playhead back inside the scene when the scene is made
    /// shorter under it (by the ruler, the inspector, an undo or an AI
    /// app): it used to rest past the end, where the canvas showed a moment
    /// that is not in the scene and Add Action put a bar beyond it.
    /// The moment the home screen's picture of the project shows, nil
    /// while it is the first frame.
    var thumbnailFrameTime: Double? { project.thumbnailTime }

    /// Makes the frame at `time` the project's picture on the home screen
    /// (nil for the first frame again). The picture is drawn at the next
    /// save, a moment on.
    func setThumbnailFrame(_ time: Double?) {
        let wanted = time.flatMap { $0 <= 0 ? nil : min($0, lastFrameTime) }
        guard wanted != project.thumbnailTime else { return }
        perform(.setThumbnailTime(wanted))
        editor.showNotice(wanted == nil ? "The first frame is the thumbnail" : "This frame is the thumbnail")
    }

    func keepPlayheadInScene() {
        if editor.time > lastFrameTime {
            cancelGlide()
            editor.time = lastFrameTime
        }
    }

    /// Moves the playhead, landing on a frame.
    func seek(to time: Double) {
        cancelGlide()
        editor.time = min(max(frameRate.snapped(time), 0), lastFrameTime)
    }

    /// The playhead sliding to where a click landed, rather than jumping.
    private var glideTimer: Timer?
    static let glideLength = 0.22

    /// Moves the playhead to `time` over a moment, easing out, and lands on
    /// the frame. Any other seek, a scrub or playing takes over at once.
    func glide(to time: Double, over length: Double = EditorController.glideLength, eased: Bool = true) {
        cancelGlide()
        let target = min(max(frameRate.snapped(time), 0), lastFrameTime)
        let from = editor.time
        guard abs(target - from) > 1e-9 else { return }
        let began = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = min((CACurrentMediaTime() - began) / max(length, 0.01), 1)
                let progress = eased ? 1 - pow(1 - t, 3) : t
                self.editor.time = t >= 1 ? target : from + (target - from) * progress
                if t >= 1 { self.cancelGlide() }
            }
        }
        // Also while the mouse is down, so it runs during a click's tracking.
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
    }

    private func cancelGlide() {
        glideTimer?.invalidate()
        glideTimer = nil
    }

    func step(_ frames: Int) {
        stop()
        seek(to: frameRate.time(ofFrame: frameRate.frame(at: editor.time) + frames))
        editor.viewport.follow(editor.time)
    }

    /// Jumps the playhead to the next or previous start or end of any action.
    func jumpToEdge(forward: Bool) {
        stop()
        let target = forward ? ActionEditing.edge(after: editor.time, in: project)
                             : ActionEditing.edge(before: editor.time, in: project)
        if let target { seek(to: target) } else { NSSound.beep() }
        editor.viewport.follow(editor.time)
    }

    func jumpToStart() { stop(); editor.time = 0; editor.viewport.follow(0) }
    func jumpToEnd() { stop(); editor.time = lastFrameTime; editor.viewport.follow(lastFrameTime) }

    /// Called by the display's clock while playing. Plays in real time, and
    /// either loops or stops on the last frame.
    func advance(by seconds: Double) {
        guard editor.isPlaying else { return }
        var next = editor.time + seconds
        if next > lastFrameTime {
            if editor.loops && duration > 0 {
                next = next.truncatingRemainder(dividingBy: duration)
                if next > lastFrameTime { next = 0 }
            } else {
                next = lastFrameTime
                editor.isPlaying = false
            }
        }
        editor.time = next
        editor.viewport.follow(next)
        followAudio()
    }

    // MARK: Importing

    /// Imports pictures, video and sound as new layers, centred on `point`
    /// (the middle of the composition when nil), and selects them. A video
    /// or a sound gets a Play bar for its whole length, at the playhead in
    /// Animate and at the start in Design. A file already in the project is
    /// used again rather than stored twice. Files that are none of these, or
    /// will not open, are skipped with a beep.
    func importMedia(_ urls: [URL], at point: Vec2? = nil) {
        guard document != nil else { return }
        // SVG files are drawings to take apart, not pictures.
        let drawings = urls.filter { $0.pathExtension.lowercased() == "svg" }
        let urls = urls.filter { $0.pathExtension.lowercased() != "svg" }
        for (i, url) in drawings.enumerated() { importSVG(url, at: point.map { Vec2($0.x + Double(i) * 20, $0.y + Double(i) * 20) }) }
        guard !urls.isEmpty else { return }
        Task { @MainActor in await importFiles(urls, at: point) }
    }

    /// The import itself, done once every file is in or skipped. `label`
    /// names what is imported in the notice (the file's name, or the count).
    /// Gives the new layers, which AI tools wait for.
    @discardableResult
    func importFiles(_ urls: [URL], at point: Vec2?, label: String? = nil, undoName: String? = nil) async -> [UUID] {
        guard let document else { return [] }
        // A notice follows the import once it takes a moment, a WebM's
        // conversion at once, and says when it is done.
        let label = label ?? (urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")
        let work = editor.beginWork("Importing \(label)", after: urls.contains(where: WebMConversion.isWebM) ? 0 : 0.4)
        var commands: [EditorCommand] = []
        var added: [UUID] = []
        var skipped: [String] = []
        var refusal: String?
        var oversized: [String] = []
        let composition = project.composition
        let center = point ?? Vec2(Double(composition.width) / 2, Double(composition.height) / 2)
        var offset = 0.0
        var known = project.media
        // Play bars go at the bottom of the timeline, in import order.
        var nextRow = ActionFactory.nextRowOrder(in: project)
        for url in urls {
            let asset: MediaAsset
            if WebMConversion.isWebM(url) {
                guard let brought = await bringInWebM(url, known: known, work: work) else { continue }
                if urls.count > 1 { editor.updateWork(work, text: "Importing \(label)", fraction: nil) }
                asset = brought.asset
                if brought.isNew {
                    commands.append(.addMedia(asset))
                    known.append(asset)
                }
            } else {
                if MediaImport.isOversizedPicture(url) { oversized.append(url.lastPathComponent); continue }
                guard var described = await MediaImport.describe(url) else {
                    skipped.append(url.lastPathComponent)
                    if refusal == nil { refusal = await MediaImport.refusal(url) }
                    continue
                }
                if let existing = MediaImport.copy(of: described, in: known) {
                    described = existing
                } else {
                    do { try await document.stage(url, as: described.fileName) } catch { skipped.append(url.lastPathComponent); continue }
                    commands.append(.addMedia(described))
                    known.append(described)
                }
                asset = described
            }
            let name = url.deletingPathExtension().lastPathComponent
            let layer = LayerFactory.media(asset, center: Vec2(center.x + offset, center.y + offset),
                                           fitting: composition.size, name: name)
            offset += 20
            commands.append(.insertLayers([layer], parentID: nil, index: nil))
            if asset.kind == .video || asset.kind == .audio || (asset.kind == .model && asset.duration != nil) {
                let start = editor.mode == .animate ? frameRate.snapped(editor.time) : 0
                let play = Action(target: layer.id, start: start,
                                  duration: max(frameRate.snapped(asset.duration ?? 1), frameRate.frameDuration),
                                  name: "Play", rowOrder: nextRow, spec: .play(PlayAction()))
                nextRow += 1
                commands.append(.insertActions([play]))
            }
            added.append(layer.id)
        }
        // Said after the work's own last word, so it is not written over:
        // which files would not open (there used to be only a beep), and
        // which were too large.
        defer {
            var notes: [String] = []
            if let first = skipped.first {
                notes.append(skipped.count == 1 && refusal != nil ? refusal! : "Couldn't open \(first)\(skipped.count > 1 ? " and \(skipped.count - 1) more" : "").")
            }
            if !oversized.isEmpty { notes.append(MediaImport.oversizedNotice(oversized)) }
            if !notes.isEmpty { editor.showNotice(notes.joined(separator: " ")) }
        }
        guard !commands.isEmpty, perform(.batch(commands, name: undoName ?? (added.count == 1 ? "Import" : "Import Files"))) else {
            editor.finishWork(work, done: nil)
            return []
        }
        select(added)
        editor.finishWork(work, done: "Imported \(added.count == urls.count ? label : "\(added.count) of \(urls.count) files")")
        return added
    }

    // MARK: Pictures and video

    /// Asks for one file of one of `types`, as a sheet on the window.
    private func chooseFile(_ types: [UTType], then use: @escaping (URL) -> Void) {
        guard let window = canvas?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak panel] response in
            guard response == .OK, let url = panel?.url else { return }
            use(url)
        }
    }

    /// A file brought into the project, or the copy already there, with
    /// whether it is new to the project. Nil, with a beep, for a file of
    /// another kind than `kind` or one that will not open.
    private func bringIn(_ url: URL, as kind: MediaKind) async -> (asset: MediaAsset, isNew: Bool)? {
        if WebMConversion.isWebM(url) {
            guard kind == .video else {
                editor.showNotice("\(url.lastPathComponent) isn't a picture.")
                return nil
            }
            let work = editor.beginWork("Importing \(url.lastPathComponent)", after: 0)
            let brought = await bringInWebM(url, known: project.media, work: work)
            editor.finishWork(work, done: brought == nil ? nil : "Imported \(url.lastPathComponent)")
            return brought
        }
        if MediaImport.isOversizedPicture(url) {
            editor.showNotice(MediaImport.oversizedNotice([url.lastPathComponent]))
            return nil
        }
        let work = editor.beginWork("Importing \(url.lastPathComponent)", after: 0.4)
        guard let document, let described = await MediaImport.describe(url) else {
            editor.finishWork(work, done: nil)
            editor.showNotice(await MediaImport.refusal(url))
            return nil
        }
        guard described.kind == kind else {
            editor.finishWork(work, done: nil)
            editor.showNotice("\(url.lastPathComponent) isn't a \(kind == .video ? "video" : kind == .audio ? "sound" : kind == .model ? "3D object" : "picture").")
            return nil
        }
        if let existing = MediaImport.copy(of: described, in: project.media) {
            editor.finishWork(work, done: "Imported \(url.lastPathComponent)")
            return (existing, false)
        }
        do { try await document.stage(url, as: described.fileName) } catch {
            editor.finishWork(work, done: nil)
            editor.showNotice("Couldn't copy \(url.lastPathComponent) into the project.")
            return nil
        }
        editor.finishWork(work, done: "Imported \(url.lastPathComponent)")
        return (described, true)
    }

    /// A WebM made into a movie macOS can open (`WebMConversion`) and staged,
    /// or the one already in the project from the same file: it is known by
    /// the WebM's own fingerprint, so importing it again converts nothing.
    /// What goes wrong is said in a notice; how far the conversion has got
    /// is shown on `work`'s.
    private func bringInWebM(_ url: URL, known: [MediaAsset], work: UUID) async -> (asset: MediaAsset, isNew: Bool)? {
        guard let document, let hash = await MediaImport.fingerprint(url) else { NSSound.beep(); return nil }
        if let existing = known.first(where: { $0.contentHash == hash }) { return (existing, false) }
        let text = "Converting \(url.lastPathComponent)"
        editor.updateWork(work, text: text, fraction: 0)
        do {
            let movie = try await WebMConversion.convert(url) { [weak self] fraction in
                Task { @MainActor [weak self] in self?.editor.updateWork(work, text: text, fraction: fraction) }
            }
            defer { try? FileManager.default.removeItem(at: movie) }
            guard var asset = await MediaImport.describe(movie) else {
                editor.showNotice("\(url.lastPathComponent) was converted but couldn't be opened.")
                return nil
            }
            asset.originalName = url.lastPathComponent
            asset.contentHash = hash
            try await document.stage(movie, as: asset.fileName)
            return (asset, true)
        } catch {
            editor.showNotice(error.localizedDescription)
            return nil
        }
    }

    /// Swaps a picture's or a video's file for another chosen in a panel,
    /// keeping the layer, its box and every action on it.
    func replaceMedia(of id: UUID) {
        guard let layer = project.layer(withID: id) else { return }
        if case .video = layer.content {
            chooseFile([.movie]) { [weak self] url in self?.replaceMedia(of: id, with: url) }
        } else if layer.model != nil {
            chooseFile(MediaImport.objectTypes) { [weak self] url in self?.replaceObject(of: id, with: url) }
        } else if layer.picture != nil {
            chooseFile([.image]) { [weak self] url in self?.replaceMedia(of: id, with: url) }
        }
    }

    /// Another object in the layer's place, as tall as the one before, with
    /// its turn and every action kept.
    private func replaceObject(of id: UUID, with url: URL) {
        Task { @MainActor in
            guard let (asset, isNew) = await bringIn(url, as: .model), var layer = project.layer(withID: id), layer.model != nil else { return }
            layer.model?.mediaID = asset.id
            if let w = asset.pixelWidth, let h = asset.pixelHeight, h > 0 {
                let kept = layer.keepsProportions
                layer.keepsProportions = false
                layer = layer.resized(toWidth: (layer.size.height * Double(w) / Double(h)).rounded())
                layer.keepsProportions = kept
            }
            let plays = PictureEditing.plays(replacing: layer, with: asset, at: editor.mode == .animate ? frameRate.snapped(editor.time) : 0, in: project)
            perform(.batch((isNew ? [.addMedia(asset)] : []) + [.updateLayers([layer])] + plays, name: "Replace Object"))
        }
    }

    func replaceMedia(of id: UUID, with url: URL) {
        guard let layer = project.layer(withID: id) else { return }
        if layer.model != nil { return replaceObject(of: id, with: url) }
        let isVideo: Bool
        if case .video = layer.content { isVideo = true } else if layer.picture != nil { isVideo = false } else { return }
        let old = layer.mediaIDs.first.flatMap { m in project.media.first { $0.id == m } }
        Task { @MainActor in
            guard let (asset, isNew) = await bringIn(url, as: isVideo ? .video : .image),
                  let current = project.layer(withID: id) else { return }
            var commands: [EditorCommand] = isNew ? [.addMedia(asset)] : []
            if isVideo {
                let replaced = PictureEditing.replacingVideo(current, with: asset, old: old, actions: project.actions)
                commands.append(.updateLayers([replaced.layer]))
                if !replaced.actions.isEmpty { commands.append(.updateActions(replaced.actions)) }
            } else {
                commands.append(.updateLayers([PictureEditing.replacingPicture(current, with: asset, old: old)]))
            }
            perform(.batch(commands, name: isVideo ? "Replace Video" : "Replace Image"))
        }
    }

    /// Fills a shape's first fill with a picture chosen in a panel.
    /// The fill at `index` (the top one when nil) becomes a picture chosen
    /// in a panel.
    func fillWithPicture(_ id: UUID, at index: Int? = nil) {
        let fill = index.flatMap { i in project.layer(withID: id)?.look?.fills.indices.contains(i) == true
            ? project.layer(withID: id)?.look?.fills[i].id : nil }
        chooseFile([.image]) { [weak self] url in self?.fillWithPicture(id, from: url, fill: fill) }
    }

    /// The fill with id `fill` (the top one when nil or gone) becomes the
    /// picture at `url`.
    func fillWithPicture(_ id: UUID, from url: URL, fill: UUID? = nil) {
        Task { @MainActor in
            guard let (asset, isNew) = await bringIn(url, as: .image),
                  var layer = project.layer(withID: id), var shape = layer.look else { return }
            let paint = Paint.image(ImagePaint(mediaID: asset.id))
            if let i = shape.fills.firstIndex(where: { $0.id == fill }) ?? shape.topFillIndex {
                shape.fills[i].paint = paint
            } else {
                shape.fills = [Fill(paint: paint)]
            }
            layer.look = shape
            perform(.batch((isNew ? [.addMedia(asset)] : []) + [.updateLayers([layer])], name: "Image Fill"))
        }
    }

    // MARK: Templates

    /// Adds a template filling the composition in front of everything, its
    /// bar across the scene, and selects it. The selected picture layers go
    /// into its slots in their place.
    func addTemplate(_ kind: TemplateKind) {
        // Selected pictures and videos go into its slots.
        let pictures = selectedLayers.filter { $0.slotMedia != nil }
        let (command, id) = Templates.adding(kind, to: project, replacing: pictures)
        guard perform(command) else { return }
        editor.selectedActions = []
        editor.selection = [id]
    }

    /// Turns a template into an ordinary frame in 3D of cards and actions.
    func splitTemplate(_ id: UUID) {
        if Templates.splitIsTooLong(id, in: project) {
            return editor.showNotice("That is too many loops to split into layers. Give the template's bar fewer loops first.")
        }
        guard let command = Templates.split(id, in: project) else { return NSSound.beep() }
        if perform(command) { editor.selection = [id] }
    }

    /// Changes a template's setup, as one undo step.
    func editTemplate(_ id: UUID, _ change: (inout TemplateSetup) -> Void) {
        edit(id) { layer in
            guard var setup = layer.template else { return }
            change(&setup)
            layer.template = setup
        }
    }

    /// The template a slot layer belongs to, and which slot it is.
    func templateSlot(_ id: UUID) -> (template: Layer, index: Int)? {
        guard let parent = project.location(of: id)?.parentID, let frame = project.layer(withID: parent), frame.isTemplate,
              let index = frame.templateSlotLayers.firstIndex(where: { $0.id == id }) else { return nil }
        return (frame, index)
    }

    /// Adds an empty slot after the last of template `id`'s.
    func addTemplateSlot(_ id: UUID) {
        edit(id) { layer in
            guard layer.isTemplate, layer.children.count < TemplateCards.maxSlots else { return }
            layer.templateSlotLayers.append(TemplateSlots.layer(nil, in: layer.size))
        }
    }

    /// Empties slot `slot` of template `id`: its cards show a sample again.
    func emptyTemplateSlot(_ id: UUID, slot: Int) {
        edit(id) { layer in
            var slots = layer.templateSlotLayers
            guard slots.indices.contains(slot) else { return }
            slots[slot] = TemplateSlots.layer(nil, in: layer.size).withID(slots[slot].id)
            layer.templateSlotLayers = slots
        }
    }

    /// The slot layer a card of template `id` shows: for a double-click on
    /// the card, which goes in to it.
    func templateSlotLayer(showing card: UUID, in id: UUID) -> UUID? {
        guard let frame = project.layer(withID: id), let setup = frame.template else { return nil }
        let state = ActionTracks(project.actions).state(of: frame, at: editor.mode == .design ? 0 : editor.time)
        let phase = editor.mode == .design ? setup.pose : state.template.phase ?? setup.pose
        guard let slot = TemplateCards.slot(of: card, in: frame, setup: setup.tuned(state.template.settings), phase: phase) else { return nil }
        let slots = frame.templateSlotLayers
        return slots.indices.contains(slot) ? slots[slot].id : nil
    }

    /// Puts a picture chosen in a panel into slot `slot` of template `id`.
    func chooseTemplatePicture(_ id: UUID, slot: Int) {
        chooseFile([.image, .movie]) { [weak self] url in self?.setTemplatePicture(id, slot: slot, from: url) }
    }

    func setTemplatePicture(_ id: UUID, slot: Int, from url: URL) {
        setTemplateMedia(id, from: slot, urls: [url])
    }

    /// Pictures or videos into template `id`'s slots, the first into
    /// `slot` and the rest after it, adding slots past the end. Files that
    /// are neither are left out with a beep. The work, for those who wait.
    @discardableResult
    func setTemplateMedia(_ id: UUID, from slot: Int, urls: [URL]) -> Task<Void, Never> {
        Task { @MainActor in
            var assets: [MediaAsset] = []
            var added: [MediaAsset] = []
            for url in urls {
                guard let (asset, isNew) = await bringIn(url, as: Self.slotKind(of: url)) else { continue }
                assets.append(asset)
                if isNew, !added.contains(where: { $0.id == asset.id }) { added.append(asset) }
            }
            guard !assets.isEmpty, var layer = project.layer(withID: id), layer.isTemplate else { return }
            var slots = layer.templateSlotLayers
            for (k, asset) in assets.enumerated() {
                let i = max(slot, 0) + k
                guard i < TemplateCards.maxSlots else { break }
                let made = TemplateSlots.layer(asset, in: layer.size)
                // A slot filled again stays the same layer, so it stays selected.
                if i < slots.count { slots[i] = made.withID(slots[i].id) } else { slots.append(made) }
            }
            layer.templateSlotLayers = slots
            perform(.batch(added.map { .addMedia($0) } + [.updateLayers([layer])],
                           name: assets.count == 1 ? "Template Picture" : "Template Pictures"))
        }
    }

    /// Files dropped on one of template `id`'s cards on the canvas go into
    /// the slot that card shows, or, on an empty card, the first empty slot.
    func dropOnTemplate(_ id: UUID, card: UUID, urls: [URL]) {
        guard let slots = project.layer(withID: id)?.templateSlots else { return }
        let shown = scene.layers.lazy.filter { $0.id == card || $0.parentID == card }.compactMap(Self.media(of:)).first
        // A card showing a sample is an empty slot: the first that shows that sample.
        let sampled = shown.flatMap { m in
            slots.indices.first { slots[$0] == nil && TemplateSamples.sample(for: $0).id == m }
        }
        let slot = sampled ?? shown.flatMap { m in slots.firstIndex(of: m) }
            ?? slots.firstIndex(of: nil) ?? slots.count
        setTemplateMedia(id, from: slot, urls: urls)
    }

    /// The picture or video a drawn layer shows.
    private static func media(of layer: ResolvedLayer) -> UUID? {
        switch layer.content {
        case .video(let media, _, _): return media
        case .shape(let shape):
            for paint in shape.fills { if case .image(let image) = paint { return image.mediaID } }
            return nil
        default: return nil
        }
    }

    /// A video's file goes into a slot as a video; anything else as a picture.
    private static func slotKind(of url: URL) -> MediaKind {
        if WebMConversion.isWebM(url) { return .video }
        let type = UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .movie) == true || type?.conforms(to: .audiovisualContent) == true ? .video : .image
    }

    /// Changes how a layer's picture fills it. Crop starts cropping on the
    /// canvas, with the picture where it was.
    func setPictureMode(_ id: UUID, _ mode: ImageScaleMode) {
        guard let layer = project.layer(withID: id), let picture = layer.picture else { return }
        if picture.paint.mode != mode {
            perform(.batch([.updateLayers([PictureEditing.settingMode(layer, to: mode, pictures: project.pictureSizes)])],
                           name: "Image \(mode.title)"))
        }
        if mode == .crop { canvas?.beginCropping(id) }
    }

    /// Turns a layer's picture a quarter clockwise.
    func turnPicture(_ id: UUID) {
        guard let layer = project.layer(withID: id), layer.picture != nil else { return }
        perform(.batch([.updateLayers([PictureEditing.turned(layer)])], name: "Turn Image"))
    }

    /// A layer's picture, or its video's first frame, for the inspector.
    func preview(of mediaID: UUID) -> CGImage? {
        guard let asset = project.media.first(where: { $0.id == mediaID }) else { return nil }
        return asset.kind == .video ? media.videoFrame(mediaID, at: 0) : media.image(mediaID)
    }

    /// An SVG file as editable layers in a frame, centred on `point` (or the
    /// composition), shrunk to fit the composition if it is larger. Its
    /// pictures, embedded or drawn from its text, come into the project too.
    /// One undo step. The work gives the new frame, for those who wait.
    @discardableResult
    func importSVG(_ url: URL, at point: Vec2? = nil) -> Task<UUID?, Never>? {
        guard let document else { return nil }
        let composition = project.composition
        let center = point ?? Vec2(Double(composition.width) / 2, Double(composition.height) / 2)
        let name = url.deletingPathExtension().lastPathComponent
        let fitting = composition.size
        return Task { @MainActor in
            // Read on a worker thread: a large drawing takes a while, and the
            // app should not freeze meanwhile. A notice says it is under
            // way once it has taken a moment, and when it is done.
            let work = editor.beginWork("Importing \(url.lastPathComponent)", after: 0.4)
            let reading = Task.detached(priority: .userInitiated) { () -> SVGImport.Result? in
                // Read whole into memory, so a file far past any drawing is refused first.
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= SVGImport.largestFile,
                      let data = try? Data(contentsOf: url) else { return nil }
                return try? SVGImport.read(data, name: name, center: center, fitting: fitting)
            }
            guard let read = await reading.value else {
                editor.finishWork(work, done: nil)
                editor.showNotice("Couldn't read \(url.lastPathComponent).")
                return nil
            }
            let result = read.reusing(project.media)
            var commands: [EditorCommand] = []
            for item in result.media {
                do { try await document.stage(item.data, as: item.asset.fileName) } catch {
                    editor.finishWork(work, done: nil)
                    editor.showNotice("Couldn't copy \(url.lastPathComponent)'s pictures into the project.")
                    return nil
                }
                commands.append(.addMedia(item.asset))
            }
            commands.append(.insertLayers([result.layer], parentID: nil, index: nil))
            guard perform(.batch(commands, name: "Import SVG")) else {
                editor.finishWork(work, done: nil)
                return nil
            }
            select([result.layer.id])
            editor.finishWork(work, done: "Imported \(url.lastPathComponent)")
            return result.layer.id
        }
    }

    /// Layers copied with the Twine plugin in Figma, at their exact size,
    /// centred in the composition, which is never resized to fit them (the
    /// user's choice: they size it themselves). Their pictures come too.
    /// One undo step. Fonts this Mac lacks are named in a notice; the text
    /// shows in a stand-in until they are installed.
    func pasteFromFigma(_ text: String) {
        Task { @MainActor in
            // Read on a worker thread, pictures and all, as an SVG is, with
            // a notice once it has taken a moment.
            let work = editor.beginWork("Pasting from Figma", after: 0.4)
            defer { editor.finishWork(work, done: nil) }
            guard let read = await Task.detached(priority: .userInitiated, operation: { try? FigmaImport.read(text) }).value
            else { return editor.showNotice("Couldn't read what was copied from Figma. Copy it again with the Twine plugin.") }
            await insertFromFigma(read)
        }
    }

    /// Pastes Figma's own copy (⌘C in Figma, no plugin): read on a worker
    /// thread, its pictures downloaded from Figma's links, then built as
    /// the plugin's copy is. Pictures that could not be downloaded are left
    /// out, and said so.
    func pasteFigmaCopy(_ html: String) {
        Task { @MainActor in
            let work = editor.beginWork("Pasting from Figma", after: 0.4)
            defer { editor.finishWork(work, done: nil) }
            let copy: FigmaClipboard.Copy
            do {
                copy = try await Task.detached(priority: .userInitiated) { try FigmaClipboard.read(html: html) }.value
            } catch {
                return editor.showNotice("Couldn't read this copy from Figma. Paste it with the Twine plugin instead.")
            }
            var pictures: [String: Data] = [:]
            if !copy.pictureLinks.isEmpty {
                pictures = await FigmaPictures.download(copy.pictureLinks) { [editor] done, total in
                    editor.updateWork(work, text: "Downloading pictures from Figma", fraction: total > 0 ? Double(done) / Double(total) : nil)
                }
                editor.updateWork(work, text: "Pasting from Figma", fraction: nil)
            }
            let payload = copy.payload
            let found = pictures
            guard let read = await Task.detached(priority: .userInitiated, operation: { try? FigmaImport.read(payload, pictures: found) }).value
            else { return editor.showNotice("Couldn't read this copy from Figma. Paste it with the Twine plugin instead.") }
            let missing = copy.pictureLinks.count - pictures.count
            await insertFromFigma(read, firstNote: missing > 0
                ? (missing == 1 ? "A picture couldn't be downloaded from Figma, so it was left out."
                                : "\(missing) pictures couldn't be downloaded from Figma, so they were left out.")
                : nil)
        }
    }

    /// Puts what was read from Figma in the middle of the composition, as
    /// one undo step, and says what was missing or left out.
    private func insertFromFigma(_ read: FigmaImport.Result, firstNote: String? = nil) async {
        guard let document else { return }
        var commands: [EditorCommand] = []
        // Whole pixels, so edges that were crisp in Figma stay so.
        let c = project.composition
        let offset = Vec2((Double(c.width) / 2 - read.bounds.center.x).rounded(),
                          (Double(c.height) / 2 - read.bounds.center.y).rounded())
        for item in read.media where !project.media.contains(where: { $0.contentHash == item.asset.contentHash }) {
            do { try await document.stage(item.data, as: item.asset.fileName) } catch {
                return editor.showNotice("Couldn't copy the pictures from Figma into the project.")
            }
            commands.append(.addMedia(item.asset))
        }
        let layers = read.layers.map { $0.translated(by: offset) }.map { reusingKnownPictures($0, from: read.media) }
        commands.append(.insertLayers(layers, parentID: nil, index: nil))
        guard perform(.batch(commands, name: "Paste from Figma")) else { return }
        select(layers.map(\.id))
        var notes: [String] = []
        if !read.missingFonts.isEmpty {
            let names = read.missingFonts.joined(separator: ", ")
            notes.append(read.missingFonts.count == 1 ? "\(names) isn't installed, so a stand-in font shows until it is."
                                                      : "\(names) aren't installed, so a stand-in font shows until they are.")
        }
        notes += read.warnings.prefix(2)
        if read.warnings.count > 2 { notes.append("And \(read.warnings.count - 2) more left out.") }
        if let firstNote { notes.insert(firstNote, at: 0) }
        if !notes.isEmpty { editor.showNotice(notes.joined(separator: " ")) }
    }

    /// A pasted layer's pictures taken from the project where it already has
    /// the same file.
    private func reusingKnownPictures(_ layer: Layer, from media: [SVGImport.EmbeddedMedia]) -> Layer {
        var l = layer
        if var look = l.look {
            for i in look.fills.indices {
                guard case .image(var p) = look.fills[i].paint,
                      let hash = media.first(where: { $0.asset.id == p.mediaID })?.asset.contentHash,
                      let known = project.media.first(where: { $0.contentHash == hash }) else { continue }
                p.mediaID = known.id
                look.fills[i].paint = .image(p)
            }
            l.look = look
        }
        l.children = l.children.map { reusingKnownPictures($0, from: media) }
        return l
    }

    // MARK: Actions

    /// Kinds of action the selection can take together.
    var availableActions: [ActionKind] { ActionFactory.kinds(for: selectedLayers, in: project) }

    /// Adds an action of `kind` to every selected layer, at the playhead, on
    /// new rows at the bottom of the timeline, and selects them.
    func addAction(_ kind: ActionKind) {
        let tracks = ActionTracks(project.actions)
        let made = selectedLayers.filter { ActionFactory.kinds(for: $0, in: project).contains(kind) }.map { layer in
            ActionFactory.make(kind, for: layer, at: editor.time, state: tracks.state(of: layer, at: editor.time),
                               frameRate: frameRate, rowOrder: 0, mediaLength: asset(ofLayer: layer.id)?.duration,
                               duration: AppSettings.shared.actionDuration, easing: AppSettings.shared.newActionEasing)
        }.map { action in
            // Dashes flow steadily, and Posterize Time steps, from the
            // playhead to the end of the scene.
            guard action.spec.kind == .dash || action.spec.kind == .posterizeTime else { return action }
            var a = action
            a.easing = .linear
            a.duration = max(frameRate.snapped(project.composition.duration - a.start), a.duration)
            return a
        }
        insertAndShow(made, name: made.first.map { "Add \($0.name)" } ?? "Add Action")
    }

    var availablePresets: [Preset] { Presets.available(for: selectedLayers, in: project) }

    /// Applies a preset to every selected layer that can take it, at the
    /// playhead: one bar each, on new rows at the bottom, selected and
    /// played, as Add Action's are. Its settings are in the inspector.
    func addPreset(_ preset: Preset) {
        let layers = selectedLayers.filter { Presets.suits(preset, [$0], in: project) }
        let made = layers.map { Presets.action(preset, for: $0, at: editor.time, frameRate: frameRate) }
        insertAndShow(made, name: preset.name)
    }

    /// The selected preset bars.
    var selectedPresetBars: [Action] {
        selectedActions.filter { if case .preset = $0.spec { return true } else { return false } }
    }

    /// The presets every selected preset bar's layer can take, to swap in.
    var swappablePresets: [Preset] {
        let ids = Set(selectedPresetBars.map(\.targetLayerID))
        return Presets.available(for: ids.compactMap(project.layer(withID:)), in: project)
    }

    /// Turns every selected preset bar into `preset` where it stands, as one
    /// undo step (`Presets.swapped`): its place stays, and its name, easing
    /// and length follow unless they were changed by hand.
    func swapPresets(to preset: Preset) {
        editActions("Swap Preset") { a in
            guard let layer = project.layer(withID: a.targetLayerID),
                  Presets.available(for: [layer], in: project).contains(preset),
                  let swapped = Presets.swapped(a, to: preset, on: layer, frameRate: frameRate) else { return }
            a = swapped
        }
    }

    /// Whether any selected action is a preset bar Split into Actions can
    /// take apart: not one moving letters one by one, or clipping.
    var canSplitPresets: Bool {
        selectedActions.contains { if case .preset(let p) = $0.spec { return Presets.splits(p) } else { return false } }
    }

    /// Swaps each selected preset bar for the ordinary actions it is made of,
    /// playing the same, in one undo step, and selects them.
    func splitSelectedPresets() {
        let tracks = ActionTracks(project.actions)
        var removed: Set<UUID> = []
        var added: [Action] = []
        for action in selectedActions {
            guard let layer = project.layer(withID: action.targetLayerID),
                  let parts = Presets.split(action, of: layer, from: tracks.inheritedState(for: action, of: layer),
                                            frameRate: frameRate) else { continue }
            removed.insert(action.id)
            added += parts
        }
        guard !removed.isEmpty else { return NSSound.beep() }
        if perform(.batch([.deleteActions(removed), .insertActions(added)], name: "Split into Actions")) {
            selectActions(Set(added.map(\.id)))
            editor.focus = .timeline
        }
    }

    /// Puts new actions on rows at the bottom, selects them, brings their
    /// rows into view, and plays them: the playhead runs from their start to
    /// their end at real speed (a long run hurried to a second) and waits
    /// there, ready for the next to follow on.
    private func insertAndShow(_ made: [Action], name: String) {
        let added = ActionEditing.appendingRows(made, in: project)
        guard !added.isEmpty else { return NSSound.beep() }
        guard perform(.batch([.insertActions(added)], name: name)) else { return }
        selectActions(Set(added.map(\.id)))
        // The keys follow the new bars, as after a click on them: Delete
        // straight after adding an action took the whole layer, since the
        // last click had been on the canvas or in the inspector.
        editor.focus = .timeline
        editor.reveal(added)
        // A Posterize Time bar runs to the end of the scene and shows only
        // in how other actions play: gliding there would lose the place.
        guard let last = added.filter({ $0.spec.kind != .posterizeTime }).max(by: { $0.end < $1.end }),
              last.end > editor.time else { return }
        stop()
        glide(to: last.end, over: min(last.end - editor.time, 1), eased: false)
    }

    // MARK: Action selection

    /// Selected actions that still exist and whose layers are still selected:
    /// picking another layer on the canvas lets go of the others' actions.
    var selectedActions: [Action] {
        project.actions.filter { editor.selectedActions.contains($0.id) && editor.selection.contains($0.targetLayerID) }
    }

    /// Picks actions, and their layers with them.
    func selectActions(_ ids: Set<UUID>) {
        editor.selectedActions = ids
        let targets = project.actions.filter { ids.contains($0.id) }.map(\.targetLayerID)
        if !targets.isEmpty { editor.selection = Set(targets) }
    }

    func deselectActions() { editor.selectedActions = [] }

    /// Delete, Duplicate and Copy act on actions after a click in the
    /// timeline, which only exists in Animate.
    var timelineHasFocus: Bool { editor.mode == .animate && editor.focus == .timeline }

    // MARK: Editing actions

    /// What an action picks up from when it has no initial value: its layer
    /// at the action's start, with the earlier actions on its channel.
    func inheritedState(for action: Action) -> LayerState? {
        guard let layer = project.layer(withID: action.targetLayerID) else { return nil }
        // Only this layer's actions matter, and the canvas asks on every redraw.
        return ActionTracks(project.actions.filter { $0.targetLayerID == layer.id }).inheritedState(for: action, of: layer)
    }

    /// Changes every selected action the same way, as one undo step.
    func editActions(_ name: String, _ change: (inout Action) -> Void) {
        let edited = selectedActions.map { action -> Action in
            var a = action
            change(&a)
            return a
        }
        guard !edited.isEmpty else { return }
        perform(.batch([.updateActions(edited)], name: name))
    }

    /// Swaps every selected action's From and To, so it plays backwards, as
    /// one undo step. An empty From is filled in with what it inherits.
    func swapActionEnds() {
        editActions("Swap From and To") { a in
            guard let state = inheritedState(for: a), let swapped = ActionGeometry.swappingEnds(a, from: state) else { return }
            a = swapped
        }
    }

    /// The same, as one step of a drag or a slider, between `begin` and `end`.
    func updateActions(_ change: (inout Action) -> Void) {
        let edited = selectedActions.map { action -> Action in
            var a = action
            change(&a)
            return a
        }
        guard !edited.isEmpty else { return }
        update(.updateActions(edited))
    }

    /// The one action the canvas edits: a single selected action, in
    /// Animate, whose layer is the only one selected.
    var canvasAction: Action? {
        let actions = selectedActions
        guard editor.mode == .animate, actions.count == 1, let action = actions.first,
              selection == [action.targetLayerID] else { return nil }
        return action
    }

    func deleteSelectedActions() {
        let ids = Set(selectedActions.map(\.id))
        guard !ids.isEmpty else { return }
        // A sound or video goes with its last Play bar.
        if perform(MediaPlays.deleting(ids, in: project)) {
            editor.selectedActions = []
            editor.selection = editor.selection.filter { project.layer(withID: $0) != nil }
        }
    }

    /// Copies straight after the originals, selected.
    func duplicateSelectedActions() {
        let originals = selectedActions
        guard !originals.isEmpty else { return }
        // Each copy on the row just under its original, later by the
        // selection's length.
        let made = ActionEditing.duplicates(of: originals, rate: frameRate)
        let (copies, moved) = ActionEditing.placingBelow(made, originals: originals, in: project)
        // A scene duplicated whole becomes a scene of its own; copies of part
        // of one join it (`duplicates` keeps their order).
        let scenes = Scenes.copying(zip(originals, made).map { ($0.id, $1.id, nil) },
                                    whole: Scenes.whole(Set(originals.map(\.id)), in: project.scenes), in: project.scenes)
        if perform(.batch([.updateActions(moved), .insertActions(copies)] + sceneChange(scenes),
                          name: copies.count == 1 ? "Duplicate Action" : "Duplicate Actions")) {
            selectActions(Set(copies.map(\.id)))
        }
    }

    // MARK: Scenes

    /// A command setting the scenes to `scenes`, or none when they are as they are.
    private func sceneChange(_ scenes: [TimelineScene]) -> [EditorCommand] {
        scenes == project.scenes ? [] : [.setScenes(scenes)]
    }

    /// Gathers the selected actions into a new timeline scene, taking them
    /// out of any they were in, and opens it.
    func groupSelectedActionsIntoScene() {
        guard let made = Scenes.grouping(Set(selectedActions.map(\.id)), in: project) else { return NSSound.beep() }
        if perform(.batch([.setScenes(made.scenes)], name: "Group into Scene")) {
            editor.foldedScenes.remove(made.made.id)
        }
    }

    /// The one scene every selected action is in, if they are all in one.
    var selectedScene: TimelineScene? {
        let scenes = Set(selectedActions.compactMap { project.scene(containing: $0.id)?.id })
        guard scenes.count == 1, let id = scenes.first, selectedActions.allSatisfy({ project.scene(containing: $0.id) != nil })
        else { return nil }
        return project.scenes.first { $0.id == id }
    }

    var selectionHasScenes: Bool { selectedActions.contains { project.scene(containing: $0.id) != nil } }

    /// Undoes the scenes the selected actions are in; the actions stay.
    func ungroupSelectedScenes() {
        let scenes = Scenes.ungrouping(Set(selectedActions.map(\.id)), in: project)
        guard scenes != project.scenes else { return }
        perform(.batch([.setScenes(scenes)], name: "Ungroup Scene"))
    }

    func renameScene(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = project.scenes.firstIndex(where: { $0.id == id }), project.scenes[i].name != trimmed else { return }
        var scenes = project.scenes
        scenes[i].name = trimmed
        perform(.batch([.setScenes(scenes)], name: "Rename Scene"))
    }

    /// Moves the selected actions by whole frames.
    func nudgeActions(frames: Int) {
        let moved = ActionEditing.moved(selectedActions, by: Double(frames) * frameRate.frameDuration, rate: frameRate)
        guard !moved.isEmpty else { return }
        perform(.batch([.updateActions(moved)], name: moved.count == 1 ? "Move Action" : "Move Actions"))
    }

    /// Switches actions on or off together: the one clicked, or the whole
    /// selection when the clicked one is part of it.
    func toggleEnabled(_ action: Action) {
        let group = editor.selectedActions.contains(action.id) ? selectedActions : [action]
        let on = !action.isEnabled
        let edited = group.map { a -> Action in
            var copy = a
            copy.isEnabled = on
            return copy
        }
        perform(.batch([.updateActions(edited)], name: on ? "Turn On Action" : "Turn Off Action"))
    }

    /// Spaces the selected actions' starts `gap` seconds apart, in the order
    /// their rows run.
    func staggerSelectedActions(gap: Double) {
        let ordered = TimelineRow.order(of: selectedActions, in: project)
        guard ordered.count > 1 else { return NSSound.beep() }
        perform(.batch([.updateActions(ActionEditing.staggered(ordered, gap: gap, rate: frameRate))], name: "Stagger"))
    }

    static let actionPasteboardType = NSPasteboard.PasteboardType("com.nidhin.twine.actions")
    static let easingPasteboardType = NSPasteboard.PasteboardType("com.nidhin.twine.easing")

    /// Actions whose easing can be copied from or pasted onto: not instant,
    /// and not a Play, which runs at its clip's speed.
    private var easedSelection: [Action] {
        selectedActions.filter { !$0.isInstant && $0.spec.kind != .play }
    }

    var canCopyEasing: Bool { !easedSelection.isEmpty }
    var canPasteEasing: Bool {
        !easedSelection.isEmpty && NSPasteboard.general.data(forType: Self.easingPasteboardType) != nil
    }

    static let stylePasteboardType = NSPasteboard.PasteboardType("com.nidhin.twine.style")

    /// Whether a selected layer has a style to copy (a sound has none).
    var canCopyStyle: Bool { selectedLayers.contains(where: LayerStyle.takes) }

    /// Whether a style is copied and a selected layer can take it, in Design:
    /// a style is the design, which Animate leaves alone.
    var canPasteStyle: Bool {
        editor.mode == .design && NSPasteboard.general.data(forType: Self.stylePasteboardType) != nil
            && selectedLayers.contains { LayerStyle.takes($0) && !isLocked($0.id) }
    }

    /// Copies `layer`'s style (Copy Style, ⌥⌘C), or the first selected
    /// layer's, from the top of the layers panel: its opacity, blend mode,
    /// effects, fills and strokes, and a text's type (see `LayerStyle`).
    func copyStyle(of layer: Layer? = nil) {
        let source = layer ?? topmost(selectedLayers).last(where: LayerStyle.takes)
        guard let source, LayerStyle.takes(source), let data = try? JSONEncoder().encode(LayerStyle(of: source)) else {
            return NSSound.beep()
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(data, forType: Self.stylePasteboardType)
    }

    /// Paints the copied style onto every selected layer that can take it
    /// (Paste Style, ⌥⌘V), in Design, as one undo step.
    func pasteStyle() {
        guard editor.mode == .design, let data = NSPasteboard.general.data(forType: Self.stylePasteboardType),
              let style = try? JSONDecoder().decode(LayerStyle.self, from: FileSafety.numbersHeld(data)) else { return NSSound.beep() }
        let media = Set(project.media.map(\.id))
        let targets = selectedLayers.filter { LayerStyle.takes($0) && !isLocked($0.id) }
        // Held in range as a pasted layer is: the clipboard is anyone's.
        let painted = FileSafety.held(targets.map { style.applied(to: $0, media: media) })
        guard !painted.isEmpty else { return NSSound.beep() }
        perform(.batch([.updateLayers(painted)], name: "Paste Style"))
    }

    /// Copies the easing of the first selected action, down the timeline.
    func copyEasing() {
        guard let first = TimelineRow.order(of: easedSelection, in: project).first,
              let data = try? JSONEncoder().encode(first.easing) else { return NSSound.beep() }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(data, forType: Self.easingPasteboardType)
    }

    /// Gives every selected action the copied easing, as one undo step.
    func pasteEasing() {
        guard let data = NSPasteboard.general.data(forType: Self.easingPasteboardType),
              let easing = try? JSONDecoder().decode(Easing.self, from: data), !easedSelection.isEmpty else { return NSSound.beep() }
        editActions("Paste Easing") { a in
            if !a.isInstant && a.spec.kind != .play { a.easing = easing }
        }
    }

    /// Copies the selected actions, with where each one's layer stood as it
    /// began, so a paste onto another layer makes the same motion.
    func copySelectedActions() {
        let actions = selectedActions
        let tracks = ActionTracks(project.actions)
        var origins: [UUID: ActionOrigin] = [:]
        for action in actions {
            guard let layer = project.layer(withID: action.targetLayerID) else { continue }
            origins[action.id] = ActionOrigin(tracks.inheritedState(for: action, of: layer))
        }
        guard !actions.isEmpty,
              let data = try? JSONEncoder().encode(ActionClipboard(
                  actions: actions, origins: origins, scenes: Scenes.whole(Set(actions.map(\.id)), in: project.scenes)))
        else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(data, forType: Self.actionPasteboardType)
    }

    func cutSelectedActions() {
        copySelectedActions()
        deleteSelectedActions()
    }

    /// Whether the pasteboard holds actions.
    var canPasteActions: Bool { NSPasteboard.general.data(forType: Self.actionPasteboardType) != nil }

    /// How many actions the pasteboard holds.
    var copiedActionCount: Int {
        guard let data = NSPasteboard.general.data(forType: Self.actionPasteboardType),
              let clipboard = ActionClipboard.read(data) else { return 0 }
        return clipboard.actions.count
    }

    /// Pastes with the earliest at the playhead, onto `layers` (the selected
    /// ones unless given), or back onto the layers they came from when none
    /// are; on another layer each makes the same motion from where that
    /// layer stands. A whole scene pasted onto other layers keeps its times
    /// and becomes a scene of its own on each (the user's choice, 1 October
    /// 2026). Each lands just below its layer's last row, and the new bars
    /// are selected.
    func pasteActions(onto layers: [Layer]? = nil) {
        guard let data = NSPasteboard.general.data(forType: Self.actionPasteboardType),
              let clipboard = ActionClipboard.read(data) else { return }
        let targets = layers ?? selectedLayers
        let whole = clipboard.scenes ?? []
        let sources = Set(clipboard.actions.map(\.targetLayerID))
        let keepsTimes = !whole.isEmpty && !targets.isEmpty && !targets.contains { sources.contains($0.id) }
        let at = keepsTimes ? clipboard.actions.map(\.start).min() ?? editor.time : editor.time
        let pairs = ActionEditing.pastedPairs(clipboard.actions, onto: targets, at: at, in: project,
                                              rate: frameRate, origins: clipboard.origins ?? [:])
        let made = pairs.map(\.copy)
        guard !made.isEmpty else { return NSSound.beep() }
        let placed = ActionEditing.placingWithTheirLayers(made, in: project)
        let scenes = Scenes.copying(pairs.map { ($0.original, $0.copy.id, $0.copy.targetLayerID) }, whole: whole,
                                    in: project.scenes)
        if perform(.batch([.insertActions(placed.actions), .updateActions(placed.moved)] + sceneChange(scenes),
                          name: made.count == 1 ? "Paste Action" : "Paste Actions")) {
            selectActions(Set(placed.actions.map(\.id)))
            editor.focus = .timeline
            editor.reveal(placed.actions)
        }
    }

    // MARK: Scene length

    func setDuration(_ seconds: Double) {
        var composition = project.composition
        composition.duration = max(frameRate.snapped(seconds), frameRate.frameDuration)
        update(.setComposition(composition))
    }

    // MARK: Export

    /// Brings up the export panel over the window, with playback stopped.
    func openExport() {
        stop()
        editor.showExport = true
    }

    /// Puts the panel away. An export still running carries on, shown by
    /// the small progress card, which has its own cancel: closing the panel
    /// used to throw the export away, however far it had got.
    func closeExport() {
        editor.exportPlayer?.pause()
        editor.exports.forgetCompleted()
        editor.showExport = false
    }

    // MARK: Making layers

    /// A new text layer at `point`, selected. Dark on a light background,
    /// light on dark.
    @discardableResult
    /// An empty text layer at a composition point, inside `parentID` when
    /// given, for typing into.
    /// `parentWorld` is the frame as it shows, in Animate (see
    /// `Arrangement.placed(_:into:parentWorld:)`); nil places it in the
    /// frame as designed. `onLine` puts the point at the start of the first
    /// line, halfway up it, as a click with the Text tool does (the user's
    /// request, 12 December 2026: the click was the box's top-left), so the
    /// words and the caret begin where the click was.
    func addText(at point: Vec2, in parentID: UUID? = nil, parentWorld: Affine? = nil, width: Double? = nil,
                 onLine: Bool = false) -> UUID? {
        // Dark on a light ground, light on a dark one: the frame it goes in,
        // when that has a colour, or the composition's background.
        let background = project.composition.background
        var ground: RGBA? = background.isTransparent ? nil : background.color
        if let parentID, case .solid(let c)? = project.layer(withID: parentID)?.look?.fills.last?.paint { ground = c }
        let light = ground.map { ($0.r + $0.g + $0.b) / 3 > 0.5 } ?? true
        var made = LayerFactory.text(at: point, name: LayerFactory.nextName("Text", in: project), text: "",
                                     color: light ? LayerFactory.defaultStroke : .white)
        // A new text is one line, so half its height is half the line's.
        if onLine { made.transform.position.y -= made.size.height / 2 }
        // Dragged out with the Text tool: that wide, wrapping inside it.
        if let width, width >= 1 { made = made.resized(width: width) }
        let layer = parentWorld != nil ? Arrangement.placed(made, into: parentID, parentWorld: parentWorld)
                                       : Arrangement.placed(made, into: parentID, in: project)
        guard perform(.insertLayers([layer], parentID: parentID, index: nil)) else { return nil }
        select([layer.id])
        return layer.id
    }

    func makeShape(_ tool: Tool, from start: Vec2, to end: Vec2) -> Layer? {
        if tool == .frame {
            let box = Box(minX: min(start.x, end.x), minY: min(start.y, end.y),
                          maxX: max(start.x, end.x), maxY: max(start.y, end.y))
            return LayerFactory.frame(in: box, name: LayerFactory.nextName("Frame", in: project))
        }
        guard let kind = tool.shapeKind else { return nil }
        let name = LayerFactory.nextName(kind.title, in: project)
        if kind == .line { return LayerFactory.line(from: start, to: end, name: name) }
        let box = Box(minX: min(start.x, end.x), minY: min(start.y, end.y),
                      maxX: max(start.x, end.x), maxY: max(start.y, end.y))
        return LayerFactory.shape(kind, in: box, name: name)
    }

    /// Moving the layers a new frame lies around into it, worked out after
    /// `first` (the frame's own insertion, when it has not happened yet).
    /// Nil when it lies around nothing.
    func enclosing(_ frameID: UUID, after first: EditorCommand? = nil) -> EditorCommand? {
        var p = project
        if let first { try? first.apply(to: &p) }
        return Arrangement.adopt(Arrangement.enclosed(by: frameID, in: p), into: frameID, in: p)
    }

    /// Puts the selection in a new frame around it, as Figma's Frame
    /// Selection does.
    func frameSelection() {
        let ids = topmost(selectedLayers).map(\.id)
        guard !ids.isEmpty else { return NSSound.beep() }
        do {
            let (command, frameID) = try Arrangement.group(ids, in: project, name: LayerFactory.nextName("Frame", in: project),
                                                           asFrame: true)
            if perform(command) { editor.selection = [frameID] }
        } catch {
            NSSound.beep()
        }
    }

    // MARK: Arranging

    func deleteSelection() {
        // After a click in the timeline, Delete is for actions only; with
        // none selected it does nothing rather than reaching for the layer.
        if timelineHasFocus { return deleteSelectedActions() }
        deleteSelectedLayers()
    }

    /// Deletes the selected layers, wherever the last click was: what a
    /// layer's own right-click menu asks for.
    func deleteSelectedLayers() {
        let ids = selection
        guard !ids.isEmpty else { return }
        perform(.deleteLayers(Set(ids)))
        editor.selection = []
    }

    func duplicateSelection() {
        if timelineHasFocus, !selectedActions.isEmpty { return duplicateSelectedActions() }
        duplicateSelectedLayers()
    }

    /// Duplicates the selected layers, wherever the last click was.
    func duplicateSelectedLayers() {
        let layers = topmost(selectedLayers)
        guard !layers.isEmpty else { return }
        // Duplicates land just in front of their originals, nudged so they
        // can be seen, the way Figma and Flip do it. Duplicating the copies
        // just made, after moving them, repeats the move instead (26
        // November 2026, as Figma's does): a row of evenly spaced copies.
        var offset = Vec2(10, 10)
        if let last = lastDuplicate, last.copies == Set(layers.map(\.id)),
           let first = layers.first, let from = last.from[first.id] {
            let moved = first.transform.position - from
            if moved != .zero { offset = moved }
        }
        let (command, copies) = duplicates(of: layers, offset: offset)
        if perform(.batch([command], name: layers.count == 1 ? "Duplicate Layer" : "Duplicate Layers")) {
            editor.selection = Set(copies.map(\.id))
            // `duplicates` returns a copy for each layer, in order.
            if copies.count == layers.count {
                lastDuplicate = (Set(copies.map(\.id)),
                                 Dictionary(uniqueKeysWithValues: zip(copies.map(\.id), layers.map(\.transform.position))))
            }
        }
    }

    /// Copies of layers where they stand, for an Option-drag, made inside
    /// the continuous change the drag has begun and selected. The drag then
    /// moves them, so the whole thing undoes as one step.
    func duplicateForDrag(_ layers: [Layer]) -> [Layer] {
        let (command, copies) = duplicates(of: layers, offset: .zero)
        update(command)
        editor.selection = Set(copies.map(\.id))
        return copies.compactMap { project.layer(withID: $0.id) }
    }

    /// Copies of layers, each just in front of its original and moved by
    /// `offset`, with their animation (moved with them where it is absolute).
    private func duplicates(of layers: [Layer], offset: Vec2) -> (EditorCommand, [Layer]) {
        var placed: [(copy: Layer, parentID: UUID?, index: Int)] = []
        var map: [UUID: UUID] = [:]
        for layer in layers {
            guard let location = project.location(of: layer.id) else { continue }
            var copy = layer.duplicated(recordingIDs: &map).translated(by: offset)
            copy.name = layer.name
            placed.append((copy, location.parentID, location.index))
        }
        let copies = placed.map(\.copy)
        var commands: [EditorCommand] = zip(copies, placed).map { copy, p in
            .insertLayers([copy], parentID: p.parentID, index: p.index + 1)
        }
        let pairs = project.actionCopyPairs(for: map)
        let actions = pairs.map { $0.copy.remapped(point: { $0 + offset }, vector: { $0 }) }
        if !actions.isEmpty { commands.append(.insertActions(actions)) }
        commands += sceneChange(Scenes.copying(pairs.map { ($0.original, $0.copy.id, nil) },
                                               whole: Scenes.whole(Set(pairs.map(\.original)), in: project.scenes),
                                               in: project.scenes))
        return (.batch(commands, name: "Duplicate"), copies)
    }

    func groupSelection() {
        let ids = topmost(selectedLayers).map(\.id)
        guard !ids.isEmpty else { return }
        do {
            let (command, groupID) = try Arrangement.group(ids, in: project,
                                                           name: LayerFactory.nextName("Group", in: project))
            if perform(command) { editor.selection = [groupID] }
        } catch {
            NSSound.beep()
        }
    }

    /// Figma's Use as Mask: one layer becomes a mask where it is; several
    /// go into a Mask group, the one at the back the mask, which is then
    /// selected. Refusals say why.
    func useSelectionAsMask() {
        let ids = topmost(selectedLayers).map(\.id)
        guard !ids.isEmpty else { return }
        do {
            let back = Masking.mask(of: ids, in: project)
            guard perform(try Masking.useAsMask(ids, in: project)) else { return }
            if ids.count > 1, let back, let group = project.location(of: back)?.parentID { editor.selection = [group] }
        } catch Masking.Refusal.cannotMask {
            editor.showNotice("A group can't be a mask. Put a shape, text, picture or video at the back.")
        } catch Masking.Refusal.apart {
            editor.showNotice("Layers in different groups can't be masked together.")
        } catch {
            NSSound.beep()
        }
    }

    /// The layer stops being a mask; its group stays.
    func removeMask(_ id: UUID) {
        guard let command = try? Masking.removeMask(id, in: project) else { return NSSound.beep() }
        perform(command)
    }

    /// Whether a layer can be a guide, or is one: not a mask, nor a
    /// template's slot, which what they belong to would miss.
    func canBeGuide(_ layer: Layer) -> Bool {
        layer.isGuide || (!layer.isMask && !project.templateSlotIDs.contains(layer.id))
    }

    /// The selection becomes guides, or stops being any when all of it is.
    func toggleGuideSelection() {
        let layers = selectedLayers.filter(canBeGuide)
        guard !layers.isEmpty else { return NSSound.beep() }
        perform(.setGuide(Set(layers.map(\.id)), !layers.allSatisfy(\.isGuide)))
    }

    func ungroupSelection() {
        let groups = selectedLayers.filter(\.isGroup)
        guard !groups.isEmpty else { return NSSound.beep() }
        var commands: [EditorCommand] = []
        var freed: [UUID] = []
        // One at a time against the project as each ungroup leaves it, so two
        // selected groups do not work from stale positions.
        var working = project
        for group in groups {
            guard let (command, children) = try? Arrangement.ungroup(group.id, in: working) else { continue }
            try? command.apply(to: &working)
            commands.append(command)
            freed += children
        }
        if perform(.batch(commands, name: "Ungroup")) { editor.selection = Set(freed) }
    }

    func restack(_ direction: Arrangement.Direction) {
        let ids = selection
        guard let command = Arrangement.restack(ids, direction, in: project) else { return NSSound.beep() }
        perform(command)
    }

    /// Nudges the selection's design position by `delta` in composition
    /// space.
    func nudge(by delta: Vec2) {
        let scene = self.scene
        let moved = topmost(selectedLayers).filter { !isLocked($0.id) }.map { layer in
            layer.translated(by: parentDelta(delta, for: layer.id, in: scene))
        }
        guard !moved.isEmpty else { return }
        perform(layerUpdate(moved))
    }

    // MARK: Aligning

    /// What aligning and distributing act on: the selected layers not
    /// inside another selected one, and not locked. Design only: in Animate
    /// the canvas shows a moment, not the layout.
    private var arrangeable: [Layer] {
        guard editor.mode == .design else { return [] }
        let picked = editor.selection
        guard !picked.isEmpty else { return [] }
        // One walk, rather than the selection, its groups and their locks
        // each searched for: the inspector asks on every redraw.
        var out: [Layer] = []
        func walk(_ list: [Layer], locked: Bool) {
            for i in list.indices {
                let lockedHere = locked || list[i].isLocked
                if picked.contains(list[i].id) {
                    // What it holds moves with it.
                    if !lockedHere { out.append(list[i]) }
                } else if list[i].isGroup {
                    walk(list[i].children, locked: lockedHere)
                }
            }
        }
        walk(project.layers, locked: false)
        return out
    }

    var canAlign: Bool { !arrangeable.isEmpty }
    var canDistribute: Bool { arrangeable.count >= 3 }

    /// Lines the selected layers up on one edge or centre: one layer with
    /// the composition, several with the box around them all.
    func align(_ edge: Alignment.Edge) {
        let boxes = arrangeableBoxes()
        guard let first = boxes.values.first else { return }
        let reference = boxes.count == 1 ? Box(origin: .zero, size: project.composition.size)
                                         : boxes.values.reduce(first) { $0.union($1) }
        move(by: Alignment.align(boxes, edge, to: reference), name: edge.title)
    }

    /// Spaces three or more selected layers evenly, keeping the outer two.
    func distribute(_ axis: Snapping.Axis) {
        move(by: Alignment.distribute(arrangeableBoxes(), along: axis),
             name: axis == .x ? "Distribute Horizontally" : "Distribute Vertically")
    }

    private func arrangeableBoxes() -> [UUID: Box] {
        let scene = self.scene
        var boxes: [UUID: Box] = [:]
        for layer in arrangeable { boxes[layer.id] = scene.bounds(of: layer.id) }
        return boxes
    }

    /// Moves layers by composition-space amounts, as one undo step.
    private func move(by moves: [UUID: Vec2], name: String) {
        let scene = self.scene
        let moved = arrangeable.compactMap { layer -> Layer? in
            guard let d = moves[layer.id], abs(d.x) > 1e-9 || abs(d.y) > 1e-9 else { return nil }
            return layer.translated(by: parentDelta(d, for: layer.id, in: scene))
        }
        guard !moved.isEmpty else { return }
        perform(.batch([layerUpdate(moved)], name: name))
    }

    /// A composition-space movement expressed in a layer's parent's space,
    /// which is what its position is measured in.
    func parentDelta(_ delta: Vec2, for id: UUID, in scene: ResolvedScene) -> Vec2 {
        guard let parent = project.location(of: id)?.parentID,
              let inverse = scene.worldTransform(of: parent)?.inverted else { return delta }
        return inverse.applyToVector(delta)
    }

    /// Of a set of layers, the ones not inside another one of the set.
    func topmost(_ layers: [Layer]) -> [Layer] {
        guard layers.count > 1 else { return layers }
        let ids = Set(layers.map(\.id))
        // Every parent found once, rather than each layer's groups searched for.
        let parents = project.parents
        return layers.filter { layer in
            var parent = parents[layer.id]
            while let p = parent {
                if ids.contains(p) { return false }
                parent = parents[p]
            }
            return true
        }
    }

    // MARK: Clipboard

    static let pasteboardType = NSPasteboard.PasteboardType("com.nidhin.twine.layers")

    /// What goes on the pasteboard: the layers and the actions on them and
    /// on everything inside them.
    private struct LayerClipboard: Codable {
        var layers: [Layer]
        var actions: [Action]
        /// The scenes the layers' actions make whole; nil in older copies.
        var scenes: [TimelineScene]?
        /// The pictures, videos and sounds the layers use, and where each
        /// one's file was when copied, so a paste into another project can
        /// bring them along; nil in older copies.
        var media: [MediaAsset]?
        var mediaFiles: [String: String]?

        /// A copy read from the clipboard, which any app can write to: its
        /// numbers, times and type sizes held in range, as a project file's are.
        static func read(_ data: Data) -> LayerClipboard? {
            guard var clipboard = try? JSONDecoder().decode(LayerClipboard.self, from: FileSafety.numbersHeld(data)) else { return nil }
            clipboard.layers = FileSafety.held(clipboard.layers)
            clipboard.actions = FileSafety.held(clipboard.actions)
            return clipboard
        }
    }

    /// `board` is the clipboard, or the test kit's own.
    func copySelection(to board: NSPasteboard = .general) {
        if timelineHasFocus, !selectedActions.isEmpty { return copySelectedActions() }
        let selected = topmost(selectedLayers)
        // Copied as they would stand at the top level, which is where a
        // paste puts them. A layer in a group or frame counts its place
        // from its parent, so copied as it was it pasted somewhere else,
        // without the parent's turn or scale, its Move actions off too.
        var source = project
        let nested = selected.map(\.id).filter { project.location(of: $0)?.parentID != nil }
        if !nested.isEmpty,
           (try? Arrangement.move(nested, to: nil, index: nil, in: project).apply(to: &source)) == nil {
            source = project
        }
        let layers = selected.compactMap { source.layer(withID: $0.id) }
        let within = layers.flatMap { [$0] + Project(layers: [$0]).allLayers }
        let ids = Set(within.map(\.id))
        let actions = source.actions.filter { ids.contains($0.targetLayerID) }
        let used = Set(within.flatMap(\.mediaIDs))
        let media = project.media.filter { used.contains($0.id) }
        var files: [String: String] = [:]
        for asset in media { files[asset.id.uuidString] = document?.mediaURL(for: asset.id)?.path }
        let clipboard = LayerClipboard(layers: layers, actions: actions,
                                       scenes: Scenes.whole(Set(actions.map(\.id)), in: source.scenes),
                                       media: media.isEmpty ? nil : media, mediaFiles: files.isEmpty ? nil : files)
        guard !layers.isEmpty, let data = try? JSONEncoder().encode(clipboard) else { return }
        board.clearContents()
        board.setData(data, forType: Self.pasteboardType)
    }

    /// Cut is Copy and Delete of the same things: after a click in the
    /// timeline that is the selected actions, and nothing when none is
    /// (it used to copy the layers and then delete nothing).
    func cutSelection() {
        if timelineHasFocus { return selectedActions.isEmpty ? NSSound.beep() : cutSelectedActions() }
        copySelection()
        deleteSelection()
    }

    /// Copies the selected layers, wherever the last click was: what a
    /// layer's own right-click menu asks for.
    func copySelectedLayers() {
        let focus = editor.focus
        editor.focus = .canvas
        copySelection()
        editor.focus = focus
    }

    /// The clipboard's change count when it was last checked for a copy
    /// from Figma, and whether it held one: menus ask often, and a large
    /// copy is megabytes of HTML.
    private static var figmaCheck: (changeCount: Int, isCopy: Bool)?

    /// Whether `board` holds Figma's own copy.
    static func holdsFigmaCopy(_ board: NSPasteboard) -> Bool {
        if let check = figmaCheck, board == NSPasteboard.general, check.changeCount == board.changeCount { return check.isCopy }
        let isCopy = board.types?.contains(.html) == true && board.string(forType: .html).map(FigmaClipboard.isCopy) == true
        if board == NSPasteboard.general { figmaCheck = (board.changeCount, isCopy) }
        return isCopy
    }

    var canPaste: Bool {
        let board = NSPasteboard.general
        if board.data(forType: Self.pasteboardType) != nil || board.data(forType: Self.actionPasteboardType) != nil
            || board.string(forType: .string).map(FigmaImport.isPayload) == true || Self.holdsFigmaCopy(board) { return true }
        // Copied files are pasted only when they can be imported (their icons are not).
        if let files = MediaImport.copiedFiles(on: board) { return !files.isEmpty }
        return board.canReadItem(withDataConformingToTypes: [UTType.image.identifier])
    }

    /// Pastes in place: beside the selection, just in front of it in its
    /// group or frame, when it is all in one (26 November 2026; a copy made
    /// inside a frame used to land outside it), else in front of everything
    /// at the top level. Every pasted
    /// layer is a new layer with new ids, however many times it is pasted.
    /// Files copied in the Finder are imported, and a copied picture comes in
    /// as an imported one does. `board` is the clipboard, or the test kit's own.
    func paste(from board: NSPasteboard = .general) {
        // A copy from the Twine plugin in Figma, or Figma's own copy.
        if let text = board.string(forType: .string), FigmaImport.isPayload(text) { return pasteFromFigma(text) }
        if Self.holdsFigmaCopy(board), let html = board.string(forType: .html) { return pasteFigmaCopy(html) }
        // Copying clears the pasteboard, so it holds layers or actions, never both.
        if board.data(forType: Self.actionPasteboardType) != nil { return pasteActions() }
        if let data = board.data(forType: Self.pasteboardType) {
            guard let clipboard = LayerClipboard.read(data) else { return }
            return pasteLayers(clipboard)
        }
        if let files = MediaImport.copiedFiles(on: board) {
            return files.isEmpty ? NSSound.beep() : importMedia(files)
        }
        switch MediaImport.copiedPicture(on: board) {
        case .picture(let data, let ext): pastePicture(data, ext: ext)
        case .tooLarge: editor.showNotice("The copied image is too large to paste.")
        case nil: break
        }
    }

    /// A copied picture, written to a file of its own for a moment and
    /// imported from there, so it is stored, and found again by its bytes,
    /// exactly as a picture file is.
    private func pastePicture(_ data: Data, ext: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Twine Paste \(UUID().uuidString)")
        let file = folder.appendingPathComponent("Pasted Image").appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file)
        } catch { return NSSound.beep() }
        Task { @MainActor in
            await importFiles([file], at: nil, label: "pasted image", undoName: "Paste Image")
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Pasted layers, with the files they use when this project has not got
    /// them (a copy from another project): each is copied into the project
    /// first, as an import's is, so its picture is not left grey. A file
    /// that is gone is said to be.
    private func pasteLayers(_ clipboard: LayerClipboard) {
        let have = Set(project.media.map(\.id))
        let missing = (clipboard.media ?? []).filter { !have.contains($0.id) }
        guard !missing.isEmpty, let document else { return pasteLayers(clipboard, adding: []) }
        Task { @MainActor in
            var added: [MediaAsset] = []
            var lost: [String] = []
            for asset in missing {
                let file = clipboard.mediaFiles?[asset.id.uuidString].map { URL(fileURLWithPath: $0) }
                if let file, FileManager.default.fileExists(atPath: file.path),
                   (try? await document.stage(file, as: asset.fileName)) != nil {
                    added.append(asset)
                } else {
                    lost.append(asset.originalName)
                }
            }
            guard !isClosed else { return }
            pasteLayers(clipboard, adding: added)
            if !lost.isEmpty { editor.showNotice("Couldn't bring \(lost.joined(separator: ", ")) along.") }
        }
    }

    private func pasteLayers(_ clipboard: LayerClipboard, adding media: [MediaAsset]) {
        var map: [UUID: UUID] = [:]
        let copies = clipboard.layers.map { $0.duplicated(recordingIDs: &map) }
        let pairs = Project(actions: clipboard.actions).actionCopyPairs(for: map)
        let actions = pairs.map(\.copy)
        let scenes = Scenes.copying(pairs.map { ($0.original, $0.copy.id, nil) }, whole: clipboard.scenes ?? [],
                                    in: project.scenes)
        // Where the selection is, if it is all in one place.
        var parentID: UUID?
        var index: Int?
        let places = selectedLayers.compactMap { project.location(of: $0.id) }
        if let first = places.first, places.allSatisfy({ $0.parentID == first.parentID }), first.parentID != nil {
            parentID = first.parentID
            index = (places.map(\.index).max() ?? 0) + 1
        }
        // Copied layers stand as they would at the top level, so they go
        // in there and are then moved into the group or frame as a drag in
        // the layers panel moves them: they stay where they are drawn, and
        // their actions follow.
        var commands: [EditorCommand] = media.map { .addMedia($0) }
            + [.insertLayers(copies, parentID: nil, index: nil), .insertActions(actions)] + sceneChange(scenes)
        if let parentID {
            var staged = project
            if (try? EditorCommand.batch(commands, name: "Paste").apply(to: &staged)) != nil {
                commands.append(Arrangement.move(copies.map(\.id), to: parentID, index: index, in: staged))
            }
        }
        if perform(.batch(commands, name: copies.count == 1 ? "Paste Layer" : "Paste Layers")) {
            editor.selection = Set(copies.map(\.id))
        }
    }
}

extension Tool {
    var shapeKind: LayerFactory.ShapeKind? {
        switch self {
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .line: return .line
        case .polygon: return .polygon
        case .star: return .star
        default: return nil
        }
    }
}
