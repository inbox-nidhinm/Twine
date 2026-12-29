import Foundation

/// A 3D object from a file (29 December 2026, format 17), drawn afresh at
/// every angle: turned, it shows its other sides, where a tilted layer is a
/// flat card. It sits whole in the layer's box as seen from the front, its
/// proportions kept, and reaches past the box where a turn makes it wider.
public struct ModelContent: Codable, Sendable, Equatable {
    public var mediaID: UUID
    /// How it is turned as designed.
    public var turn: Turn3D

    public init(mediaID: UUID, turn: Turn3D = .none) {
        self.mediaID = mediaID
        self.turn = turn
    }

    private enum CodingKeys: String, CodingKey { case mediaID, turn }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mediaID = try c.decode(UUID.self, forKey: .mediaID)
        turn = try c.decodeIfPresent(Turn3D.self, forKey: .turn) ?? .none
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mediaID, forKey: .mediaID)
        if turn != .none { try c.encode(turn, forKey: .turn) }
    }
}

/// A 3D object's turn about its own middle, in degrees, never wrapped. `y`
/// comes first, so it always spins the object about its own upright line
/// (its right side going away for a positive angle, as `Tilt.y`); then `x`
/// tips it (its top going away, as `Tilt.x`); then `z` leans it clockwise.
public struct Turn3D: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double = 0, y: Double = 0, z: Double = 0) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let none = Turn3D()

    public static func + (a: Turn3D, b: Turn3D) -> Turn3D { Turn3D(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    public static func - (a: Turn3D, b: Turn3D) -> Turn3D { Turn3D(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
}

/// A turn of a 3D object. In By mode `end` is added to the turn it starts
/// from; `initial`, when set, is always a turn of its own.
public struct Rotate3DAction: Codable, Sendable, Equatable {
    public var mode: ActionMode
    public var initial: Turn3D?
    public var end: Turn3D

    public init(mode: ActionMode = .to, initial: Turn3D? = nil, end: Turn3D) {
        self.mode = mode
        self.initial = initial
        self.end = end
    }
}

extension Layer {
    /// A 3D object's file and turn; nil for any other layer. Setting it on
    /// anything else does nothing.
    public var model: ModelContent? {
        get {
            if case .model(let m) = content { return m }
            return nil
        }
        set {
            guard let newValue, case .model = content else { return }
            content = .model(newValue)
        }
    }
}

extension Project {
    /// Whether the project holds a 3D object, which a Twine before format
    /// 17 cannot read. By its files, which stay while an undo may want them.
    public var hasModels: Bool { media.contains { $0.kind == .model } }
}
