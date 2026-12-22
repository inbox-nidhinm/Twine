import Foundation
import MotionModel

/// A project as it opens, from its file: read, brought up to date, and put
/// right where an older Twine left something out. Twine's documents and
/// Thread's Twine clips both open through this, so a project looks the same
/// in both.
public enum ProjectOpening {
    /// The project in `data`, a package's `document.json`.
    ///
    /// Older templates' slot lists become their frames' children first, so no
    /// Play bar is given to a slot's video. A sound or video that lost its
    /// Play bar gets one back, so it shows in the timeline, and an older
    /// Typewriter types rather than fades. Masks kept the old way become mask
    /// groups (`MaskConversion`). The file changes only when next saved.
    public static func project(from data: Data) throws -> Project {
        MaskConversion.converted(Presets.withTypewriters(MediaPlays.withPlayBars(
            TemplateSlots.converted(try ProjectFormat.decode(data)))))
    }
}
