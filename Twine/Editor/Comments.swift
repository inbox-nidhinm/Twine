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
    /// "Just now" under a minute, then "2 minutes ago", "3 hours ago".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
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

/// The card an open pin shows beside it on the canvas: how long ago the
/// comment was written, Resolve, Delete and Close, and its words, which can
/// be edited where they are. For a comment being written, a box for its
/// words with Post and Close: Return posts it, Close and Escape drop it.
struct CommentCard: View {
    let controller: EditorController
    @Bindable var editor: EditorModel
    /// Puts the card away, adding a comment being written if it has words.
    let close: () -> Void
    /// The card changed size, so the canvas places it again.
    let resized: () -> Void

    var body: some View {
        Group {
            if let draft = editor.commentDraft {
                DraftComment(editor: editor, post: close, drop: {
                    editor.commentDraft = nil
                    close()
                })
                .id(draft.id)
            } else if let id = editor.openComment, let comment = controller.project.comments.first(where: { $0.id == id }) {
                OpenComment(comment: comment, controller: controller, close: close)
                    .id(comment.id)
            }
        }
        .frame(width: Theme.commentCardWidth)
        .floatingPanel(corner: Theme.radiusMenu)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            DispatchQueue.main.async { resized() }
        }
    }
}

/// A comment being written: its box takes the keyboard as it appears.
private struct DraftComment: View {
    @Bindable var editor: EditorModel
    let post: () -> Void
    let drop: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.space4) {
            TextField("Add a comment", text: Binding(get: { editor.commentDraft?.text ?? "" },
                                                     set: { editor.commentDraft?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1...8)
                .focused($focused)
                .padding(.vertical, Theme.space5)
                .onSubmit(post)
                .onExitCommand(perform: drop)
            IconButton(icon: .arrowUp, help: "Post (Return)", action: post)
                .disabled((editor.commentDraft?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            IconButton(icon: .close, help: "Close (Esc)", action: drop)
        }
        .padding(.leading, Theme.space10)
        .padding(.trailing, Theme.space4)
        .padding(.vertical, Theme.space4)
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
        VStack(alignment: .leading, spacing: Theme.space4) {
            HStack(spacing: Theme.space2) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(CommentDates.ago(comment.created, now: context.date))
                        .font(ThemeFont.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .help(CommentDates.written(comment.created))
                }
                Spacer(minLength: Theme.space4)
                IconButton(icon: .check, help: "Resolve") { controller.setCommentResolved(comment.id, true) }
                IconButton(icon: .trash, help: "Delete") { controller.deleteComment(comment.id) }
                IconButton(icon: .close, help: "Close (Esc)", action: close)
            }
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1...12)
                .focused($focused)
                .onAppear { draft = comment.text }
                .onChange(of: comment.text) { _, now in if !focused { draft = now } }
                .onSubmit { controller.setCommentText(comment.id, draft) }
                .onChange(of: focused) { _, now in if !now { controller.setCommentText(comment.id, draft) } }
                .onExitCommand(perform: close)
                .padding(.bottom, Theme.space6)
        }
        .padding(.leading, Theme.space10)
        .padding(.trailing, Theme.space4)
        .padding(.top, Theme.space4)
        .onDisappear { controller.setCommentText(comment.id, draft) }
    }
}

// MARK: The list

/// The right panel while the Comment tool is in hand: every comment, newest
/// first, each with its words, its moment on the timeline and when it was
/// written. A click goes to it. Resolved ones are greyed; one whose frame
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
            HStack(alignment: .top, spacing: Theme.space8) {
                Circle()
                    .fill(comment.isResolved ? Theme.inkTertiary : Theme.comment)
                    .frame(width: Theme.commentDot, height: Theme.commentDot)
                    .padding(.top, Theme.space4)
                VStack(alignment: .leading, spacing: Theme.space3) {
                    Text(comment.text)
                        .font(ThemeFont.label)
                        .foregroundStyle(comment.isResolved ? Theme.inkTertiary : Theme.inkPrimary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: Theme.space6) {
                        Text(controller.commentTime(comment))
                            .monospacedDigit()
                        Text(CommentDates.written(comment.created))
                    }
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
                    let states = (frameGone ? ["Frame deleted"] : []) + (comment.isResolved ? ["Resolved"] : [])
                    if !states.isEmpty {
                        Text(states.joined(separator: ", "))
                            .font(ThemeFont.caption)
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, Theme.panelPad)
            .padding(.vertical, Theme.space8)
            .background(isOpen || hovering ? Theme.fillHighlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: .topTrailing) {
            if hovering {
                HStack(spacing: 0) {
                    IconButton(icon: comment.isResolved ? .eye : .check, help: comment.isResolved ? "Reopen" : "Resolve") {
                        controller.setCommentResolved(comment.id, !comment.isResolved)
                    }
                    IconButton(icon: .trash, help: "Delete") { controller.deleteComment(comment.id) }
                }
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl).fill(Theme.surfaceSunken))
                .padding(.trailing, Theme.space6)
                .padding(.top, Theme.space4)
            }
        }
    }
}
