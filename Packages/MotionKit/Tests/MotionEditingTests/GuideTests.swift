import Foundation
import MotionEvaluation
import MotionModel
import Testing
@testable import MotionEditing

/// Layers seen on the canvas and left out of what the project makes.
struct GuideTests {
    private func box(_ name: String, guide: Bool = false) -> Layer {
        var l = LayerFactory.shape(.rectangle, in: Box(minX: 0, minY: 0, maxX: 10, maxY: 10), name: name)
        l.isGuide = guide
        return l
    }

    private func version(_ data: Data) throws -> Int? {
        (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["formatVersion"] as? Int
    }

    @Test func aGuideShowsOnTheCanvasAndIsLeftOutOfTheRest() {
        let guide = box("Footage", guide: true), title = box("Title")
        let move = Action(target: guide.id, start: 0, duration: 1, spec: .opacity(OpacityAction(end: 0)))
        let fade = Action(target: title.id, start: 0, duration: 1, spec: .opacity(OpacityAction(end: 0)))
        let project = Project(layers: [guide, title], actions: [move, fade])
        #expect(evaluate(project, at: 0).layers.map(\.id) == [guide.id, title.id])
        let made = project.withoutGuides
        #expect(made.layers.map(\.id) == [title.id])
        #expect(made.actions.map(\.id) == [fade.id])
        #expect(evaluate(made, at: 0).layers.map(\.id) == [title.id])
    }

    @Test func aGuideInsideAGroupGoesAndAGroupTakesWhatIsInsideIt() {
        let inner = box("Guide", guide: true), kept = box("Kept"), held = box("Held")
        let group = LayerFactory.group(in: Box(minX: 0, minY: 0, maxX: 10, maxY: 10), children: [inner, kept], name: "Group")
        var guides = LayerFactory.group(in: Box(minX: 0, minY: 0, maxX: 10, maxY: 10), children: [held], name: "Guides")
        guides.isGuide = true
        let action = Action(target: held.id, start: 0, duration: 1, spec: .opacity(OpacityAction(end: 0)))
        let made = Project(layers: [group, guides], actions: [action]).withoutGuides
        #expect(made.layers.map(\.id) == [group.id])
        #expect(made.layers[0].children.map(\.id) == [kept.id])
        #expect(made.actions.isEmpty)
    }

    @Test func aGuideMakesNoSound() {
        let media = UUID()
        var sound = Layer(name: "Sound", content: .audio(AudioContent(mediaID: media)), size: Size2(0, 0), position: .zero)
        sound.isGuide = true
        let asset = MediaAsset(id: media, kind: .audio, fileName: "a.wav", originalName: "a.wav", contentHash: "a", duration: 2, hasAudio: true)
        let project = MediaPlays.withPlayBars(Project(layers: [sound], media: [asset]))
        #expect(audioClips(project).count == 1)
        #expect(audioClips(project.withoutGuides).isEmpty)
    }

    @Test func onlyAFileWithAGuideNeedsTheNewerTwine() throws {
        var project = Project(layers: [box("Title")])
        #expect(try version(ProjectFormat.encode(project)) == 15)
        #expect(!String(decoding: try ProjectFormat.encode(project), as: UTF8.self).contains("isGuide"))
        project.layers[0].isGuide = true
        let data = try ProjectFormat.encode(project)
        #expect(try version(data) == ProjectFormat.currentVersion)
        #expect(try ProjectFormat.decode(data).layers[0].isGuide)
    }

    @Test func theCommandTurnsGuidesOnAndOffButNeverAMask() throws {
        var mask = box("Mask")
        mask.isMask = true
        let title = box("Title")
        var project = Project(layers: [mask, title])
        try EditorCommand.setGuide([mask.id, title.id], true).apply(to: &project)
        #expect(project.layers.map(\.isGuide) == [false, true])
        #expect(EditorCommand.setGuide([title.id], true).actionName == "Use as Guide")
        // A guide made a mask stops being one.
        try Masking.useAsMask([title.id], in: project).apply(to: &project)
        #expect(project.layers[1].isMask && !project.layers[1].isGuide)
        project.layers[1].isMask = false
        try EditorCommand.setGuide([title.id], true).apply(to: &project)
        try EditorCommand.setGuide([title.id], false).apply(to: &project)
        #expect(!project.hasGuides)
    }
}
