import SwiftUI
import AppKit
import AVFoundation
import Theme

/// Whether the onboarding card is up, and where in it: shown on the first
/// launch and never again unless asked for (Help > Show Onboarding). Shared,
/// so the home screen and the editor draw the same card and the test kit can
/// read the page.
@MainActor
@Observable
final class OnboardingState {
    static let shared = OnboardingState()

    var isShowing: Bool
    /// 0 the introduction, 1 the folder. A third page of five features
    /// went on 2 December 2026 (the user's request).
    var page = 0
    /// How many times the folder page's video has been asked to play since
    /// the card came up: once when the page first lands, and again each time
    /// the folder changes (the user's choice, 3 October 2026; it used to wait
    /// for a folder to be chosen).
    var folderPlays = 0
    /// The folder page's video has played since the card came up, so
    /// turning back to it later leaves the video on its last frame.
    var folderPageLanded = false
    /// How long the folder page lies still before its video first plays
    /// (the user's choice, 3 October 2026).
    static let folderVideoWait: Double = 1

    private static let seenKey = "hasSeenOnboarding"

    private init() {
        // The test copy opens straight onto its projects; the kit raises the
        // card itself when it wants it.
        let testing = ProcessInfo.processInfo.environment["TWINE_SELFTEST"] != nil
        isShowing = !testing && !UserDefaults.standard.bool(forKey: Self.seenKey)
    }

    func show() {
        page = 0
        folderPlays = 0
        folderPageLanded = false
        isShowing = true
    }

    /// Put away and remembered, however it is left: the last page's button
    /// or Escape on any of them.
    func finish() {
        isShowing = false
        UserDefaults.standard.set(true, forKey: Self.seenKey)
    }
}

/// The card itself, laid out as Flip's: the app's panel down the left with a
/// sentence, the page's one control and the buttons, artwork filling the
/// right. The pages turn like leaves of a book.
struct OnboardingView: View {
    /// After a new folder is chosen, so the home screen reads it.
    var folderChanged: () -> Void = {}

    private let state = OnboardingState.shared
    @State private var leaf: Double = 0
    @State private var turning = false
    @State private var folderHover = false
    @State private var folder = Creations.folder
    @State private var keys: Any?

    private let card = Theme.onboardingCard
    private let panelWidth = Theme.onboardingPanel

    var body: some View {
        ZStack {
            // The app's own ground rather than a scrim: on a first launch
            // there is nothing behind worth showing through.
            Theme.canvas
                .grained()
                .contentShape(Rectangle())

            HStack(spacing: 0) {
                panel
                artwork
                    .frame(width: card.width - panelWidth, height: card.height)
            }
            .frame(width: card.width, height: card.height)
            .background(Theme.panel.grained())
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard).strokeBorder(Theme.border, lineWidth: Theme.hairline))
            // Hinged on its left edge like a page on a spine, with enough
            // perspective that the far edge foreshortens on the way over.
            .rotation3DEffect(.degrees(leaf), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.35)
            // Lifted while it moves, which puts air under the page.
            .shadow(color: Theme.onboardingShadow.opacity(turning ? 0.65 : 0.5),
                    radius: turning ? 48 : 32, x: turning ? -18 : 0, y: 12)
        }
        .ignoresSafeArea()
        .onAppear(perform: watchKeys)
        .onDisappear(perform: stopWatchingKeys)
    }

    // MARK: The left page

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .displayTitle(Theme.onboardingTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .id(title)

            Spacer(minLength: 20)

            if state.page == 1 { folderRow }

            HStack(spacing: Theme.space8) {
                OnboardingButton(label: Self.buttons[state.page], filled: true, action: advance)
                // Only where there is something to go back to.
                if state.page > 0 {
                    OnboardingButton(label: "Back", filled: false, action: retreat)
                }
            }
            .padding(.top, Theme.space16)
        }
        .padding(Theme.onboardingPad)
        .frame(width: panelWidth, height: card.height, alignment: .topLeading)
        .background(Theme.panel.grained())
        // Edge-on there is nothing to read, which hides the change of page.
        .opacity(leaf.magnitude > 88 ? 0 : 1)
    }

    /// Where projects go. The path is the button.
    private var folderRow: some View {
        Button(action: chooseFolder) {
            HStack(spacing: Theme.space8) {
                IconView(.folder, size: Theme.iconRow)
                    .foregroundStyle(Theme.textTertiary)
                Text(Self.shortPath(folder))
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .frame(height: Theme.onboardingFolderRow)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Bled out past the text, so the path starts where the buttons do.
            .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                .fill(folderHover ? Theme.panelHover : Theme.panelRaised)
                .padding(.horizontal, -Theme.space8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { folderHover = $0 }
        .help("Choose where Twine keeps your projects")
    }

    // MARK: The right page

    @ViewBuilder private var artwork: some View {
        ZStack {
            switch state.page {
            case 0: OnboardingArt(name: "onboarding-intro")
            // The folder's name is whichever was chosen, so the app writes it.
            // Its video fills the folder: it plays as the page first lands,
            // and again whenever the folder changes.
            default: OnboardingArt(name: "onboarding-folder", caption: folder.lastPathComponent,
                                   plays: state.folderPlays)
            }
        }
        .clipped()
        .opacity(leaf.magnitude > 88 ? 0 : 1)
    }

    // MARK: Turning the page

    private func advance() {
        guard !turning else { return }
        guard state.page + 1 < Self.buttons.count else { return state.finish() }
        turn(to: state.page + 1, forwards: true)
    }

    private func retreat() {
        guard !turning, state.page > 0 else { return }
        turn(to: state.page - 1, forwards: false)
    }

    /// The leaf lifts to edge-on, the page changes where nothing shows, and
    /// it comes down from the other side. One hinge in two halves, since the
    /// card has content on one face only.
    private func turn(to next: Int, forwards: Bool) {
        turning = true
        let away: Double = forwards ? 90 : -90
        withAnimation(.easeIn(duration: 0.22)) { leaf = away }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            state.page = next
            // Set without animating, so it arrives from the far side.
            leaf = -away
            withAnimation(.easeOut(duration: 0.26)) { leaf = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                turning = false
                // Played once the page has lain flat a moment, not while it
                // turns, unless the page was left or a folder chosen first.
                guard state.page == 1, !state.folderPageLanded else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + OnboardingState.folderVideoWait) {
                    guard state.isShowing, state.page == 1, !state.folderPageLanded else { return }
                    state.folderPageLanded = true
                    state.folderPlays += 1
                }
            }
        }
    }

    private func chooseFolder() {
        Creations.chooseFolder(for: MainWindow.window) { chosen in
            guard chosen, Creations.folder.standardizedFileURL.path != folder.standardizedFileURL.path else { return }
            folder = Creations.folder
            state.folderPageLanded = true
            state.folderPlays += 1
            folderChanged()
        }
    }

    // MARK: Keys

    /// While the card is up it has the keyboard: Escape leaves, Return turns
    /// the page, and nothing reaches the canvas, the timeline or a field
    /// behind it. Command keys still reach the menus, so Quit works.
    private func watchKeys() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command) { return event }
            switch event.keyCode {
            case 53: state.finish()
            case 36, 76: advance()
            default: break
            }
            return nil
        }
    }

    private func stopWatchingKeys() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }

    // MARK: The words

    private var title: String { Self.titles[state.page] }

    private static let titles = [
        "Twine, a motion design tool where layers move by actions, not keyframes.",
        "Choose a folder to keep your projects in. Twine saves them as you work.",
    ]

    private static let buttons = ["Get started", "Start animating"]

    /// `~/Documents/Twine Creations` rather than the whole way from the root.
    private static func shortPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

// MARK: - Artwork

/// One page's artwork, filling its side of the card: a looping video named
/// `name` (.mp4 or .mov) in the app's resources, else a picture (.png or
/// .jpg), else a placeholder. Dropping the files into `Twine/Resources` is
/// all it takes to replace a placeholder.
private struct OnboardingArt: View {
    let name: String
    /// Written under the folder in the artwork: the chosen folder's name.
    var caption: String?
    /// Nil loops the video. A count plays it once each time it goes up,
    /// holding the first frame until then and the last after.
    var plays: Int?

    var body: some View {
        ZStack {
            if let url = Self.file(name, ["mp4", "mov"]) {
                LoopingVideo(url: url, plays: plays)
            } else if let image = Self.image(name) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Theme.panelRaised.grained()
                IconView(.image, size: 40)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .overlay {
            if let caption {
                GeometryReader { space in
                    FolderName(text: caption, in: space.size)
                }
            }
        }
    }

    /// The name set where the designer put it, under the folder: the
    /// artwork fills its box as the video does, cut evenly off two sides,
    /// and the type is placed and sized in the artwork's own pixels, scaled
    /// with it.
    private struct FolderName: View {
        let text: String
        let box: CGSize

        init(text: String, in box: CGSize) {
            self.text = text
            self.box = box
        }

        var body: some View {
            let art = Theme.onboardingArtwork
            let scale = max(box.width / art.width, box.height / art.height)
            let top = (box.height - art.height * scale) / 2
            let baseline = top + Theme.onboardingFolderBaseline * scale
            Text(text)
                .font(.system(size: Theme.onboardingFolderName * scale))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Theme.onboardingPad)
                .frame(width: box.width)
                // The baseline, not the box, goes to its place.
                .alignmentGuide(.top) { $0[.lastTextBaseline] - baseline }
                .frame(width: box.width, height: box.height, alignment: .top)
        }
    }

    private static func file(_ name: String, _ extensions: [String]) -> URL? {
        extensions.lazy.compactMap { Bundle.main.url(forResource: name, withExtension: $0) }.first
    }

    /// Held for the session, so turning back does not decode it again.
    @MainActor private static var images: [String: NSImage] = [:]

    @MainActor private static func image(_ name: String) -> NSImage? {
        if let hit = images[name] { return hit }
        guard let url = file(name, ["png", "jpg"]), let image = NSImage(contentsOf: url) else { return nil }
        images[name] = image
        return image
    }
}

/// A silent video filling its box, playing round and round, or with `plays`
/// once each time the count goes up.
private struct LoopingVideo: NSViewRepresentable {
    let url: URL
    var plays: Int?

    func makeNSView(context: Context) -> VideoView { VideoView() }

    func updateNSView(_ view: VideoView, context: Context) {
        if let plays { view.play(url, times: plays) } else { view.play(url) }
    }

    static func dismantleNSView(_ view: VideoView, coordinator: ()) { view.stop() }

    final class VideoView: NSView {
        private let player = AVQueuePlayer()
        private let playerLayer = AVPlayerLayer()
        private var looper: AVPlayerLooper?
        private var url: URL?
        /// The plays already started, for a video that plays once.
        private var played: Int?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            player.isMuted = true
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not built from a nib") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        func play(_ url: URL) {
            guard url != self.url else { return }
            self.url = url
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            player.play()
        }

        /// Once from the start whenever `times` goes up. Made with plays
        /// already counted (the page turned back to), it rests on the last
        /// frame; with none, on the first.
        func play(_ url: URL, times: Int) {
            if url != self.url {
                self.url = url
                looper = nil
                // Kept at the end rather than taken off the queue, so the
                // last frame stays.
                player.actionAtItemEnd = .pause
                let item = AVPlayerItem(url: url)
                player.removeAllItems()
                player.insert(item, after: nil)
                played = times
                if times > 0 { rest(atEndOf: item) }
                return
            }
            guard let played, times > played else { return }
            self.played = times
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [player] _ in
                player.play()
            }
        }

        private func rest(atEndOf item: AVPlayerItem) {
            Task { @MainActor [player] in
                guard let length = try? await item.asset.load(.duration) else { return }
                let last = CMTimeSubtract(length, CMTime(value: 1, timescale: 120))
                await player.seek(to: last, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }

        func stop() {
            player.pause()
            looper = nil
        }
    }
}

/// One of the pair at the foot of a page: the one that moves on is the
/// accent, the one that goes back a step up from the panel.
private struct OnboardingButton: View {
    let label: String
    let filled: Bool
    let action: () -> Void

    @State private var hovering = false

    private var fill: Color {
        if filled { return hovering ? Theme.accentHover : Theme.accent }
        return hovering ? Theme.panelHover : Theme.panelRaised
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(filled ? Theme.textOnColor : Theme.textSecondary)
                .padding(.horizontal, Theme.space14)
                .frame(height: Theme.onboardingButton)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
