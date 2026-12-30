import Foundation

/// Masks as Figma has them (4 October 2026): a layer marked `isMask` masks
/// the layers in front of it in the same group or frame, up to the next
/// mask.
extension Project {
    /// Every layer that is a mask.
    public var maskIDs: Set<UUID> {
        var out = Set<UUID>()
        forEachLayer { if $0.isMask { out.insert($0.id) } }
        return out
    }

    /// Whether any layer still carries a mask the way older projects kept
    /// them, for `Masks.convertingLegacy`.
    public var hasLegacyMasks: Bool {
        var found = false
        forEachLayer { if $0.legacyMask != nil { found = true } }
        return found
    }

    /// The mask over a layer: the nearest one behind it in its group or
    /// frame. Nil for a mask itself.
    public func mask(over id: UUID) -> Layer? {
        guard let at = location(of: id) else { return nil }
        let siblings = at.parentID.map { layer(withID: $0)?.children ?? [] } ?? layers
        guard siblings.indices.contains(at.index), !siblings[at.index].isMask else { return nil }
        return siblings[..<at.index].last { $0.isMask }
    }

    /// Whether any layer shows on one surface of the object masking it,
    /// which a Twine before format 18 would drop without a word.
    public var hasMaskSurfaces: Bool {
        var found = false
        forEachLayer { if $0.maskSurface != nil { found = true } }
        return found
    }
}

extension Layer {
    /// Whether the layer can be a mask: it draws by itself. A group draws
    /// only through its children, which a mask cannot, and a sound draws
    /// nothing.
    public var canMask: Bool {
        switch content {
        case .shape, .text, .video, .model: true
        case .group, .audio: false
        }
    }
}
