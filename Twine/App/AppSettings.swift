import AppKit
import Observation
import MotionModel
import Theme

/// What the user has chosen on the Settings page, kept in defaults for every
/// tab and every launch. Settings is on the home screen; projects open in
/// other tabs are not told when one changes, as an editor reads them as it
/// works. The projects folder is `Creations`'s own.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    /// What File > New and New Project start with.
    var newProject: Composition {
        didSet { save(newProject, as: Keys.newProject) }
    }
    /// How far an arrow key moves the selection on the canvas, and with Shift.
    var nudge: Double { didSet { defaults.set(nudge, forKey: Keys.nudge) } }
    var shiftNudge: Double { didSet { defaults.set(shiftNudge, forKey: Keys.shiftNudge) } }
    /// The easing and length a new action takes. Presets keep their own.
    var actionEasing: EasingPreset {
        didSet { defaults.set(actionEasing.rawValue, forKey: Keys.actionEasing) }
    }
    var actionDuration: Double { didSet { defaults.set(actionDuration, forKey: Keys.actionDuration) } }
    /// Whether times read as frame numbers rather than seconds; the
    /// timeline's menu changes it too.
    var showsFrames: Bool { didSet { defaults.set(showsFrames, forKey: Keys.showsFrames) } }
    /// Whether playing in the editor and the export preview is heard.
    var playsSound: Bool { didSet { defaults.set(playsSound, forKey: Keys.playsSound) } }
    /// Where exports go without asking; nil asks each time.
    var exportFolder: URL? {
        didSet { defaults.set(exportFolder?.standardizedFileURL.path, forKey: Keys.exportFolder) }
    }
    /// Light or dark, or whichever the Mac is in (11 December 2026, with the
    /// re-DS design system, which has both). Applied to the whole app at
    /// once, every open tab included.
    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearance()
        }
    }

    enum Appearance: String, CaseIterable {
        case system, light, dark

        var title: String {
            switch self {
            case .system: "Match the Mac"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        /// Nil follows the Mac, and changes with it.
        var nsAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Whether panels and the canvas's surround take Flip's grain, or are
    /// flat. Kept by the theme, which draws it (`GrainSetting`).
    var showsGrain: Bool {
        get { GrainSetting.shared.isOn }
        set { GrainSetting.shared.isOn = newValue }
    }
    /// Whether the canvas draws motion blur. Off, layers are sharp as you
    /// edit and play, which is lighter in heavy projects; exports, the
    /// export preview and thumbnails keep their blur either way.
    var showsMotionBlur: Bool { didSet { defaults.set(showsMotionBlur, forKey: Keys.showsMotionBlur) } }
    /// Whether a finished export is shown in the Finder.
    var revealsExports: Bool { didSet { defaults.set(revealsExports, forKey: Keys.revealsExports) } }
    /// Whether an export that finishes or fails sends a macOS notification
    /// (`ExportNotice`).
    var notifiesExports: Bool { didSet { defaults.set(notifiesExports, forKey: Keys.notifiesExports) } }
    /// How many days a project stays in Twine's Trash before it is deleted
    /// for good; 0 keeps it until the Trash is emptied (`Library.purgeTrash`).
    var trashDays: Int { didSet { defaults.set(trashDays, forKey: Keys.trashDays) } }
    /// Whether AI apps (Claude and others speaking MCP) may read and change
    /// the open project, through `AgentService`'s private socket.
    var allowsAgents: Bool {
        didSet {
            defaults.set(allowsAgents, forKey: Keys.allowsAgents)
            AgentService.shared.update()
        }
    }

    /// The values a fresh install starts from, which a project made before
    /// Settings existed had too.
    static let standardNudge = 1.0
    static let standardShiftNudge = 10.0
    /// As long as the Finder's own Trash keeps things when set to empty
    /// itself.
    static let standardTrashDays = 30
    /// The choices Settings offers, 0 being Forever.
    static let trashDayChoices = [7, 14, 30, 60, 90, 0]

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let newProject = "newProject"
        static let nudge = "nudge"
        static let shiftNudge = "shiftNudge"
        static let actionEasing = "actionEasing"
        static let actionDuration = "actionDuration"
        static let showsFrames = "showsFrames"
        static let playsSound = "playsSound"
        static let exportFolder = "exportFolder"
        static let revealsExports = "revealsExports"
        static let notifiesExports = "notifiesExports"
        static let allowsAgents = "allowsAgents"
        static let showsMotionBlur = "showsMotionBlur"
        static let trashDays = "trashDays"
        static let appearance = "appearance"
    }

    private init() {
        let d = UserDefaults.standard
        newProject = d.data(forKey: Keys.newProject).flatMap { try? JSONDecoder().decode(Composition.self, from: $0) }
            ?? Composition()
        nudge = d.object(forKey: Keys.nudge) as? Double ?? Self.standardNudge
        shiftNudge = d.object(forKey: Keys.shiftNudge) as? Double ?? Self.standardShiftNudge
        actionEasing = d.string(forKey: Keys.actionEasing).flatMap(EasingPreset.init(rawValue:)) ?? .smooth
        actionDuration = d.object(forKey: Keys.actionDuration) as? Double ?? 0.5
        showsFrames = d.bool(forKey: Keys.showsFrames)
        playsSound = d.object(forKey: Keys.playsSound) as? Bool ?? true
        exportFolder = d.string(forKey: Keys.exportFolder).map { URL(fileURLWithPath: $0, isDirectory: true) }
        revealsExports = d.bool(forKey: Keys.revealsExports)
        notifiesExports = d.bool(forKey: Keys.notifiesExports)
        allowsAgents = d.object(forKey: Keys.allowsAgents) as? Bool ?? true
        showsMotionBlur = d.object(forKey: Keys.showsMotionBlur) as? Bool ?? true
        trashDays = d.object(forKey: Keys.trashDays) as? Int ?? Self.standardTrashDays
        appearance = d.string(forKey: Keys.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    /// The easing a new action takes, at the strength every preset is used at.
    var newActionEasing: Easing { .preset(actionEasing, intensity: Easing.standardIntensity) }

    private func save<T: Encodable>(_ value: T, as key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
