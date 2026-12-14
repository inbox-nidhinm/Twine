import SwiftUI
import AppKit
import MotionModel
import MotionEditing
import Theme

// MARK: The controller's side

extension EditorController {
    /// Shift-C: comments leave the canvas and the ruler, or come back. An
    /// open card closes as they go.
    func toggleComments() {
        editor.showsComments.toggle()
        if !editor.showsComments {
            canvas?.closeCommentCard()
        } else {
            canvas?.redrawComments()
        }
    }

    /// Goes to a comment: the playhead to its frame (playing stops), and in
    /// Animate and Design alike, its card opened when its pin shows.
    func goToComment(_ id: UUID, open: Bool) {
        guard let comment = project.comments.first(where: { $0.id == id }) else { return }
        canvas?.finishCommentDraft()
        stop()
        seek(to: comment.time)
        editor.viewport.follow(editor.time)
        editor.showsComments = true
        editor.commentClosing = false
        editor.openComment = open && !comment.isResolved ? id : nil
        canvas?.redrawComments()
    }

    /// A comment's words changed: the whole edit is one undo step.
    func setCommentText(_ id: UUID, _ text: String) {
        guard var comment = project.comments.first(where: { $0.id == id }) else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != comment.text else { return }
        comment.text = words
        perform(.updateComments([comment]))
    }

    func setCommentResolved(_ id: UUID, _ resolved: Bool) {
        guard var comment = project.comments.first(where: { $0.id == id }), comment.isResolved != resolved else { return }
        comment.isResolved = resolved
        if perform(.updateComments([comment])), resolved, editor.openComment == id {
            editor.openComment = nil
        }
        canvas?.redrawComments()
    }

    func deleteComment(_ id: UUID) {
        if perform(.deleteComments([id])), editor.openComment == id { editor.openComment = nil }
        canvas?.redrawComments()
    }

    /// A comment's moment as the timeline writes it: seconds to two places
    /// (minutes past a minute), or the frame number when times are frames.
    func commentTime(_ comment: Comment) -> String {
        editor.showsFrames ? "Frame \(frameRate.frame(at: comment.time))" : TimelineRulerView.pillFormat(comment.time) + "s"
    }
}

/// How long ago, and when, a comment was written.
enum CommentDates {
    /// As the design writes it: "Just now" under a minute, then "1 min
    /// ago", "5 mins ago", "3 hours ago", "2 days ago", and past a week the
    /// day it was written.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many) ago" }
        switch seconds {
        case ..<60: return "Just now"
        case ..<3600: return count(Int(seconds / 60), "min", "mins")
        case ..<86_400: return count(Int(seconds / 3600), "hour", "hours")
        case ..<(7 * 86_400): return count(Int(seconds / 86_400), "day", "days")
        default: return written(date, now: now)
        }
    }

    /// "12 Dec, 14:05" for the list, with the year when it is not this one.
    static func written(_ date: Date, now: Date = Date()) -> String {
        let thisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        let day = thisYear ? date.formatted(.dateTime.day().month(.abbreviated))
            : date.formatted(.dateTime.day().month(.abbreviated).year())
        return day + ", " + date.formatted(.dateTime.hour().minute())
    }
}

// MARK: The card

/// A comment on the canvas grown from its pin (the designer's cards, 12
/// December 2026; one shape growing from stage to stage at the pin's spot,
/// 14 December 2026). Its bottom-left corner, the pin's small one, stays on
/// the spot while it widens and rises:
/// - under the pointer, into the comment's words and how long ago; a click
///   on it opens it;
/// - opened (a click on the pin or on that card), into a header with
///   Comment, Resolve, Delete and Close over a line, then the words,
///   editable where they are, and how long ago; it stays until closed,
///   when it shrinks back into the pin;
/// - being written, into the header with Post and Close and a box for the
///   words; Return posts, Close and Escape drop it.
struct CommentCard: View {
    let controller: EditorController
    @Bindable var editor: EditorModel
    /// Puts the open comment away, adding one being written if it has words.
    let close: () -> Void
    /// Opens a comment in place.
    let open: (UUID) -> Void
    /// The card changed size, so the canvas places it again.
    let resized: () -> Void

    /// Which comment shows, and how far it has grown.
    private var shown: (comment: Comment, stage: CommentStage)? {
        if let draft = editor.commentDraft { return (draft, .draft) }
        if let id = editor.openComment, let comment = controller.project.comments.first(where: { $0.id == id }) {
            return (comment, editor.commentClosing ? .pin : .open)
        }
        if let id = editor.hoveredComment, let comment = controller.project.comments.first(where: { $0.id == id }) {
            return (comment, editor.hoverGrown ? .preview : .pin)
        }
        return nil
    }

    var body: some View {
        Group {
            if let shown {
                CommentMorph(comment: shown.comment, stage: shown.stage, controller: controller, editor: editor,
                             close: close, open: { open(shown.comment.id) })
                    .id(shown.comment.id)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            DispatchQueue.main.async { resized() }
        }
    }
}

/// How far a comment has grown from its pin.
enum CommentStage: Equatable {
    case pin, preview, open, draft
}

/// One comment growing from stage to stage: the pin's bubble, filled, lined
/// and shadowed as the tool bar is, its dots fading as the stage's content
/// comes in, and its height following the content's.
private struct CommentMorph: View {
    let comment: Comment
    let stage: CommentStage
    let controller: EditorController
    @Bindable var editor: EditorModel
    let close: () -> Void
    let open: () -> Void

    /// The stage as drawn, which follows `stage` over `Theme.commentGrow`.
    @State private var drawn: CommentStage = .pin
    /// What shows inside: the last stage past the pin, kept while it
    /// shrinks back so its content fades rather than vanishing.
    @State private var content: CommentStage = .preview
    /// The content's height, measured, so the growth has somewhere to go.
    @State private var height: CGFloat = Theme.commentPinHeight

    private var isPin: Bool { drawn == .pin }

    private var shape: UnevenRoundedRectangle {
        let round = isPin ? Theme.commentPinHeight / 2 : Theme.radiusMenu
        return UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: Theme.commentPinTipRadius,
                                      bottomTrailingRadius: round, topTrailingRadius: round)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            ZStack(alignment: .topLeading) {
                shape.fill(Theme.commentPinFill)
                inside
                    .frame(width: Theme.commentCardWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                        withAnimation(Theme.commentGrow) { height = new }
                    }
                    .opacity(isPin ? 0 : 1)
                    .allowsHitTesting(!isPin)
                HStack(spacing: Theme.commentPinDotStep - Theme.commentPinDot) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Theme.commentPinDots).frame(width: Theme.commentPinDot, height: Theme.commentPinDot)
                    }
                }
                .frame(width: Theme.commentPinWidth, height: Theme.commentPinHeight)
                .opacity(isPin ? 1 : 0)
                .allowsHitTesting(false)
            }
            .frame(width: isPin ? Theme.commentPinWidth : Theme.commentCardWidth,
                   height: isPin ? Theme.commentPinHeight : height, alignment: .topLeading)
            .clipShape(shape)
            .contentShape(shape)
            // The app's arrow over the comment, not the Comment tool's.
            .background(CursorArea())
            .overlay(shape.strokeBorder(isPin ? Theme.commentPinBorder : Theme.borderHairline, lineWidth: Theme.hairline)
                .allowsHitTesting(false))
            // The tool bar's shadow, as pin and card both cast it.
            .shadow(color: Theme.shadow, radius: Theme.shadowNearRadius, y: Theme.shadowNearY)
            .shadow(color: Theme.shadow, radius: Theme.shadowRadius, y: Theme.shadowY)
        }
        .frame(width: Theme.commentCardWidth, height: max(height, Theme.commentPinHeight), alignment: .bottomLeading)
        .onAppear { follow(stage) }
        .onChange(of: stage) { _, now in follow(now) }
    }

    private func follow(_ stage: CommentStage) {
        if stage != .pin { content = stage }
        withAnimation(Theme.commentGrow) { drawn = stage }
    }

    @ViewBuilder private var inside: some View {
        switch content {
        case .preview, .pin:
            // A click on the grown pin opens it where it is.
            Button(action: open) {
                CommentBody(comment: comment) { Text(comment.text) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .open:
            OpenComment(comment: comment, controller: controller, close: close)
        case .draft:
            DraftComment(editor: editor, post: close, drop: {
                editor.commentDraft = nil
                close()
            })
        }
    }
}

/// The card's head: Comment, its buttons, and a line under it.
private struct CommentHeader<Buttons: View>: View {
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        HStack(spacing: Theme.space2) {
            Text("Comment")
                .font(ThemeFont.title)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: Theme.space4)
            buttons()
        }
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.popupCloseInset)
        .frame(height: Theme.cardHeader)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }
    }
}

/// The words, and under them how long ago they were written.
private struct CommentBody<Words: View>: View {
    let comment: Comment
    @ViewBuilder var words: () -> Words

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            words()
                .font(ThemeFont.comment)
                .foregroundStyle(Theme.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(CommentDates.ago(comment.created, now: context.date))
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .help(CommentDates.written(comment.created))
            }
        }
        .padding(Theme.panelPad)
    }
}

/// A comment being written: its box takes the keyboard as it appears.
private struct DraftComment: View {
    @Bindable var editor: EditorModel
    let post: () -> Void
    let drop: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            CommentHeader {
                IconButton(icon: .arrowUp, help: "Post (Return)", action: post)
                    .disabled((editor.commentDraft?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                IconButton(icon: .close, help: "Close (Esc)", action: drop)
            }
            TextField("Add a comment", text: Binding(get: { editor.commentDraft?.text ?? "" },
                                                     set: { editor.commentDraft?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(ThemeFont.comment)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1...8)
                .focused($focused)
                .onSubmit(post)
                .onExitCommand(perform: drop)
                .padding(Theme.panelPad)
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// A comment open on the canvas.
private struct OpenComment: View {
    let comment: Comment
    let controller: EditorController
    let close: () -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            CommentHeader {
                IconButton(icon: .check, help: "Resolve") { controller.setCommentResolved(comment.id, true) }
                IconButton(icon: .trash, help: "Delete") { controller.deleteComment(comment.id) }
                IconButton(icon: .close, help: "Close (Esc)", action: close)
            }
            CommentBody(comment: comment) {
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...12)
                    .focused($focused)
                    .onAppear { draft = comment.text }
                    .onChange(of: comment.text) { _, now in if !focused { draft = now } }
                    .onSubmit { controller.setCommentText(comment.id, draft) }
                    .onChange(of: focused) { _, now in if !now { controller.setCommentText(comment.id, draft) } }
                    .onExitCommand(perform: close)
            }
        }
        .onDisappear { controller.setCommentText(comment.id, draft) }
    }
}

// MARK: The list

/// The right panel while the Comment tool is in hand: every comment, newest
/// first, each with its moment on the timeline, its words and how long ago
/// they were written. A click goes to it. Resolved ones are greyed; one whose frame
/// was deleted is listed but no longer on the canvas.
struct CommentsPanel: View {
    let controller: EditorController
    @Bindable var editor: EditorModel

    var body: some View {
        let comments = controller.project.commentsNewestFirst
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.space6) {
                Text("Comments")
                    .font(ThemeFont.labelStrong)
                    .foregroundStyle(Theme.inkPrimary)
                Spacer(minLength: 0)
                Text("\(comments.filter { !$0.isResolved }.count)")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .help("Comments not resolved yet")
            }
            .padding(.horizontal, Theme.panelPad)
            .frame(height: Theme.cardHeader)
            PanelDivider()
            if comments.isEmpty {
                Text("No comments")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(Theme.panelPad)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(comments) { comment in
                        CommentRow(comment: comment, controller: controller,
                                   isOpen: editor.openComment == comment.id,
                                   frameGone: comment.frameID.map { controller.project.layer(withID: $0) == nil } ?? false)
                    }
                }
            }
        }
    }
}

private struct CommentRow: View {
    let comment: Comment
    let controller: EditorController
    let isOpen: Bool
    let frameGone: Bool

    @State private var hovering = false

    var body: some View {
        Button {
            controller.goToComment(comment.id, open: !frameGone)
        } label: {
            // Its moment first, then its words, then how long ago (the
            // user's order, 12 December 2026), with its states beside that.
            VStack(alignment: .leading, spacing: Theme.space3) {
                Text(controller.commentTime(comment))
                    .monospacedDigit()
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
                Text(comment.text)
                    .font(ThemeFont.label)
                    .foregroundStyle(comment.isResolved ? Theme.inkTertiary : Theme.inkPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let states = (frameGone ? ["Frame deleted"] : []) + (comment.isResolved ? ["Resolved"] : [])
                    Text(([CommentDates.ago(comment.created, now: context.date)] + states).joined(separator: ", "))
                        .font(ThemeFont.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .help(CommentDates.written(comment.created))
                }
            }
            .padding(.horizontal, Theme.panelPad)
            .padding(.vertical, Theme.space8)
            .background(isOpen || hovering ? Theme.fillHighlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hovering {
                // On the lit row itself, each lit a step further under the
                // pointer (the user's request: never darker than the row).
                HStack(spacing: 0) {
                    IconButton(icon: comment.isResolved ? .eye : .check, help: comment.isResolved ? "Reopen" : "Resolve",
                               hoverFill: Theme.fillHighlightStrong) {
                        controller.setCommentResolved(comment.id, !comment.isResolved)
                    }
                    IconButton(icon: .trash, help: "Delete", hoverFill: Theme.fillHighlightStrong) {
                        controller.deleteComment(comment.id)
                    }
                }
                .padding(.trailing, Theme.space6)
                .padding(.top, Theme.space4)
            }
        }
        // Over the row and its buttons together: on the row alone, the
        // buttons lying over it took the pointer away from it, so they went
        // the moment the pointer reached them (the user's report, 14
        // December 2026).
        .onHover { hovering = $0 }
    }
}
