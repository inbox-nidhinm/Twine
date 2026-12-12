import Testing
import Foundation
import MotionModel
import MotionEditing
import MotionEvaluation
@testable import MotionAgent

/// Comments through the AI tools: one left in a frame sits in its space,
/// one outside is loose, and both are listed, changed and deleted.
@MainActor
struct CommentToolTests {
    private let tests = TwineAgentTests()

    @Test func aCommentGoesInTheFrameUnderItAndIsListedChangedAndDeleted() async throws {
        let frame = LayerFactory.frame(in: Box(origin: Vec2(100, 100), size: Size2(200, 200)), name: "Screen")
        let host = TestHost(Project(layers: [frame]))
        host.playhead = 1.5
        let agent = TwineAgent(host: host)

        let inside = try await tests.call(agent, "add_comment", ["text": "Slower", "x": 150, "y": 120])
        let loose = try await tests.call(agent, "add_comment", ["text": "Logo here", "x": 10, "y": 10, "time": 0])
        let comments = try #require(host.store?.project.comments)
        #expect(comments.count == 2)
        #expect(comments[0].frameID == frame.id && comments[0].point == Vec2(50, 20) && comments[0].time == 1.5)
        #expect(comments[1].frameID == nil && comments[1].point == Vec2(10, 10) && comments[1].time == 0)
        #expect(inside["frame_id"]?.string == frame.id.uuidString)
        #expect(loose["frame_id"] == nil)

        let outline = try await tests.call(agent, "get_project")
        #expect(outline["comments"]?.array?.count == 2)
        // A frame's outline gives the comments pinned in it; half an outline gives none.
        let framed = try await tests.call(agent, "get_project", ["parent_id": .string(frame.id.uuidString)])
        #expect(framed["comments"]?.array?.map { $0["text"]?.string } == ["Slower"])
        let layersOnly = try await tests.call(agent, "get_project", ["include": "layers"])
        #expect(layersOnly["comments"] == nil)

        let id = try #require(inside["id"]?.string)
        let resolved = try await tests.call(agent, "update_comment", ["id": .string(id), "resolved": true])
        #expect(resolved["resolved"] == .bool(true))
        #expect(host.store?.project.comments.first?.isResolved == true)

        _ = try await tests.call(agent, "delete", ["comment_ids": [.string(id)]])
        #expect(host.store?.project.comments.map(\.text) == ["Logo here"])
        #expect(host.undo(redo: false) == "Delete Comments")

        let refused = await tests.refusal(agent, "add_comment", ["text": "  ", "x": 0, "y": 0])
        #expect(refused.contains("text"))
    }
}
