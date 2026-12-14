import Foundation
import MotionModel
import Observation
import Theme
import MotionEditing

/// The editor's own state for one window: what is shown and what is in hand.
/// None of this is saved in the project.
@MainActor
@Observable
final class EditorModel {
    /// Animate first: it is Twine's main mode, the one a project opens in
    /// and the left of the switch (the user's choice, 2 October 2026).
    enum Mode: String, CaseIterable {
        /// The timeline in place of the tools: making it move.
        case animate
        /// Tools on the bottom bar, no timeline: building the frame.
        case design

        var title: String {
            switch self {
            case .design: return "Design"
            case .animate: return "Animate"
            }
        }
    }

    var mode: Mode = .animate {
        didSet {
            if mode != oldValue {
                gradient = nil
                hidesGradient = false
            }
        }
    }
    var showLayers = true
    var showInspector = true
    var tool: Tool = .select {
        didSet {
            // Picking the Comment tool brings hidden comments back.
            if tool == .comment, oldValue != .comment { showsComments = true }
        }
    }
    /// Comments show on the canvas and the ruler; Shift-C hides them, in
    /// this window, until it is pressed again or the Comment tool is
    /// picked.
    var showsComments = true
    /// The comment whose card is open on the canvas.
    var openComment: UUID?
    /// The comment whose pin is under the pointer, shown in a card of its
    /// words while no card is open. Kept while the card shrinks back into
    /// the pin after the pointer leaves.
    var hoveredComment: UUID?
    /// Whether that card is grown (the pointer is on it) or shrinking back.
    var hoverGrown = false
    /// The open comment is shrinking back into its pin, after which it
    /// closes.
    var commentClosing = false
    /// A comment being written: placed with the Comment tool, with its card
    /// open, and added to the project once it has words.
    var commentDraft: Comment?
    /// The shape that the shape slot shows, which is the one used last.
    var lastShape: Tool = .rectangle
    var selection: Set<UUID> = [] {
        didSet {
            if let g = gradient, selection != [g.layerID] { gradient = nil }
            if selection != oldValue { hidesGradient = false }
        }
    }
    /// The gradient picked into, which paint and which stop, from the
    /// inspector's bar or the canvas: the canvas shows the selected layer's
    /// gradient's line whether or not one is picked. Let go when the
    /// selection or the mode changes.
    var gradient: GradientEdit?
    /// Escape on the canvas hides the gradient's line, until the selection
    /// or the mode changes.
    var hidesGradient = false
    /// The points picked while a layer's points are edited in Design, for
    /// the inspector's corner radius to change only those. Set by the
    /// canvas; nil while none are picked.
    var pickedPoints: PickedPoints?
    /// The layer under the pointer, on the canvas or in the layers panel,
    /// which both light up.
    var hoveredLayer: UUID?
    /// The keyboard shortcuts card is up (⌘/).
    var showShortcuts = false
    /// The ⌘K search card is up, with what it offers.
    var search: SearchSource?
    /// A short note over the canvas, such as fonts a paste could not find,
    /// or an import under way. A note goes by itself after a few seconds;
    /// work stays up until it is done, then shows it is for three.
    var notice: Notice?
    @ObservationIgnored private var noticeTimer: Timer?
    /// The work the notice follows, if any: its id, whether it has shown
    /// (it waits a moment, so quick work shows nothing), whether it was
    /// dismissed, and what it would show.
    @ObservationIgnored private var work: (id: UUID, shown: Bool, dismissed: Bool, notice: Notice)?

    func showNotice(_ text: String) {
        // A note says something went wrong or needs saying; work under way
        // gives way to it rather than writing over it.
        work = nil
        // Six seconds, or longer for more words: a Figma paste's four lines
        // went as fast as one.
        show(Notice(text: text, state: .note), for: max(6, Double(text.count) / 15))
    }

    /// The pointer resting on the notice holds it; leaving lets it go a
    /// moment later. Work under way is not timed, so has nothing to hold.
    func holdNotice(_ held: Bool) {
        guard let notice else { return }
        if case .working = notice.state { return }
        noticeTimer?.invalidate()
        if !held { show(notice, for: 2) }
    }

    /// Starts following some work with `text` and a loader, shown once it
    /// has gone on for `delay` seconds.
    func beginWork(_ text: String, after delay: Double) -> UUID {
        let id = UUID()
        work = (id, false, false, Notice(text: text, state: .working(nil)))
        if delay <= 0 { revealWork(id) } else {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.revealWork(id) }
            }
        }
        return id
    }

    /// What the work is doing now, and how far through it is (nil when
    /// that is not known).
    func updateWork(_ id: UUID, text: String? = nil, fraction: Double?) {
        guard var current = work, current.id == id else { return }
        current.notice = Notice(text: text ?? current.notice.text,
                                state: .working(fraction.map { min(max($0, 0), 1) }))
        work = current
        if current.shown, !current.dismissed { notice = current.notice }
    }

    /// Ends the work. With `done`, a notice that showed says so for three
    /// seconds; without, it goes (the work failed and said so itself).
    func finishWork(_ id: UUID, done: String?) {
        guard let current = work, current.id == id else { return }
        work = nil
        guard current.shown, !current.dismissed else { return }
        if let done { show(Notice(text: done, state: .done), for: 3) } else { notice = nil }
    }

    /// The notice's close button: work carries on without it.
    func dismissNotice() {
        work?.dismissed = true
        noticeTimer?.invalidate()
        notice = nil
    }

    private func revealWork(_ id: UUID) {
        guard var current = work, current.id == id, !current.shown else { return }
        current.shown = true
        work = current
        noticeTimer?.invalidate()
        notice = current.notice
    }

    private func show(_ new: Notice, for seconds: Double) {
        notice = new
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.notice = nil }
        }
    }
    /// The export panel covers the window.
    var showExport = false
    /// The export panel's preview player, while the panel is up, for Space.
    var exportPlayer: ExportPreviewPlayer?
    /// The layer whose name is being edited in the layers panel.
    var renaming: UUID?
    /// Set to a text layer to put the keyboard in its text box in the
    /// inspector, as the Text tool and a double-click on text do.
    var editingText: UUID?
    /// The playhead, in seconds.
    var time: Double = 0
    var isPlaying = false
    var loops = true
    /// Whether dragging, resizing and drawing snap to the composition and
    /// to other layers. Remembered for every window and every launch.
    var snaps: Bool = UserDefaults.standard.object(forKey: EditorModel.snapsKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(snaps, forKey: Self.snapsKey) }
    }
    private static let snapsKey = "snapping"
    /// Whether times read as frame numbers rather than seconds. Remembered,
    /// and set in Settings too.
    var showsFrames = AppSettings.shared.showsFrames {
        didSet { AppSettings.shared.showsFrames = showsFrames }
    }

    /// Where the last click landed, so Delete, Copy and Paste act on
    /// actions after a click in the timeline and on layers otherwise.
    var focus: Focus = .canvas
    /// Actions picked in the timeline. Their layers are selected with them.
    var selectedActions: Set<UUID> = [] {
        didSet {
            if selectedActions != oldValue {
                if case .action = gradient?.slot { gradient = nil }
                hidesGradient = false
            }
        }
    }
    /// Actions the timeline should scroll to, such as ones just added. The
    /// count changes with every request, so the same actions can be asked
    /// for twice and the timeline never has to clear it.
    var revealActions: (ids: Set<UUID>, request: Int) = ([], 0)

    /// Asks the timeline to bring `actions` into view, opening any folded
    /// layer they are on, so what was just added shows.
    func reveal(_ actions: [Action]) {
        foldedLayers.subtract(actions.map(\.targetLayerID))
        revealActions = (Set(actions.map(\.id)), revealActions.request + 1)
    }
    /// The timeline lists only the selected layers' actions.
    var timelineOnlySelected = false
    /// The timeline gathers the sound layers' rows at its foot, under
    /// everything that draws. Remembered for every window and every launch.
    var soundAtBottom: Bool = UserDefaults.standard.bool(forKey: EditorModel.soundAtBottomKey) {
        didSet { UserDefaults.standard.set(soundAtBottom, forKey: Self.soundAtBottomKey) }
    }
    private static let soundAtBottomKey = "timelineSoundAtBottom"
    /// Layers whose timeline rows are folded into one.
    var foldedLayers: Set<UUID> = []
    /// Groups and frames open in the layers panel. Kept here, not in the
    /// panel, which is taken out of the window while hidden and came back
    /// with every group shut.
    var expandedLayers: Set<UUID> = []
    /// Timeline scenes folded to their one row.
    var foldedScenes: Set<UUID> = []
    /// The timeline card's height, which its top edge drags. Remembered for
    /// every window and every launch.
    var timelineHeight: CGFloat = EditorModel.savedTimelineHeight

    static let timelineHeightRange: ClosedRange<CGFloat> = 160...640
    private static let timelineHeightKey = "timelineHeight"

    static var savedTimelineHeight: CGFloat {
        let saved = UserDefaults.standard.double(forKey: timelineHeightKey)
        return saved > 0 ? min(max(saved, timelineHeightRange.lowerBound), timelineHeightRange.upperBound) : 260
    }

    func saveTimelineHeight() {
        UserDefaults.standard.set(Double(timelineHeight), forKey: Self.timelineHeightKey)
    }

    enum Focus { case canvas, timeline }

    let viewport = TimelineViewport()
    let exports = ExportSession()
}

/// How the timeline maps time to points. Shared by the ruler and the tracks
/// so they cannot disagree.
@MainActor
@Observable
final class TimelineViewport {
    var pointsPerSecond: Double = 100
    var hasFitted = false

    /// How far 0s sits in from the left edge when scrolled all the way back,
    /// in points: room for the playhead's pill.
    static let lead: Double = 24

    /// The time at the left edge of the tracks. Never earlier than 0s less
    /// the lead, at any zoom, so 0s is a hard stop.
    var start: Double {
        get { max(origin, earliest) }
        set { origin = max(newValue, earliest) }
    }

    private var origin: Double = 0
    private var earliest: Double { -Self.lead / pointsPerSecond }

    func x(for time: Double) -> Double { (time - start) * pointsPerSecond }
    func time(at x: Double) -> Double { x / pointsPerSecond + start }

    /// How wide the tracks are, in points, set by the tracks as they are
    /// laid out. Not watched: nothing is drawn from it.
    @ObservationIgnored var visibleWidth: Double = 0

    /// Turns the page when `time` has left the tracks: on when it passes
    /// the right edge, back when it is before the left. For the playhead
    /// while playing, stepping and jumping (not while it is dragged), which
    /// used to run off the edge of a zoomed-in timeline and out of sight.
    func follow(_ time: Double) {
        guard visibleWidth > Self.lead * 2 else { return }
        let x = x(for: time)
        if x > visibleWidth {
            start = time - Self.lead / pointsPerSecond
        } else if x < 0 {
            start = time - (visibleWidth - Self.lead) / pointsPerSecond
        }
    }
}

enum Tool: String, CaseIterable {
    case select, frame, rectangle, ellipse, line, polygon, star, pen, text, comment

    var title: String {
        switch self {
        case .select: return "Select"
        case .frame: return "Frame"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .line: return "Line"
        case .polygon: return "Polygon"
        case .star: return "Star"
        case .pen: return "Pen"
        case .text: return "Text"
        case .comment: return "Comment"
        }
    }

    var icon: Icon {
        switch self {
        case .select: return .select
        case .frame: return .frame
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .line: return .line
        case .polygon: return .polygon
        case .star: return .star
        case .pen: return .pen
        case .text: return .text
        case .comment: return .comment
        }
    }

    /// The letter that picks the tool from the keyboard.
    var key: String {
        switch self {
        case .select: return "V"
        case .frame: return "F"
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .line: return "L"
        case .polygon: return "Y"
        case .star: return "S"
        case .pen: return "P"
        case .text: return "T"
        case .comment: return "C"
        }
    }

    static let shapes: [Tool] = [.rectangle, .ellipse, .line, .polygon, .star]
    var isShape: Bool { Self.shapes.contains(self) }
    /// Draws a box by dragging: a shape or a frame.
    var draws: Bool { isShape || self == .frame }

    /// The tool a letter picks, for the canvas's keyboard.
    static func forKey(_ key: String) -> Tool? {
        allCases.first { $0.key.lowercased() == key.lowercased() }
    }
}

/// What the notice over the canvas says, and whether it is a plain note,
/// work under way (with how far through, when known) or work just done.
struct Notice: Equatable {
    enum State: Equatable {
        case note
        case working(Double?)
        case done
    }

    var text: String
    var state: State
}

/// Which of a layer's paints a gradient being edited is.
enum PaintSlot: Equatable {
    case fill(Int)
    case stroke(Int)
    /// A Colour or Stroke action's end paint, or its starting value's, in
    /// Animate.
    case action(UUID, initial: Bool)
}

/// A gradient being edited: whose, which paint, and the stop picked.
struct GradientEdit: Equatable {
    var layerID: UUID
    var slot: PaintSlot
    var stop: Int? = nil
}

/// Points picked on one layer, as `EditorModel.pickedPoints` holds them.
struct PickedPoints: Equatable {
    let layerID: UUID
    let refs: Set<PointRef>
}
