import Foundation
import Testing
import MotionModel
import MotionEvaluation
@testable import MotionEditing

/// A sound's Play bars each heard at a level of their own (18 December
/// 2026): a bar duplicated in the timeline stays on its layer, whose one
/// level every copy used to share.
@Suite struct SoundLevelsTests {
    private let sound = MediaAsset(kind: .audio, fileName: "s.wav", originalName: "s.wav", contentHash: "h", duration: 10)

    private func soundLayer(volume: Double = 1, muted: Bool = false) -> Layer {
        Layer(name: "S", content: .audio(AudioContent(mediaID: sound.id, volume: volume, isMuted: muted)),
              size: Size2(0, 0), position: .zero)
    }

    private func play(_ layer: Layer, at start: Double, volume: Double? = nil) -> Action {
        Action(target: layer.id, start: start, duration: 1, spec: .play(PlayAction(volume: volume)))
    }

    private func project(_ layer: Layer, _ actions: [Action]) -> Project {
        Project(composition: Composition(width: 10, height: 10, frameRate: .fps30, duration: 10),
                layers: [layer], actions: actions, media: [sound])
    }

    private func own(_ id: UUID, in project: Project) -> Double? {
        guard case .play(let play) = project.actions.first(where: { $0.id == id })?.spec else { return nil }
        return play.volume
    }

    @Test func oneBarOfSeveralTakesALevelOfItsOwn() throws {
        let s = soundLayer(volume: 0.8)
        let a = play(s, at: 0), b = play(s, at: 2), c = play(s, at: 4)
        var p = project(s, [a, b, c])
        try #require(SoundLevels.setting(0.3, onBars: [b.id], in: p)).apply(to: &p)
        #expect(audioClips(p).map(\.volume) == [0.8, 0.3, 0.8])
        #expect(p.layers[0].content.sound?.volume == 0.8, "the layer keeps its own")
        #expect(SoundLevels.level(of: p.actions[1], in: p) == 0.3)
        #expect(SoundLevels.level(of: p.actions[0], in: p) == 0.8)
        // Its copy starts where it is and goes its own way after.
        let copy = try #require(ActionEditing.duplicates(of: [p.actions[1]], rate: .fps30).first)
        try EditorCommand.insertActions([copy]).apply(to: &p)
        try #require(SoundLevels.setting(0.6, onBars: [copy.id], in: p)).apply(to: &p)
        #expect(Set(audioClips(p).map(\.volume)) == [0.8, 0.3, 0.6])
        #expect(own(b.id, in: p) == 0.3)
    }

    @Test func aSoundWithOneBarKeepsItsLevelOnTheLayer() throws {
        let s = soundLayer()
        let a = play(s, at: 0)
        var p = project(s, [a])
        try #require(SoundLevels.setting(0.4, onBars: [a.id], in: p)).apply(to: &p)
        #expect(p.layers[0].content.sound?.volume == 0.4)
        #expect(own(a.id, in: p) == nil)
        #expect(audioClips(p).map(\.volume) == [0.4])
    }

    @Test func barsHeardAlikeGoBackToTheLayersLevel() throws {
        let s = soundLayer(volume: 1)
        let a = play(s, at: 0, volume: 0.5), b = play(s, at: 2)
        var p = project(s, [a, b])
        // The other bar brought to the same level: nothing differs any more.
        try #require(SoundLevels.setting(0.5, onBars: [b.id], in: p)).apply(to: &p)
        #expect(p.layers[0].content.sound?.volume == 0.5)
        #expect(own(a.id, in: p) == nil && own(b.id, in: p) == nil)
        #expect(audioClips(p).map(\.volume) == [0.5, 0.5])
    }

    @Test func theLayersSliderSetsEveryBar() throws {
        let s = soundLayer(volume: 1, muted: true)
        let a = play(s, at: 0, volume: 0.5), b = play(s, at: 2, volume: 0.2), c = play(s, at: 4)
        var p = project(s, [a, b, c])
        #expect(SoundLevels.level(of: s, in: p) == 1, "the layer's own while its bars differ")
        try #require(SoundLevels.setting(0.7, onLayer: s.id, in: p)).apply(to: &p)
        #expect(audioClips(p).map(\.volume) == [0.7, 0.7, 0.7])
        #expect(p.actions.allSatisfy { own($0.id, in: p) == nil })
        #expect(p.layers[0].content.sound?.isMuted == false, "moving the slider brings a muted sound back")
        #expect(SoundLevels.level(of: p.layers[0], in: p) == 0.7)
    }

    @Test func aFadeStartsFromEachBarsOwnLevel() throws {
        let s = soundLayer(volume: 1)
        let a = play(s, at: 0, volume: 0.4), b = play(s, at: 2)
        // A fade to nothing over the first bar's second half.
        let fade = Action(target: s.id, start: 0.5, duration: 0.5, easing: .linear, spec: .volume(VolumeAction(end: 0)))
        let clips = audioClips(project(s, [a, b, fade]))
        #expect(clips.count == 2)
        #expect(abs(clips[0].volume(at: 0.25) - 0.4) < 1e-9)
        #expect(abs(clips[0].volume(at: 0.75) - 0.2) < 0.01)
        #expect(abs(clips[1].volume(at: 0.25) - 1) < 1e-9)
    }

    @Test func aSilentBarLeavesTheOthersHeard() throws {
        let s = soundLayer(volume: 1)
        let a = play(s, at: 0, volume: 0), b = play(s, at: 2)
        let clips = audioClips(project(s, [a, b]))
        #expect(clips.map(\.start) == [2])
    }

    @Test func aBarsLevelIsLeftOutOfFilesUntilItHasOne() throws {
        let plain = String(decoding: try JSONEncoder().encode(PlayAction(trimStart: 1)), as: UTF8.self)
        #expect(!plain.contains("volume"))
        // A file from before bars had levels.
        let old = try JSONDecoder().decode(PlayAction.self, from: Data(#"{"trimStart":2}"#.utf8))
        #expect(old == PlayAction(trimStart: 2))
        let own = try JSONDecoder().decode(PlayAction.self, from: try JSONEncoder().encode(PlayAction(trimStart: 1, volume: 0.25)))
        #expect(own.volume == 0.25)
    }
}
