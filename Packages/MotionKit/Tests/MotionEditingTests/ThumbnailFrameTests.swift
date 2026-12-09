import Foundation
import Testing
import MotionModel
@testable import MotionEditing

/// The frame chosen for the home screen's picture: set by a command, kept
/// in the file only when chosen, and undone like any change.
@Suite struct ThumbnailFrameTests {
    @Test @MainActor func theFrameIsSetUndoneAndKeptInTheFile() throws {
        let undo = UndoManager()
        let store = ProjectStore(project: Project(), undoManager: undo)
        #expect(store.project.thumbnailTime == nil)
        // A file with none chosen does not mention it.
        #expect(!String(decoding: try ProjectFormat.encode(store.project), as: UTF8.self).contains("thumbnailTime"))

        try store.perform(.setThumbnailTime(1.5))
        #expect(store.project.thumbnailTime == 1.5)
        let read = try ProjectFormat.decode(try ProjectFormat.encode(store.project))
        #expect(read.thumbnailTime == 1.5)

        undo.undo()
        #expect(store.project.thumbnailTime == nil)
    }

    @Test @MainActor func aMomentBeforeTheStartIsRefused() {
        let store = ProjectStore(project: Project(), undoManager: UndoManager())
        #expect(throws: (any Error).self) { try store.perform(.setThumbnailTime(-1)) }
        #expect(throws: (any Error).self) { try store.perform(.setThumbnailTime(.nan)) }
    }
}
