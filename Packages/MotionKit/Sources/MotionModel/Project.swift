import Foundation

/// Everything in one `.twine` file except the media bytes themselves.
public struct Project: Codable, Sendable, Equatable {
    public var composition: Composition
    /// Top-level layers, drawn in array order: the last one is in front. The
    /// layers panel shows them reversed, front at the top, as every design
    /// tool does.
    public var layers: [Layer]
    /// Every action, in no particular order. Each names the layer it acts on;
    /// the timeline sorts them for display.
    public var actions: [Action]
    /// Every file copied into the package's `media` folder.
    public var media: [MediaAsset]
    /// Actions gathered under a name on the timeline, from any layers.
    /// Left out of the file while there are none.
    public var scenes: [TimelineScene]
    /// The moment, in seconds, the home screen's picture of the project
    /// shows; nil for the first frame. Chosen from the playhead's menu
    /// (10 December 2026): many videos open on an empty frame, and their
    /// pictures could not be told apart. Left out of the file while nil.
    public var thumbnailTime: Double?
    /// Notes left on the canvas at moments of the animation (12 December
    /// 2026), in the order they were made. Left out of the file while there
    /// are none.
    public var comments: [Comment]

    public init(composition: Composition = Composition(), layers: [Layer] = [], actions: [Action] = [],
                media: [MediaAsset] = [], scenes: [TimelineScene] = [], thumbnailTime: Double? = nil,
                comments: [Comment] = []) {
        self.composition = composition
        self.layers = layers
        self.actions = actions
        self.media = media
        self.scenes = scenes
        self.thumbnailTime = thumbnailTime
        self.comments = comments
    }

    private enum CodingKeys: String, CodingKey { case composition, layers, actions, media, scenes, thumbnailTime, comments }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        composition = try c.decode(Composition.self, forKey: .composition)
        layers = try c.decode([Layer].self, forKey: .layers)
        actions = try c.decode([Action].self, forKey: .actions)
        media = try c.decode([MediaAsset].self, forKey: .media)
        scenes = try c.decodeIfPresent([TimelineScene].self, forKey: .scenes) ?? []
        thumbnailTime = try c.decodeIfPresent(Double.self, forKey: .thumbnailTime)
        comments = try c.decodeIfPresent([Comment].self, forKey: .comments) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(composition, forKey: .composition)
        try c.encode(layers, forKey: .layers)
        try c.encode(actions, forKey: .actions)
        try c.encode(media, forKey: .media)
        if !scenes.isEmpty { try c.encode(scenes, forKey: .scenes) }
        try c.encodeIfPresent(thumbnailTime, forKey: .thumbnailTime)
        if !comments.isEmpty { try c.encode(comments, forKey: .comments) }
    }

    /// The scene an action is in, if any.
    public func scene(containing action: UUID) -> TimelineScene? {
        scenes.first { $0.actionIDs.contains(action) }
    }
}

/// Actions from any layers gathered under one name on the timeline, as a
/// moment of the animation ("Logo reveal"): its rows sit together under a
/// row of its own that shows how long it runs, folds, and moves or
/// stretches them all at once. An action is in at most one scene.
public struct TimelineScene: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var actionIDs: [UUID]

    public init(id: UUID = UUID(), name: String, actionIDs: [UUID]) {
        self.id = id
        self.name = name
        self.actionIDs = actionIDs
    }
}

/// The one scene a project has.
public struct Composition: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var frameRate: FrameRate
    /// Seconds.
    public var duration: Double
    public var background: Background

    public init(width: Int = 1920, height: Int = 1080, frameRate: FrameRate = .fps60,
                duration: Double = 5, background: Background = Background()) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.duration = duration
        self.background = background
    }

    public var size: Size2 { Size2(Double(width), Double(height)) }

    /// How many frames the composition runs. A duration that does not land on
    /// a frame boundary is rounded to the nearest one, and there is always at
    /// least one frame to show.
    public var frameCount: Int {
        max(1, FrameRate.whole((duration * frameRate.perSecond).rounded()))
    }

    /// The longest a composition or an action may run, and the furthest an
    /// action may start: a day, far past any motion design, and short of the
    /// numbers that stop being countable in frames.
    public static let longest: Double = 86_400
}

/// The composition's ground. Transparency is a switch beside the colour rather
/// than a colour of its own, so turning it off brings the old colour back.
public struct Background: Codable, Sendable, Equatable {
    public var color: RGBA
    public var isTransparent: Bool

    public init(color: RGBA = .white, isTransparent: Bool = false) {
        self.color = color
        self.isTransparent = isTransparent
    }
}

/// A file copied into the package. Layers refer to it by `id`; the file on disk
/// is `media/<fileName>`.
public struct MediaAsset: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var kind: MediaKind
    /// The name inside the package, which is the id plus the original
    /// extension, so two imports called `clip.mov` cannot collide.
    public var fileName: String
    /// What the file was called where it came from, for naming its layer.
    public var originalName: String
    /// SHA-256 of the file's bytes. Importing the same file again reuses the
    /// copy already in the package rather than storing it twice.
    public var contentHash: String
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// Seconds, for video and audio, and for a 3D object whose file has parts
    /// that move, how long they do.
    public var duration: Double?
    public var hasAudio: Bool
    /// A video shown in the colours its file's tags ask for, as Thread and
    /// QuickTime show it, rather than by its stored values as they are, as
    /// Twine shows every other (`VideoFrames`). Set on the footage Thread
    /// puts into a project, so a clip looks the same in both. Left out of
    /// files while off.
    public var followsTags: Bool

    public init(id: UUID = UUID(), kind: MediaKind, fileName: String, originalName: String,
                contentHash: String, pixelWidth: Int? = nil, pixelHeight: Int? = nil,
                duration: Double? = nil, hasAudio: Bool = false, followsTags: Bool = false) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.originalName = originalName
        self.contentHash = contentHash
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.hasAudio = hasAudio
        self.followsTags = followsTags
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, fileName, originalName, contentHash, pixelWidth, pixelHeight, duration, hasAudio, followsTags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(MediaKind.self, forKey: .kind)
        fileName = try c.decode(String.self, forKey: .fileName)
        originalName = try c.decode(String.self, forKey: .originalName)
        contentHash = try c.decode(String.self, forKey: .contentHash)
        pixelWidth = try c.decodeIfPresent(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decodeIfPresent(Int.self, forKey: .pixelHeight)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        hasAudio = try c.decode(Bool.self, forKey: .hasAudio)
        followsTags = try c.decodeIfPresent(Bool.self, forKey: .followsTags) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(originalName, forKey: .originalName)
        try c.encode(contentHash, forKey: .contentHash)
        try c.encodeIfPresent(pixelWidth, forKey: .pixelWidth)
        try c.encodeIfPresent(pixelHeight, forKey: .pixelHeight)
        try c.encodeIfPresent(duration, forKey: .duration)
        try c.encode(hasAudio, forKey: .hasAudio)
        if followsTags { try c.encode(true, forKey: .followsTags) }
    }
}

extension Project {
    /// Whether a video is shown as its file's tags say (`followsTags`).
    public func followsTags(_ mediaID: UUID) -> Bool { media.first { $0.id == mediaID }?.followsTags ?? false }
}

public enum MediaKind: String, Codable, Sendable {
    case image, video, audio
    /// A 3D object's file.
    case model
}

extension Project {
    /// The imported files nothing in the project refers to any more: left
    /// behind by a deleted layer or a replaced picture. Found when a project
    /// is opened, when no undo step can want them back, so they can leave
    /// the package (an 800 MB video once imported stayed in its project for
    /// good, and went along with every duplicate).
    ///
    /// A file counts as used when a layer shows or plays it, and, to be
    /// sure, when its id appears anywhere in the layers and actions as they
    /// are written: a reference of a kind not thought of here still keeps
    /// its file. If they cannot be written, nothing counts as unused.
    public var unusedMedia: [MediaAsset] {
        guard !media.isEmpty else { return [] }
        var used = Set<UUID>()
        forEachLayer { layer in
            for id in layer.mediaIDs { used.insert(id) }
            for stroke in layer.look?.strokes ?? [] {
                if let id = stroke.paint.imagePaint?.mediaID { used.insert(id) }
            }
        }
        let doubtful = media.filter { !used.contains($0.id) }
        guard !doubtful.isEmpty else { return [] }
        struct Written: Encodable {
            let layers: [Layer]
            let actions: [Action]
        }
        guard let data = try? JSONEncoder().encode(Written(layers: layers, actions: actions)) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        return doubtful.filter { !text.localizedCaseInsensitiveContains($0.id.uuidString) }
    }
}
