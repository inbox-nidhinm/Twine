import Foundation
import MotionModel
import MotionEvaluation

/// A sound's or a video's level, bar by bar (18 December 2026, the user's
/// request). A layer holds one level and each of its Play bars may hold one
/// of its own (`PlayAction.volume`), so a bar duplicated in the timeline,
/// which stays on its layer, can be turned up or down without the others
/// following. While a layer's bars are all heard alike the level is the
/// layer's and no bar holds one (`setting` keeps it so), so a sound with one
/// bar is as it always was.
public enum SoundLevels {
    /// The level a Play bar is heard at, before any Volume action; nil for
    /// anything that is not a Play on a sound or video.
    public static func level(of action: Action, in project: Project) -> Double? {
        guard case .play(let play) = action.spec, let layer = project.layer(withID: action.targetLayerID),
              layer.content.sound != nil else { return nil }
        return soundLevel(of: play, on: layer)
    }

    /// What a layer's own slider shows: the level its bars share, or the
    /// layer's own while they differ.
    public static func level(of layer: Layer, in project: Project) -> Double? {
        guard let sound = layer.content.sound else { return nil }
        let levels = Set(bars(of: layer.id, in: project).compactMap { level(of: $0, in: project) })
        if levels.count == 1, let shared = levels.first { return shared }
        return min(max(sound.volume, 0), 1)
    }

    /// Sets the level of the bars in `ids`, and brings back a sound muted
    /// before. Only the bars named change; a layer whose bars are all heard
    /// alike afterwards takes that level itself and its bars let go of
    /// their own. Nil when none of them is a sound's bar.
    public static func setting(_ level: Double, onBars ids: Set<UUID>, in project: Project) -> EditorCommand? {
        let level = min(max(level, 0), 1)
        let chosen = project.actions.filter { ids.contains($0.id) && $0.isPlay }
        var layers: [Layer] = []
        var actions: [Action] = []
        for id in Set(chosen.map(\.targetLayerID)).sorted(by: { $0.precedes($1) }) {
            guard let layer = project.layer(withID: id), let sound = layer.content.sound else { continue }
            let all = bars(of: id, in: project)
            // What each bar will be heard at.
            let heard = all.map { bar -> Double in
                guard !ids.contains(bar.id), case .play(let play) = bar.spec else { return level }
                return soundLevel(of: play, on: layer)
            }
            let alike = Set(heard).count == 1
            var changed = layer
            changed.content = layer.content.withSound(volume: alike ? level : sound.volume, isMuted: false)
            if changed != layer { layers.append(changed) }
            for bar in all where alike || ids.contains(bar.id) {
                guard case .play(var play) = bar.spec else { continue }
                play.volume = alike ? nil : level
                var changed = bar
                changed.spec = .play(play)
                if changed != bar { actions.append(changed) }
            }
        }
        guard !chosen.isEmpty else { return nil }
        var commands: [EditorCommand] = []
        if !layers.isEmpty { commands.append(.updateLayers(layers)) }
        if !actions.isEmpty { commands.append(.updateActions(actions)) }
        return .batch(commands, name: "Volume")
    }

    /// Sets a layer's level, for every one of its bars: they let go of
    /// their own. Nil when the layer makes no sound.
    public static func setting(_ level: Double, onLayer id: UUID, in project: Project) -> EditorCommand? {
        guard let layer = project.layer(withID: id), layer.content.sound != nil else { return nil }
        let all = bars(of: id, in: project)
        guard !all.isEmpty else {
            var changed = layer
            changed.content = layer.content.withSound(volume: min(max(level, 0), 1), isMuted: false)
            return .batch([.updateLayers([changed])], name: "Volume")
        }
        return setting(level, onBars: Set(all.map(\.id)), in: project)
    }

    private static func bars(of layer: UUID, in project: Project) -> [Action] {
        project.actions.filter { $0.targetLayerID == layer && $0.isPlay }
    }
}
