import SwiftUI
import AppKit
import MotionModel
import Theme

/// Everything the app keeps outside a project, in the shelf's place. Each
/// kind of setting is a section under its name, its rows an icon, a name
/// and the control, parted by dashed lines. The sections stand in three
/// columns when the window has room and two when not, with hairlines
/// between them as the shortcuts card has: one down between columns, from
/// the title's line to the foot's, and one across between sections, the
/// whole width of its column, so the lines meet. At the foot is the
/// version, which is read rather than set. Every change is kept at once
/// (`AppSettings`); there is nothing to apply. Explanations are tooltips.
struct SettingsPage: View {
    @Bindable var library: Library
    let margin: CGFloat
    let titleBlock: CGFloat

    @Bindable private var settings = AppSettings.shared
    /// Read again after the projects folder is changed.
    @State private var projectsFolder = Creations.folder
    /// The Claude Code command was just copied.
    @State private var copiedCommand = false
    /// The user went to System Settings to allow notifications: Notify when
    /// done goes on when they come back having done so.
    @State private var awaitsNotices = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .displayTitle(21)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.leading, margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: titleBlock)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())

            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)

            GeometryReader { room in
                let columns = Self.columns(in: room.size.width, margin: margin)
                ScrollView {
                    HStack(alignment: .top, spacing: Theme.hairline) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(column.enumerated()), id: \.element) { index, section in
                                    if index > 0 { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }
                                    view(for: section)
                                        .padding(.horizontal, margin)
                                        .padding(.top, Theme.settingsSectionPad)
                                        .padding(.bottom, Theme.settingsSectionPad - Self.rowInset)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                // The lines between columns stand behind the list, not in
                // it, so they reach the foot however short the columns are.
                .background {
                    HStack(spacing: 0) {
                        ForEach(columns.indices, id: \.self) { place in
                            if place > 0 { Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline) }
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            // Not a setting: nothing here changes what the app does, so it
            // sits apart, at the foot, in a strip as tall as the sidebar's
            // Settings row with its gaps, so the two lines over them meet.
            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
            HStack(spacing: Theme.columnGap) {
                PanelButton(title: "Version History") { library.showVersionHistory = true }
                    .frame(width: Theme.settingsButton)
                Text("Build \(VersionHistory.version) · \(VersionHistory.release)")
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
            }
            .frame(height: Theme.listRow)
            .padding(.horizontal, margin)
            .padding(.vertical, Theme.homeFootPad)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Sections

    private enum Section: Hashable {
        case projects, newProjects, canvas, animation, timeline, appearance, sound, export, agents
    }

    /// Which sections stand in which column: three columns when each has
    /// `Theme.settingsColumnMin` for its rows, else two. Set by hand, as
    /// the shortcuts card's are, so the columns come out about as tall.
    private static func columns(in width: CGFloat, margin: CGFloat) -> [[Section]] {
        width >= (Theme.settingsColumnMin + margin * 2) * 3 + Theme.hairline * 2
            ? [[.projects, .timeline, .appearance, .agents], [.newProjects, .export], [.canvas, .animation, .sound]]
            : [[.projects, .canvas, .animation, .timeline, .appearance, .sound], [.newProjects, .export, .agents]]
    }

    @ViewBuilder
    private func view(for section: Section) -> some View {
        switch section {
        case .projects: projects
        case .newProjects: newProjects
        case .canvas: canvas
        case .animation: animation
        case .timeline: timeline
        case .appearance: appearance
        case .sound: sound
        case .export: export
        case .agents: agents
        }
    }

    private var projects: some View {
        section("Projects") {
            folderRow(.folder, "Projects folder", projectsFolder,
                      help: "Where Twine keeps your projects. Projects already made stay where they are.") {
                Creations.chooseFolder(for: MainWindow.window) { chosen in
                    guard chosen else { return }
                    projectsFolder = Creations.folder
                    library.refresh()
                }
            }
            dashes
            row(.trash, "Keep in Trash",
                help: "How long a project stays in Twine\u{2019}s Trash before it is deleted for good") {
                MenuField(value: Self.trashTitle(settings.trashDays), entries: {
                    AppSettings.trashDayChoices.map { days in
                        .item(Self.trashTitle(days), checked: settings.trashDays == days) {
                            settings.trashDays = days
                            library.refresh()
                        }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
        }
    }

    private static func trashTitle(_ days: Int) -> String { days == 0 ? "Forever" : "\(days) days" }

    private var newProjects: some View {
        let c = settings.newProject
        return section("New projects") {
            row(.frame, "Size", help: "The size a new project starts at") {
                MenuField(value: Self.sizes.first { $0.width == c.width && $0.height == c.height }?.name ?? "Custom",
                          entries: {
                              Self.sizes.map { size in
                                  .item("\(size.name)  \(size.width) × \(size.height)",
                                        checked: size.width == c.width && size.height == c.height) {
                                      settings.newProject.width = size.width
                                      settings.newProject.height = size.height
                                  }
                              }
                          })
                .frame(width: Theme.settingsControl)
            }
            dashes
            row(.resize, "Width and height", help: "A new project's size in pixels") {
                HStack(spacing: Theme.rowGap * 2) {
                    UnitField(unit: "W", value: Double(c.width), accepts: Self.validDimension) { v in
                        settings.newProject.width = Int(v.rounded())
                    }
                    UnitField(unit: "H", value: Double(c.height), accepts: Self.validDimension) { v in
                        settings.newProject.height = Int(v.rounded())
                    }
                }
                .frame(width: Theme.settingsControl)
            }
            dashes
            row(.keyframe, "Frame rate", help: "The frame rate a new project starts at") {
                MenuField(value: "\(c.frameRate.label) fps", entries: {
                    FrameRate.presets.map { rate in
                        .item("\(rate.label) fps", checked: rate == c.frameRate) { settings.newProject.frameRate = rate }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
            dashes
            row(.stopwatch, "Length", help: "How long a new project runs, in seconds") {
                UnitField(value: c.duration, decimals: 2, suffix: "s", accepts: { $0 > 0 && $0 <= Composition.longest }) { v in
                    settings.newProject.duration = v
                }
                .frame(width: Theme.settingsControl)
            }
            dashes
            row(.fillSolid, "Background", help: "The colour behind a new project's layers") {
                HStack(spacing: Theme.rowGap * 2) {
                    ColorWell(color: c.background.color, size: Theme.control, title: "Background",
                              onChange: { settings.newProject.background.color = $0 })
                    HexField(color: c.background.color) { settings.newProject.background.color = $0 }
                }
                .frame(width: Theme.settingsControl)
            }
            dashes
            toggle(.opacity, "Transparent", isOn: c.background.isTransparent,
                   help: "A new project starts with no background, for exports that keep transparency") {
                settings.newProject.background.isTransparent.toggle()
            }
        }
    }

    private var canvas: some View {
        section("Canvas") {
            row(.arrowRight, "Nudge", help: "How far an arrow key moves the selection") {
                UnitField(value: settings.nudge, suffix: "px", accepts: Self.validNudge) { settings.nudge = $0 }
                    .frame(width: Theme.settingsControl)
            }
            dashes
            row(.move, "Shift nudge", help: "How far an arrow key moves the selection with Shift held") {
                UnitField(value: settings.shiftNudge, suffix: "px", accepts: Self.validNudge) { settings.shiftNudge = $0 }
                    .frame(width: Theme.settingsControl)
            }
            dashes
            toggle(.layerBlur, "Motion blur", isOn: settings.showsMotionBlur,
                   help: "Whether layers smear as they move on the canvas. Off, they are drawn sharp, which is lighter in heavy projects. Exports always keep their motion blur.") {
                settings.showsMotionBlur.toggle()
            }
        }
    }

    private var animation: some View {
        section("New actions") {
            row(tile: AnyView(EasingTile(preset: settings.actionEasing)), "Easing",
                help: "The easing a new action starts with. Presets keep their own.") {
                MenuField(value: settings.actionEasing.title, entries: {
                    EasingCard.order.map { preset in
                        .item(preset.title, checked: preset == settings.actionEasing) { settings.actionEasing = preset }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
            dashes
            row(.stopwatch, "Length", help: "How long a new action runs, in seconds. Presets keep their own.") {
                UnitField(value: settings.actionDuration, decimals: 2, suffix: "s", accepts: { $0 > 0 && $0 <= 60 }) { v in
                    settings.actionDuration = v
                }
                .frame(width: Theme.settingsControl)
            }
        }
    }

    private var timeline: some View {
        section("Timeline") {
            toggle(.keyframe, "Show times as frames", isOn: settings.showsFrames,
                   help: "Times read as frame numbers rather than seconds, on the timeline and in the inspector") {
                settings.showsFrames.toggle()
            }
        }
    }

    private var appearance: some View {
        section("Appearance") {
            row(.opacity, "Theme", help: "Light or dark, or whichever the Mac is set to") {
                MenuField(value: settings.appearance.title, entries: {
                    AppSettings.Appearance.allCases.map { choice in
                        .item(choice.title, checked: settings.appearance == choice) { settings.appearance = choice }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
            dashes
            toggle(.layerBlur, "Grain", isOn: settings.showsGrain,
                   help: "A fine speckle over the panels and round the canvas, as on paper. Off, every surface is flat.") {
                settings.showsGrain.toggle()
            }
        }
    }

    private var sound: some View {
        section("Sound") {
            toggle(settings.playsSound ? .speaker : .speakerOff, "Play sound while editing", isOn: settings.playsSound,
                   help: "Whether playing in the editor and the export preview is heard. Exports always keep their sound.") {
                settings.playsSound.toggle()
            }
        }
    }

    private var export: some View {
        section("Export") {
            row(.export, "Save exports", help: "Ask where each export goes, or put every one in a folder") {
                MenuField(value: settings.exportFolder == nil ? "Ask Each Time" : "In a Folder", entries: {
                    [
                        .item("Ask Each Time", checked: settings.exportFolder == nil) { settings.exportFolder = nil },
                        .item("In a Folder…", checked: settings.exportFolder != nil) { chooseExportFolder() },
                    ]
                })
                .frame(width: Theme.settingsControl)
            }
            if let folder = settings.exportFolder {
                dashes
                folderRow(.folder, "Export folder", folder,
                          help: "Exports go here, numbered when a file of the same name is there already",
                          change: chooseExportFolder)
            }
            dashes
            toggle(.eye, "Show in Finder when done", isOn: settings.revealsExports,
                   help: "Each finished export is shown in the Finder") {
                settings.revealsExports.toggle()
            }
            dashes
            toggle(.check, "Notify when done", isOn: settings.notifiesExports,
                   help: "A notification from macOS when an export finishes or fails. Click it to show the file in the Finder.") {
                notifyExports(!settings.notifiesExports)
            }
        }
        // Switched off in System Settings since, the switch says so.
        .task {
            if settings.notifiesExports, await ExportNotice.isRefused() { settings.notifiesExports = false }
        }
        // Back from System Settings with notifications allowed there, the
        // switch that sent the user off goes on by itself.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard awaitsNotices else { return }
            Task {
                guard await ExportNotice.isAllowed() else { return }
                awaitsNotices = false
                settings.notifiesExports = true
            }
        }
    }

    /// Turning it on asks macOS, which asks the user the first time. When
    /// macOS refuses, the switch goes back and a sheet offers to open
    /// System Settings at Twine's notifications, where one switch allows
    /// them (a note at the top of the window was too easy to miss).
    private func notifyExports(_ on: Bool) {
        settings.notifiesExports = on
        awaitsNotices = false
        guard on else { return }
        Task {
            guard await !ExportNotice.allow() else { return }
            settings.notifiesExports = false
            let alert = NSAlert()
            alert.messageText = "Twine is not allowed to send notifications."
            alert.informativeText = "Turn on Allow notifications for Twine in System Settings."
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: MainWindow.window) { response in
                guard response == .alertFirstButtonReturn else { return }
                awaitsNotices = true
                ExportNotice.openSystemSettings()
            }
        }
    }

    private var agents: some View {
        section("AI apps") {
            toggle(.mcp, "Let AI apps use Twine", isOn: settings.allowsAgents,
                   help: "Claude, Cursor and other apps that speak MCP can read and change the open project, draw its frames and export it. Every change they make undoes like your own.") {
                settings.allowsAgents.toggle()
            }
            dashes
            row(.claude, "Claude Code", help: "Copies the command that adds Twine to Claude Code. Run it once in a terminal.") {
                PanelButton(title: copiedCommand ? "Copied" : "Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AgentBridge.claudeCommand, forType: .string)
                    copiedCommand = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedCommand = false }
                }
                .frame(width: Theme.settingsButton)
            }
        }
    }

    // MARK: Pieces

    /// A kind of setting: its name over its rows, with no ground or edge
    /// of its own. The hairlines round it are the page's.
    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            Text(title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkSecondary)
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The dashed line between two rows of a section.
    private var dashes: some View {
        Line()
            .stroke(Theme.borderHairline, style: StrokeStyle(lineWidth: Theme.hairline, dash: Theme.settingsDash))
            .frame(height: Theme.hairline)
    }

    /// An icon on its tile, a name, and the control at the right. The
    /// explanation is the row's tooltip.
    private func row<Control: View>(_ icon: Icon, _ label: String, help: String,
                                    @ViewBuilder _ control: () -> Control) -> some View {
        row(tile: AnyView(IconView(icon, size: Theme.settingsTileIcon)), label, help: help, control)
    }

    private func row<Control: View>(tile: AnyView, _ label: String, help: String,
                                    @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: Theme.panelPad) {
            Self.tile(tile)
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.columnGap)
            control()
        }
        .frame(height: Theme.settingsRow)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toggle(_ icon: Icon, _ label: String, isOn: Bool, help: String,
                        _ action: @escaping () -> Void) -> some View {
        row(icon, label, help: help) { PillToggle(isOn: isOn, toggle: action) }
    }

    /// A folder's row: its name, then the path, with Change… and Show in
    /// Finder under it.
    private func folderRow(_ icon: Icon, _ label: String, _ folder: URL, help: String,
                           change: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Theme.columnGap) {
            row(icon, label, help: help) { EmptyView() }
            Text(Self.short(folder))
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Theme.space8)
                .frame(maxWidth: .infinity, minHeight: Theme.control, alignment: .leading)
                .fieldGround()
                .help(folder.standardizedFileURL.path)
            HStack(spacing: Theme.columnGap) {
                PanelButton(title: "Change…", action: change)
                PanelButton(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            }
        }
        .padding(.bottom, Self.rowInset)
    }

    /// The room a row leaves above and below its tile.
    private static let rowInset = (Theme.settingsRow - Theme.settingsTile) / 2

    /// The rounded square an icon sits on at a row's left.
    private static func tile(_ content: AnyView) -> some View {
        content
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: Theme.settingsTile, height: Theme.settingsTile)
            .background(RoundedRectangle(cornerRadius: Theme.radiusWell).fill(Theme.fillHighlight))
    }

    private func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should exports go?"
        if let folder = settings.exportFolder { panel.directoryURL = folder }
        panel.beginSheetModal(for: MainWindow.window) { response in
            guard response == .OK, let url = panel.url else { return }
            settings.exportFolder = url
        }
    }

    /// The home folder as ~, as the Finder's path bar reads.
    private static func short(_ url: URL) -> String {
        let path = url.standardizedFileURL.path, home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private struct NamedSize {
        let name: String
        let width: Int
        let height: Int
    }

    private static let sizes = [
        NamedSize(name: "Landscape", width: 1920, height: 1080),
        NamedSize(name: "Portrait", width: 1080, height: 1920),
        NamedSize(name: "Square", width: 1080, height: 1080),
        NamedSize(name: "4K", width: 3840, height: 2160),
    ]

    private static func validDimension(_ v: Double) -> Bool { v >= 1 && v <= 16384 }
    private static func validNudge(_ v: Double) -> Bool { v > 0 && v <= 1000 }
}

/// The chosen easing's own curve, as the easing card's tiles draw it, for
/// the Easing row's icon.
private struct EasingTile: View {
    let preset: EasingPreset

    var body: some View {
        EasingPath(easing: .preset(preset, intensity: Easing.standardIntensity))
            .stroke(style: StrokeStyle(lineWidth: Theme.iconStroke * Theme.settingsTileIcon / 24, lineCap: .round))
            .frame(width: Theme.settingsTileIcon, height: Theme.settingsTileIcon)
    }
}

/// A level line across its frame, for dashing.
private nonisolated struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
