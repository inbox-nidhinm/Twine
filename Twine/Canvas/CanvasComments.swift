import AppKit
import SwiftUI
import QuartzCore
import MotionModel
import MotionEvaluation
import Theme

/// Comments on the canvas (12 December 2026): their pins and brush lines,
/// leaving a new one with the Comment tool (a click puts a pin there, a drag
/// draws a line with a pin at its end), and the card a pin opens.
///
/// A comment shows while comments are not hidden (Shift-C), nothing plays,
/// it is not resolved, its frame is still in the scene, and, in Animate,
/// the playhead is on its frame; in Design every comment shows. Its pin and
/// line follow its frame, at the moment shown.
extension CanvasNSView {
    /// One comment as it shows: its pin's tip and its line, in view points.
    struct ShownComment {
        let id: UUID
        let tip: CGPoint
        let line: [CGPoint]
    }

    /// The comments showing now, and the one being written.
    func shownComments() -> [ShownComment] {
        guard let controller, let scene, !controller.editor.isPlaying else { return [] }
        let editor = controller.editor
        var shown: [ShownComment] = []
        if editor.showsComments {
            let rate = controller.project.composition.frameRate
            for comment in controller.project.comments where !comment.isResolved {
                if animating, !comment.isAt(editor.time, rate: rate) { continue }
                if let s = place(comment, in: scene) { shown.append(s) }
            }
        }
        if let draft = editor.commentDraft, let s = place(draft, in: scene) { shown.append(s) }
        return shown
    }

    /// Where a comment's pin and line are in the view, or nil when its frame
    /// is not in the scene.
    private func place(_ comment: Comment, in scene: ResolvedScene) -> ShownComment? {
        var world = Affine.identity
        if let frame = comment.frameID {
            guard scene.layer(frame) != nil, let w = scene.worldTransform(of: frame) else { return nil }
            world = w
        }
        return ShownComment(id: comment.id, tip: compositionToView(world.apply(comment.point)),
                            line: comment.stroke.map { compositionToView(world.apply($0)) })
    }

    /// The frame front-most under a composition point, locked or not, and
    /// the way into its own space; nil for none.
    func commentFrame(under point: Vec2) -> UUID? {
        guard let scene else { return nil }
        for resolved in scene.layers.reversed() where resolved.frame != nil {
            guard let inverse = scene.worldTransform(of: resolved.id)?.inverted else { continue }
            if CGRect(origin: .zero, size: resolved.size.cg).contains(inverse.apply(point).cg) { return resolved.id }
        }
        return nil
    }

    /// Composition points carried into a comment's space: its frame's, or
    /// the composition's for a loose comment.
    private func intoCommentSpace(_ points: [Vec2], frame: UUID?) -> [Vec2] {
        guard let frame, let inverse = scene?.worldTransform(of: frame)?.inverted else { return points }
        return points.map(inverse.apply)
    }

    /// The pointer over a pin shows its comment, until it leaves the pin
    /// (for anywhere but the card).
    ///
    /// Leaving, the card shrinks back the way it grew, and the pin is drawn
    /// again once it has (unless the pointer came back to it meanwhile).
    func hoverComment(_ id: UUID?) {
        guard let editor = controller?.editor else { return }
        if let id {
            guard editor.hoveredComment != id || !editor.hoverGrown else { return }
            editor.hoveredComment = id
            editor.hoverGrown = true
            redrawComments()
        } else {
            guard let leaving = editor.hoveredComment, editor.hoverGrown else { return }
            editor.hoverGrown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + Theme.commentGrowLength) { [weak self] in
                guard let self, let editor = self.controller?.editor,
                      editor.hoveredComment == leaving, !editor.hoverGrown else { return }
                editor.hoveredComment = nil
                self.redrawComments()
            }
        }
    }

    /// The comment whose pin is under a view point, front-most first.
    func comment(atView p: CGPoint) -> UUID? {
        for shown in shownComments().reversed() where CommentMarks.pinRect(tip: shown.tip).insetBy(dx: -Theme.commentPinReach, dy: -Theme.commentPinReach).contains(p) {
            return shown.id
        }
        return nil
    }

    // MARK: Pressing

    /// A press on a pin opens it in place, whatever tool is in hand; a
    /// press anywhere else while a comment is open closes it (a comment
    /// being written is kept if it has words) and does nothing more; with
    /// the Comment tool, a press begins a new comment.
    func commentMouseDown(at point: Vec2, viewPoint: CGPoint) -> Bool {
        guard let controller else { return false }
        let editor = controller.editor
        // One shrinking back into its pin is done with at once.
        if editor.commentClosing {
            editor.openComment = nil
            editor.commentClosing = false
        }
        if let id = comment(atView: viewPoint) {
            if id != editor.commentDraft?.id { openCommentInPlace(id) }
            return true
        }
        if editor.openComment != nil || editor.commentDraft != nil {
            closeCommentCard()
            return true
        }
        guard tool == .comment, !editor.isPlaying else { return false }
        drag = .comment(CanvasDrag.CommentStroke(points: [point], frameID: commentFrame(under: point)))
        return true
    }

    /// The brush line follows the pointer, a point at least a couple of
    /// screen points from the last.
    func commentMouseDragged(_ stroke: CanvasDrag.CommentStroke, at point: Vec2) {
        var stroke = stroke
        if let last = stroke.points.last {
            let a = compositionToView(last), b = compositionToView(point)
            guard hypot(a.x - b.x, a.y - b.y) >= 2 else { return }
        }
        stroke.points.append(point)
        drag = .comment(stroke)
        redrawComments()
    }

    /// A press let go: a click puts the pin where it was pressed; a drag
    /// keeps its line, the pin where it began. Either way the card opens for
    /// the words, and the comment joins the project once it has some.
    func commentMouseUp(_ stroke: CanvasDrag.CommentStroke, dragged: Bool) {
        guard let controller, let first = stroke.points.first else { return }
        let editor = controller.editor
        let rate = controller.project.composition.frameRate
        let line = dragged && stroke.points.count > 1 ? intoCommentSpace(Self.smoothed(stroke.points), frame: stroke.frameID) : []
        let tip = line.first ?? intoCommentSpace([first], frame: stroke.frameID)[0]
        editor.openComment = nil
        editor.commentDraft = Comment(text: "", time: rate.snapped(editor.time),
                                      frameID: stroke.frameID, point: tip, stroke: line)
        redrawComments()
    }

    /// Opens a comment where its pin is: the pin (or the card it grew
    /// into under the pointer) grows into the open comment, which stays.
    func openCommentInPlace(_ id: UUID) {
        guard let editor = controller?.editor else { return }
        finishCommentDraft()
        editor.openComment = id
        editor.commentClosing = false
        editor.hoveredComment = nil
        editor.hoverGrown = false
        redrawComments()
    }

    /// Puts the open comment away: it shrinks back into its pin, the way it
    /// grew. A comment being written is added if it has words (and shrinks
    /// into its new pin) and dropped if not. The keyboard comes back to the
    /// canvas.
    func closeCommentCard() {
        guard let editor = controller?.editor else { return }
        let draft = editor.commentDraft?.id
        let posted = finishCommentDraft()
        let closing = draft == nil ? editor.openComment : posted ? draft : nil
        window?.makeFirstResponder(self)
        guard let closing, shownComments().contains(where: { $0.id == closing }) else {
            editor.openComment = nil
            editor.commentClosing = false
            return redrawComments()
        }
        editor.openComment = closing
        editor.commentClosing = true
        redrawComments()
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.commentGrowLength) { [weak self] in
            guard let self, let editor = self.controller?.editor,
                  editor.commentClosing, editor.openComment == closing else { return }
            editor.openComment = nil
            editor.commentClosing = false
            self.redrawComments()
        }
    }

    /// Adds the comment being written, if it has words, and lets it go.
    /// Says whether it was added.
    @discardableResult
    func finishCommentDraft() -> Bool {
        guard let controller, var draft = controller.editor.commentDraft else { return false }
        controller.editor.commentDraft = nil
        draft.text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.text.isEmpty else { return false }
        draft.created = Date()
        return controller.perform(.addComment(draft))
    }

    // MARK: Drawing

    /// Draws the pins and lines, the line being drawn, and places the
    /// comment grown from its pin (open, being written, or under the
    /// pointer) on the pin's spot, leaving that pin out. An open comment
    /// whose pin has gone (the playhead moved off its frame, play began,
    /// comments were hidden) closes.
    func redrawComments() {
        var shown = shownComments()
        if case .comment(let stroke) = drag, stroke.points.count > 1 {
            shown.append(ShownComment(id: UUID(), tip: compositionToView(stroke.points[0]),
                                      line: stroke.points.map(compositionToView)))
        }
        let editor = controller?.editor
        let open = editor?.commentDraft?.id ?? editor?.openComment
        // The pin grown into a card is not drawn: the card is it.
        let grown = open ?? editor?.hoveredComment
        commentMarks.update(shown, open: nil, grown: grown, appearance: effectiveAppearance)
        let tip = shown.first { $0.id == grown }?.tip
        if open != nil, tip == nil {
            // Not while SwiftUI is updating the view that asked for this.
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = self.controller?.editor else { return }
                let still = editor.commentDraft?.id ?? editor.openComment
                if still == open, !self.shownComments().contains(where: { $0.id == open }) {
                    self.finishCommentDraft()
                    editor.openComment = nil
                    editor.commentClosing = false
                    self.redrawComments()
                }
            }
        }
        placeCommentCard(at: tip)
    }

    /// The card's view, made once, its bottom-left on the pin's: the card
    /// rises up and to the right of the spot as the pin does, held inside
    /// the canvas.
    private func placeCommentCard(at tip: CGPoint?) {
        guard let controller else { return }
        guard let tip else {
            commentCard?.isHidden = true
            return
        }
        let card: NSHostingView<CommentCard>
        if let existing = commentCard {
            card = existing
        } else {
            card = NSHostingView(rootView: CommentCard(controller: controller, editor: controller.editor,
                                                       close: { [weak self] in self?.closeCommentCard() },
                                                       open: { [weak self] in self?.openCommentInPlace($0) },
                                                       resized: { [weak self] in self?.redrawComments() }))
            card.sizingOptions = [.intrinsicContentSize]
            addSubview(card)
            commentCard = card
        }
        card.isHidden = false
        let size = card.fittingSize
        let gap = Theme.space8
        let x = min(max(tip.x, bounds.minX + gap), max(bounds.maxX - gap - size.width, bounds.minX + gap))
        let y = min(max(tip.y - size.height, bounds.minY + gap), max(bounds.maxY - gap - size.height, bounds.minY + gap))
        let frame = CGRect(x: x, y: y, width: size.width, height: size.height).integral
        if card.frame != frame { card.frame = frame }
    }

    /// A drawn line made smooth: each point eased toward its neighbours
    /// twice, so the shake of a hand or a trackpad goes and the shape stays.
    static func smoothed(_ points: [Vec2]) -> [Vec2] {
        guard points.count > 2 else { return points }
        var p = points
        for _ in 0..<2 {
            var next = p
            for i in 1..<(p.count - 1) {
                next[i] = Vec2((p[i - 1].x + 2 * p[i].x + p[i + 1].x) / 4, (p[i - 1].y + 2 * p[i].y + p[i + 1].y) / 4)
            }
            p = next
        }
        return p
    }
}

/// The comments' pins and brush lines, over the canvas in view points, so
/// they keep their size at any zoom.
nonisolated final class CommentMarks: CALayer {
    private let lines = CAShapeLayer()
    /// Every pin's shape again, behind them, casting the soft half of the
    /// tool bar's shadow; the pins themselves cast the near half (a layer
    /// casts one shadow).
    private let pinsFar = CAShapeLayer()
    private let pins = CAShapeLayer()
    private let openPin = CAShapeLayer()
    private let dots = CAShapeLayer()

    nonisolated(unsafe) private static let none: [String: any CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(),
                                                       "hidden": NSNull(), "frame": NSNull(), "fillColor": NSNull(),
                                                       "strokeColor": NSNull()]

    override init() {
        super.init()
        anchorPoint = .zero
        actions = Self.none
        for l in [lines, pinsFar, pins, openPin, dots] {
            l.anchorPoint = .zero
            l.actions = Self.none
            l.contentsScale = 2
            addSublayer(l)
        }
        lines.fillColor = nil
        lines.strokeColor = NSColor(Theme.comment).cgColor
        lines.lineWidth = Theme.commentBrush
        lines.lineCap = .round
        lines.lineJoin = .round
        pins.lineWidth = Theme.hairline
        // The tool bar's shadow, down the screen (the canvas runs downward).
        for l in [pins, openPin] {
            l.shadowOpacity = 1
            l.shadowRadius = Theme.shadowNearRadius
            l.shadowOffset = CGSize(width: 0, height: Theme.shadowNearY)
        }
        pinsFar.shadowOpacity = 1
        pinsFar.shadowRadius = Theme.shadowRadius
        pinsFar.shadowOffset = CGSize(width: 0, height: Theme.shadowY)
        // The open comment's pin is ringed in the selection's olive (the
        // designer's, 13 December 2026; it was the comments' orange).
        openPin.strokeColor = NSColor(Theme.canvasAccent).cgColor
        openPin.lineWidth = Theme.line
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    /// The pin's box, its bottom-left corner at the tip.
    static func pinRect(tip: CGPoint) -> CGRect {
        CGRect(x: tip.x, y: tip.y - Theme.commentPinHeight, width: Theme.commentPinWidth, height: Theme.commentPinHeight)
    }

    /// The designer's bubble: round at the top-left and all down the right
    /// end, with a small corner at the bottom-left, at the spot.
    static func pinPath(tip: CGPoint, into path: CGMutablePath) {
        let r = pinRect(tip: tip), round = r.height / 2, tipRadius = Theme.commentPinTipRadius
        path.move(to: CGPoint(x: r.minX, y: r.midY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: tipRadius)
        path.closeSubpath()
    }

    /// The three dots across a pin.
    static func dotsPath(tip: CGPoint, into path: CGMutablePath) {
        let r = pinRect(tip: tip), side = Theme.commentPinDot
        for i in -1...1 {
            let x = r.midX + CGFloat(i) * Theme.commentPinDotStep
            path.addEllipse(in: CGRect(x: x - side / 2, y: r.midY - side / 2, width: side, height: side))
        }
    }

    /// Draws the comments showing, in the colours of `appearance` (the
    /// pins follow light and dark).
    func update(_ shown: [CanvasNSView.ShownComment], open: UUID?, grown: UUID?, appearance: NSAppearance) {
        for l in [lines, pinsFar, pins, openPin, dots] { l.frame = bounds }
        appearance.performAsCurrentDrawingAppearance {
            let fill = NSColor(Theme.commentPinFill).cgColor
            pins.fillColor = fill
            openPin.fillColor = fill
            pinsFar.fillColor = fill
            let shadow = NSColor(Theme.shadow).cgColor
            for l in [pinsFar, pins, openPin] { l.shadowColor = shadow }
            pins.strokeColor = NSColor(Theme.commentPinBorder).cgColor
            dots.fillColor = NSColor(Theme.commentPinDots).cgColor
        }
        let linePath = CGMutablePath(), pinPath = CGMutablePath(), openPath = CGMutablePath(), dotPath = CGMutablePath()
        for comment in shown {
            if comment.line.count > 1 { linePath.addLines(between: comment.line) }
            if comment.id == grown { continue }
            Self.pinPath(tip: comment.tip, into: comment.id == open ? openPath : pinPath)
            Self.dotsPath(tip: comment.tip, into: dotPath)
        }
        lines.path = linePath
        pins.path = pinPath
        openPin.path = openPath
        let all = CGMutablePath()
        all.addPath(pinPath)
        all.addPath(openPath)
        pinsFar.path = all
        dots.path = dotPath
    }
}
