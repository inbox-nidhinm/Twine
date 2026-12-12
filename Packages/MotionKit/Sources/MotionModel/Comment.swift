import Foundation

/// A note left on the canvas at one moment (12 December 2026, the user's
/// request): a pin at a place, and with it, when the comment was drawn
/// rather than clicked, a brush line starting at the pin. It sits in a frame,
/// following it as it moves, or loose on the composition when no frame was
/// under it. Comments are for the people making the animation: they are
/// never drawn into an export or a thumbnail.
public struct Comment: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var text: String
    /// The moment it was left at, in seconds, on a frame boundary. On the
    /// canvas in Animate it shows only while the playhead is on this frame.
    public var time: Double
    /// When it was written, for the "2 min ago" on its card and the date in
    /// the list.
    public var created: Date
    /// The frame it sits in, nil for a loose comment on the composition. A
    /// comment whose frame has been deleted stays in the list of comments
    /// but leaves the canvas.
    public var frameID: UUID?
    /// Where the pin sits: in the frame's own space (pixels from its
    /// top-left, before it is moved, turned or scaled), or the composition's
    /// for a loose comment.
    public var point: Vec2
    /// The brush line drawn with it, in the same space as `point`, which is
    /// its first point: the pin sits where the line began. Empty for a
    /// comment made with a click.
    public var stroke: [Vec2]
    /// Resolved comments leave the canvas and the ruler, and show greyed in
    /// the list.
    public var isResolved: Bool

    public init(id: UUID = UUID(), text: String, time: Double, created: Date = Date(), frameID: UUID? = nil,
                point: Vec2, stroke: [Vec2] = [], isResolved: Bool = false) {
        self.id = id
        self.text = text
        self.time = time
        self.created = created
        self.frameID = frameID
        self.point = point
        self.stroke = stroke
        self.isResolved = isResolved
    }

    private enum CodingKeys: String, CodingKey { case id, text, time, created, frameID, point, stroke, isResolved }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        time = try c.decode(Double.self, forKey: .time)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date(timeIntervalSinceReferenceDate: 0)
        frameID = try c.decodeIfPresent(UUID.self, forKey: .frameID)
        point = try c.decode(Vec2.self, forKey: .point)
        stroke = try c.decodeIfPresent([Vec2].self, forKey: .stroke) ?? []
        isResolved = try c.decodeIfPresent(Bool.self, forKey: .isResolved) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(time, forKey: .time)
        try c.encode(created, forKey: .created)
        try c.encodeIfPresent(frameID, forKey: .frameID)
        try c.encode(point, forKey: .point)
        if !stroke.isEmpty { try c.encode(stroke, forKey: .stroke) }
        if isResolved { try c.encode(isResolved, forKey: .isResolved) }
    }

    /// Whether it is left at the frame a time falls on.
    public func isAt(_ time: Double, rate: FrameRate) -> Bool {
        rate.frame(at: self.time) == rate.frame(at: time)
    }
}

extension Project {
    /// Every comment, newest first, as the list shows them.
    public var commentsNewestFirst: [Comment] {
        comments.sorted { $0.created > $1.created }
    }
}
