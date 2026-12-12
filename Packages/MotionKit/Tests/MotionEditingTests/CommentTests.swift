import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionEditing

/// Comments: added, edited, resolved and deleted by commands, each undone
/// like any change, kept in the file only when there are some, and left
/// alone when the frame they sit in goes.
@Suite struct CommentTests {
    @Test @MainActor func aCommentIsAddedEditedAndDeletedWithUndo() throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let store = ProjectStore(project: Project(), undoManager: undo)
        #expect(!String(decoding: try ProjectFormat.encode(store.project), as: UTF8.self).contains("comments"))

        let comment = Comment(text: "Slower here", time: 1.5, point: Vec2(40, 60), stroke: [Vec2(0, 0), Vec2(40, 60)])
        undo.beginUndoGrouping()
        try store.perform(.addComment(comment))
        undo.endUndoGrouping()
        #expect(store.project.comments == [comment])

        var resolved = comment
        resolved.isResolved = true
        resolved.text = "Slower here, by half"
        undo.beginUndoGrouping()
        try store.perform(.updateComments([resolved]))
        undo.endUndoGrouping()
        #expect(EditorCommand.updateComments([resolved]).actionName == "Resolve Comment")
        #expect(store.project.comments.first?.isResolved == true)

        let read = try ProjectFormat.decode(try ProjectFormat.encode(store.project))
        #expect(read.comments == [resolved])

        undo.beginUndoGrouping()
        try store.perform(.deleteComments([comment.id]))
        undo.endUndoGrouping()
        #expect(store.project.comments.isEmpty)

        undo.undo()
        #expect(store.project.comments == [resolved])
        undo.undo()
        #expect(store.project.comments == [comment])
        undo.undo()
        #expect(store.project.comments.isEmpty)
    }

    @Test @MainActor func aRepeatedIdOrAMissingCommentIsRefused() throws {
        let store = ProjectStore(project: Project(), undoManager: UndoManager())
        let comment = Comment(text: "A", time: 0, point: .zero)
        try store.perform(.addComment(comment))
        #expect(throws: (any Error).self) { try store.perform(.addComment(comment)) }
        #expect(throws: (any Error).self) { try store.perform(.updateComments([Comment(text: "B", time: 0, point: .zero)])) }
        #expect(throws: (any Error).self) { try store.perform(.addComment(Comment(text: "C", time: .nan, point: .zero))) }
    }

    @Test @MainActor func aCommentOutlivesItsFrame() throws {
        let frame = LayerFactory.frame(in: Box(origin: Vec2(0, 0), size: Size2(100, 100)), name: "Frame")
        let comment = Comment(text: "Here", time: 0, frameID: frame.id, point: Vec2(10, 10))
        let store = ProjectStore(project: Project(layers: [frame], comments: [comment]), undoManager: UndoManager())
        try store.perform(.deleteLayers([frame.id]))
        #expect(store.project.comments == [comment])
    }

    @Test func theFrameItIsAtFollowsTheRate() {
        let comment = Comment(text: "A", time: FrameRate.fps30.time(ofFrame: 45), point: .zero)
        #expect(comment.isAt(1.5, rate: .fps30))
        #expect(comment.isAt(1.51, rate: .fps30))
        #expect(!comment.isAt(1.54, rate: .fps30))
        #expect(!comment.isAt(1.49, rate: .fps30))
    }

    @Test func theListIsNewestFirst() {
        let old = Comment(text: "Old", time: 0, created: Date(timeIntervalSince1970: 100), point: .zero)
        let new = Comment(text: "New", time: 0, created: Date(timeIntervalSince1970: 200), point: .zero)
        #expect(Project(comments: [old, new]).commentsNewestFirst.map(\.text) == ["New", "Old"])
    }

    @Test func aFileWithNumbersPastDrawingKeepsItsCommentsInRange() throws {
        var project = Project(comments: [Comment(text: "A", time: -4, point: Vec2(1, 2))])
        project = project.heldInRange()
        #expect(project.comments.first?.time == 0)
    }
}
