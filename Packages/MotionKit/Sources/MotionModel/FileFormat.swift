import Foundation

/// The on-disk shape of a project.
///
/// A `.twine` file is a folder that Finder shows as one file:
///
///     Name.twine/
///         document.json      the project, with its format version
///         media/             every imported file, named by asset id
///         thumbnail.png      for the home screen, written when there is a renderer
///
/// `document.json` is `{ "formatVersion": n, "project": { ... } }`. The version
/// is read on its own first, so a file from an older build can be migrated
/// step by step before it is decoded, and a file from a newer build is refused
/// rather than half-read.
public enum ProjectFormat {
    /// Bump this, and add a migration from the previous version, whenever a
    /// change to the model would make an older file fail to decode or mean
    /// something different.
    ///
    /// 2 replaced keyframes with actions (September 2026). 3 made pictures
    /// fills on rectangles, as Figma has them, rather than layers of their
    /// own (September 2026). 4 added angular gradients (October 2026),
    /// which an older Twine cannot read; nothing older needs changing. 5
    /// made masks Figma's (a layer marked as a mask masks those in front of
    /// it), which an older Twine would read as no masks at all; older masks
    /// are read as they were and converted once the project opens. 6 added
    /// frames in 3D and Z (October 2026), which an older Twine would draw
    /// flat; nothing older needs changing. 7 added templates (October
    /// 2026), which an older Twine would draw as empty frames. 8 added the
    /// Template Setting action (October 2026), which an older Twine cannot
    /// read; nothing older needs changing. 9 made a template's slots its
    /// frame's children (October 2026): older slot lists are read and
    /// turned into children as the project opens. 10 added the Glass effect
    /// and action (October 2026), which an older Twine cannot read; nothing
    /// older needs changing. 11 added the Z-Index action (November 2026),
    /// which an older Twine cannot read; nothing older needs changing. 12
    /// added the Charcoal Hatching effect (December 2026), which an older
    /// Twine cannot read; nothing older needs changing. 13 added the
    /// Posterize Time effect (December 2026), which an older Twine cannot
    /// read; nothing older needs changing. 14 made Posterize Time an action
    /// (December 2026): an older Twine cannot read it, and each layer's
    /// effect becomes a bar over the whole composition (`PosterizeMigration`).
    /// 15 added comments (December 2026), which an older Twine would drop
    /// without a word on its next save; nothing older needs changing. 16
    /// added guides (December 2026), which an older Twine would draw as part
    /// of the picture; nothing older needs changing. A project without one
    /// is still written as 15, which the Twine before it opens. 17 added 3D
    /// objects (December 2026), which an older Twine cannot read; a project
    /// without one is written as before. 18 added masking by one surface of
    /// an object (December 2026), which an older Twine would drop on its
    /// next save; again only a project with one is written as 18.
    public static let currentVersion = 18
    static let versionWithoutMaskSurfaces = 17
    static let versionWithoutModels = 16
    static let versionWithoutGuides = 15
    /// Files older than this are refused with a plain message rather than
    /// migrated: nothing made before actions carries over meaningfully.
    public static let oldestReadableVersion = 2

    public static let documentFileName = "document.json"
    public static let mediaFolderName = "media"
    public static let thumbnailFileName = "thumbnail.png"
    public static let fileExtension = "twine"
    public static let typeIdentifier = "com.nidhin.twine.project"
    /// Every ending a project can have.
    public static let readableExtensions = [fileExtension]

    public static func encode(_ project: Project) throws -> Data {
        let encoder = JSONEncoder()
        // Sorted, so the same project is always the same bytes, and on one
        // line (11 December 2026). Indented, as it was, most of a deeply
        // nested project's file was the spaces before each line: 60 MB on
        // disk for 4.5 MB of project, written again after every change.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Envelope(formatVersion: version(for: project), project: project))
    }

    /// The oldest format that holds everything in `project`.
    static func version(for project: Project) -> Int {
        project.hasModels ? (project.hasMaskSurfaces ? currentVersion : versionWithoutMaskSurfaces) : project.hasGuides ? versionWithoutModels : versionWithoutGuides
    }

    public static func decode(_ data: Data, migrator: FormatMigrator = .standard) throws -> Project {
        let probe: VersionProbe
        do {
            probe = try JSONDecoder().decode(VersionProbe.self, from: data)
        } catch {
            throw ProjectFileError.unreadable(error.localizedDescription)
        }
        if probe.formatVersion > currentVersion {
            throw ProjectFileError.newerVersion(probe.formatVersion)
        }
        if probe.formatVersion < oldestReadableVersion {
            throw ProjectFileError.olderVersion(probe.formatVersion)
        }

        // Numbers past what Twine can draw are brought back before anything
        // reads them, migrations included, and the rest is held in range
        // after (`FileSafety`), since a file can come from anyone.
        var body = FileSafety.numbersHeld(data)
        // One without guides needs nothing done, and is most files.
        if probe.formatVersion < versionWithoutGuides {
            body = try migrator.migrate(body, from: probe.formatVersion, to: currentVersion)
        }
        do {
            return try JSONDecoder().decode(Envelope.self, from: body).project.heldInRange()
        } catch {
            throw ProjectFileError.unreadable(error.localizedDescription)
        }
    }

    private struct Envelope: Codable {
        var formatVersion: Int
        var project: Project
    }

    private struct VersionProbe: Decodable {
        var formatVersion: Int
    }
}

public enum ProjectFileError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case newerVersion(Int)
    case olderVersion(Int)
    case missingMigration(from: Int)
    case missingDocument

    public var errorDescription: String? {
        switch self {
        case .unreadable(let why): return "The project could not be read. \(why)"
        case .newerVersion: return "This project was saved by a newer version of Twine."
        case .olderVersion: return "This project was made with an earlier version of Twine, before animation moved to actions, and can no longer be opened."
        case .missingMigration(let v): return "Projects saved in format \(v) cannot be opened by this version."
        case .missingDocument: return "The project is missing its document.json."
        }
    }

    /// The open panel's alert heads itself "could not be opened" and shows
    /// this underneath, so the reason goes here too.
    public var failureReason: String? { errorDescription }
}

/// Upgrades the JSON of an older file one version at a time.
///
/// A migration works on the raw JSON rather than on model types, because the
/// model types only know the current shape. Each step receives the whole
/// document object (with `formatVersion` and `project`) at version `n` and
/// must leave it valid at version `n + 1`; the migrator updates the version
/// number itself.
public struct FormatMigrator: Sendable {
    public typealias Step = @Sendable (inout [String: Any]) throws -> Void

    /// Keyed by the version each step upgrades from.
    public var steps: [Int: Step]

    public init(steps: [Int: Step]) {
        self.steps = steps
    }

    /// Version 2 is the oldest format still read.
    public static let standard = FormatMigrator(steps: [2: PictureMigration.step, 3: { _ in }, 4: { _ in }, 5: { _ in }, 6: { _ in }, 7: { _ in }, 8: { _ in }, 9: { _ in }, 10: { _ in }, 11: { _ in }, 12: { _ in }, 13: PosterizeMigration.step, 14: { _ in }, 15: { _ in }, 16: { _ in }, 17: { _ in }])

    public func migrate(_ data: Data, from old: Int, to new: Int) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProjectFileError.unreadable("The document is not a JSON object.")
        }
        for version in old..<new {
            guard let step = steps[version] else { throw ProjectFileError.missingMigration(from: version) }
            try step(&object)
            object["formatVersion"] = version + 1
        }
        return try JSONSerialization.data(withJSONObject: object)
    }
}

/// Format 2 to 3: every picture layer becomes a rectangle filled with its
/// picture, keeping its id, name, box, transform, effects and mask, so its
/// actions and anything masked by it carry on as before. A picture that
/// filled its box keeps filling it; one stretched out of its own shape
/// keeps its stretch, as a crop of the whole box.
enum PictureMigration {
    static let step: FormatMigrator.Step = { document in
        guard var project = document["project"] as? [String: Any] else { return }
        var sizes: [String: (Double, Double)] = [:]
        for asset in project["media"] as? [[String: Any]] ?? [] {
            if let id = asset["id"] as? String, let w = number(asset["pixelWidth"]), let h = number(asset["pixelHeight"]) {
                sizes[id] = (w, h)
            }
        }
        if let layers = project["layers"] as? [[String: Any]] {
            project["layers"] = try layers.map { try convert($0, sizes: sizes) }
        }
        document["project"] = project
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func convert(_ layer: [String: Any], sizes: [String: (Double, Double)]) throws -> [String: Any] {
        guard var content = layer["content"] as? [String: Any], let type = content["type"] as? String else { return layer }
        var layer = layer
        if type == "group", var group = content["group"] as? [String: Any],
           let children = group["children"] as? [[String: Any]] {
            group["children"] = try children.map { try convert($0, sizes: sizes) }
            content["group"] = group
            layer["content"] = content
            return layer
        }
        guard type == "image", let image = content["image"] as? [String: Any],
              let idText = image["mediaID"] as? String, let mediaID = UUID(uuidString: idText) else { return layer }
        var paint = ImagePaint(mediaID: mediaID)
        let box = layer["size"] as? [String: Any]
        if let w = number(box?["width"]), let h = number(box?["height"]), w > 0, h > 0,
           let (pw, ph) = sizes[idText], pw > 0, ph > 0, abs(w / h - pw / ph) > 0.005 * (pw / ph) {
            paint.mode = .crop
        }
        let shape = ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .image(paint))])
        let encoded = try JSONEncoder().encode(shape)
        guard let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return layer }
        layer["content"] = ["type": "shape", "shape": object]
        return layer
    }
}

/// Format 13 to 14: Posterize Time was a layer effect for a day (7 December
/// 2026) and is now an action. Each one becomes a Posterize Time bar on its
/// layer over the whole composition, at its rate, switched on or off as the
/// effect was; the effect goes. The first of a layer's effects counted, so
/// the bars are ranked to let the first win, as the later row does.
enum PosterizeMigration {
    static let step: FormatMigrator.Step = { document in
        guard var project = document["project"] as? [String: Any] else { return }
        let length = (project["composition"] as? [String: Any])?["duration"] as? Double ?? 5
        var actions = project["actions"] as? [[String: Any]] ?? []
        var lastRow: [String: Int] = [:]
        for action in actions {
            guard let target = action["targetLayerID"] as? String else { continue }
            lastRow[target] = max(lastRow[target] ?? -1, action["rowOrder"] as? Int ?? 0)
        }
        func convert(_ layers: [[String: Any]]) -> [[String: Any]] {
            layers.map { layer in
                var l = layer
                if let effects = l["effects"] as? [[String: Any]] {
                    var posterizes: [(rate: Double, on: Bool)] = []
                    l["effects"] = effects.filter { effect in
                        guard let kind = effect["kind"] as? [String: Any], kind["type"] as? String == "posterizeTime" else { return true }
                        let rate = (kind["posterizeTime"] as? [String: Any])?["rate"] as? Double ?? 12
                        posterizes.append((rate, effect["isEnabled"] as? Bool ?? true))
                        return false
                    }
                    if let id = l["id"] as? String, let target = UUID(uuidString: id) {
                        for p in posterizes.reversed() {
                            let row = (lastRow[id] ?? -1) + 1
                            lastRow[id] = row
                            let action = Action(target: target, start: 0, duration: length, easing: .linear, isEnabled: p.on,
                                                rowOrder: row, spec: .posterizeTime(PosterizeTime(rate: p.rate)))
                            if let data = try? JSONEncoder().encode(action),
                               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                actions.append(object)
                            }
                        }
                    }
                }
                if var content = l["content"] as? [String: Any], var group = content["group"] as? [String: Any],
                   let children = group["children"] as? [[String: Any]] {
                    group["children"] = convert(children)
                    content["group"] = group
                    l["content"] = content
                }
                return l
            }
        }
        project["layers"] = convert(project["layers"] as? [[String: Any]] ?? [])
        project["actions"] = actions
        document["project"] = project
    }
}
