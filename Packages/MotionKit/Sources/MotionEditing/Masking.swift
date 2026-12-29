import Foundation
import MotionModel
import MotionEvaluation

/// Use as Mask and Remove Mask, as Figma has them (4 October 2026).
public enum Masking {
    public enum Refusal: Error, Equatable {
        /// The layer that would be the mask is a group or a sound, which
        /// cannot be drawn as one.
        case cannotMask(UUID)
        /// The layers are in different groups or frames.
        case apart
    }

    /// One layer becomes a mask where it is, masking the layers in front of
    /// it in its group or frame. Several, which must share a parent as for
    /// Group, go into a Mask group in their order, the one at the back
    /// becoming its mask; but when exactly one of them is a 3D object, that
    /// is the mask wherever it is, moved to the back. One undo step either way.
    public static func useAsMask(_ ids: [UUID], in project: Project) throws -> EditorCommand {
        let located = ids.compactMap { id in project.location(of: id).map { (id: id, at: $0) } }
        guard !located.isEmpty, located.count == ids.count else { throw EditorError.invalidValue }
        guard located.allSatisfy({ $0.at.parentID == located[0].at.parentID }) else { throw Refusal.apart }
        let back = mask(of: ids, in: project) ?? located[0].id
        guard var mask = project.layer(withID: back), mask.canMask else { throw Refusal.cannotMask(back) }
        if ids.count == 1 {
            mask.isMask = true
            mask.isGuide = false
            return .batch([.updateLayers([mask])], name: "Use as Mask")
        }
        let (grouping, _) = try Arrangement.group(ids, in: project, name: MaskConversion.groupName)
        // The mask as it is once grouped, moved into the group's space.
        var draft = project
        try grouping.apply(to: &draft)
        guard var grouped = draft.layer(withID: back) else { throw EditorError.notFound(back) }
        grouped.isMask = true
        grouped.isGuide = false
        var commands: [EditorCommand] = [grouping, .updateLayers([grouped])]
        // A mask covers what is in front of it, so an object in front goes
        // to the back of its new group.
        if let at = draft.location(of: back), at.index != 0 {
            commands.append(.moveLayers([back], parentID: at.parentID, index: 0))
        }
        return .batch(commands, name: "Use as Mask")
    }

    /// Which of `ids` becomes the mask: the only 3D object among several
    /// layers, else the one at the back.
    public static func mask(of ids: [UUID], in project: Project) -> UUID? {
        let objects = ids.filter { project.layer(withID: $0)?.model != nil }
        if objects.count == 1 { return objects[0] }
        return ids.compactMap { id in project.location(of: id).map { (id: id, index: $0.index) } }.min { $0.index < $1.index }?.id
    }

    /// The layer stops being a mask; its group stays, as in Figma.
    public static func removeMask(_ id: UUID, in project: Project) throws -> EditorCommand {
        guard var layer = project.layer(withID: id), layer.isMask else { throw EditorError.notFound(id) }
        layer.isMask = false
        return .batch([.updateLayers([layer])], name: "Remove Mask")
    }
}
