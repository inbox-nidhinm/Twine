import AppKit
import MotionModel
import MotionEditing
import MotionEvaluation
import MotionRendering

/// Draws again the pictures of projects saved when thumbnails were smaller
/// (10 December 2026, the user's request, after cards doubled in size and
/// `Thumbnail.longSide` went from 320 to 640): without it each project kept
/// a soft picture until it was next opened and saved, and opening them all
/// would have upset the Last opened order.
///
/// Nothing is opened: each project's file is read, its first frame drawn as
/// a save draws it, and only `thumbnail.png` in its package written, with
/// the date it had, so Last edited keeps its order too. It runs once a
/// launch, a project a turn of the main thread, and does nothing once every
/// picture is big enough.
extension Library {
    func sharpenThumbnails() {
        guard !Self.sharpening else { return }
        Self.sharpening = true
        let open = Set(NSDocumentController.shared.documents.compactMap { $0.fileURL?.standardizedFileURL })
        // The ones whose picture is smaller than a save would make it now.
        // Or whose picture is older than its last save: a project slow to
        // draw leaves its picture to be drawn as it closes, and one still
        // open in a tab when Twine quit never got there.
        func date(_ item: Item, _ name: String) -> Date? {
            (try? item.url.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
        }
        let stale = items.filter { item in
            guard !open.contains(item.url.standardizedFileURL), let image = item.thumbnail else { return false }
            let pixels = image.representations.map { max($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
            if pixels > 0 && Double(pixels) < Thumbnail.longSide - 1 { return true }
            guard let saved = date(item, ProjectFormat.documentFileName),
                  let drawn = date(item, ProjectFormat.thumbnailFileName) else { return false }
            return saved.timeIntervalSince(drawn) > 5
        }
        guard !stale.isEmpty else { return }
        Task { @MainActor in
            var changed = false
            for item in stale {
                // A turn of the main thread between each, so Home stays live.
                try? await Task.sleep(for: .milliseconds(20))
                // One opened meanwhile gets its picture from its own save.
                guard NSDocumentController.shared.document(for: item.url) == nil else { continue }
                if Self.redraw(item.url) {
                    forget(item.url)
                    changed = true
                }
            }
            if changed { refresh() }
        }
    }

    private static var sharpening = false

    /// Writes `url`'s picture again at today's size. False if it could not
    /// be read or drawn, when the old picture stays.
    private static func redraw(_ url: URL) -> Bool {
        guard let read = try? Creations.read(url) else { return false }
        // As opening the project reads it, so it draws as it would there.
        let project = MaskConversion.converted(Presets.withTypewriters(MediaPlays.withPlayBars(TemplateSlots.converted(read))))
        let folder = url.appendingPathComponent(ProjectFormat.mediaFolderName)
        let media = Dictionary(project.media.compactMap { asset in
            ProjectDocument.packageFile(asset.fileName, in: folder).map { (asset.id, $0) }
        }, uniquingKeysWith: { a, _ in a })
        let pictures = MediaLibrary(locate: { media[$0] }, followsTags: project.followsTags)
        guard let png = Thumbnail.png(of: project, pictures: pictures, media: media) else { return false }
        let file = url.appendingPathComponent(ProjectFormat.thumbnailFileName)
        let fm = FileManager.default
        // Its date is kept, or brought up to the project's last save if
        // that is later (so it is not taken for stale again): Home orders
        // by the later of the two, which stays what it was either way.
        func modified(_ url: URL) -> Date? { (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
        let date = [modified(file), modified(url.appendingPathComponent(ProjectFormat.documentFileName))].compactMap { $0 }.max()
        guard (try? png.write(to: file, options: .atomic)) != nil else { return false }
        if let date { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: file.path) }
        return true
    }
}
