import Foundation

/// Guides (23 December 2026): layers seen on the canvas and left out of what
/// the project makes. Whatever draws, or sounds, a project for anyone but the
/// person working on it does so from `withoutGuides`.
extension Project {
    public var hasGuides: Bool {
        var found = false
        forEachLayer { if $0.isGuide { found = true } }
        return found
    }

    /// The project as it is made: without its guides, what is inside them,
    /// or their actions.
    public var withoutGuides: Project {
        guard hasGuides else { return self }
        var gone: Set<UUID> = []
        func kept(_ layers: [Layer]) -> [Layer] {
            layers.compactMap { layer in
                if layer.isGuide {
                    note(layer)
                    return nil
                }
                guard layer.isGroup else { return layer }
                var l = layer
                l.children = kept(layer.children)
                return l
            }
        }
        func note(_ layer: Layer) {
            gone.insert(layer.id)
            for child in layer.children { note(child) }
        }
        var made = self
        made.layers = kept(layers)
        made.actions.removeAll { gone.contains($0.targetLayerID) }
        return made
    }
}
