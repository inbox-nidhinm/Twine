import Foundation

/// Kiwi, the binary format Figma writes its copies in (Evan Wallace's,
/// close to Protocol Buffers). A copy carries its own schema, so every field
/// is read by the name Figma gave it, and a field Figma adds later is read
/// and ignored rather than breaking the copy.
///
/// Any app can put anything on the clipboard, so every read is checked
/// against the bytes left, lists cannot claim more items than there are
/// bytes, nesting is held to `maxDepth`, and numbers that are not finite
/// are read as zero.
enum Kiwi {
    enum ReadError: Error, Equatable {
        case truncated, badSchema, unknownField, tooDeep
    }

    /// How deep messages may nest: Figma's go a dozen or so deep (text
    /// styles inside instance overrides inside instances).
    static let maxDepth = 64

    /// A value read from a copy, untyped: Twine looks fields up by name.
    indirect enum Value: Sendable {
        case bool(Bool)
        case int(Int64)
        case float(Double)
        case string(String)
        case bytes([UInt8])
        case list([Value])
        case record([String: Value])
        /// An enum's case, by its name.
        case name(String)

        subscript(_ key: String) -> Value? {
            if case .record(let fields) = self { return fields[key] }
            return nil
        }

        var double: Double? {
            switch self {
            case .float(let v): v
            case .int(let v): Double(v)
            default: nil
            }
        }

        var int: Int? {
            switch self {
            case .int(let v): Int(exactly: v)
            case .float(let v): v.isFinite && abs(v) < 1e15 ? Int(v) : nil
            default: nil
            }
        }

        var bool: Bool? {
            if case .bool(let v) = self { return v }
            return nil
        }

        var string: String? {
            switch self {
            case .string(let v), .name(let v): v
            default: nil
            }
        }

        var list: [Value] {
            if case .list(let v) = self { return v }
            return []
        }

        var fields: [String: Value]? {
            if case .record(let v) = self { return v }
            return nil
        }

        var bytes: [UInt8]? {
            if case .bytes(let v) = self { return v }
            return nil
        }
    }

    // MARK: Schema

    enum Kind: UInt8 { case enumeration = 0, structure = 1, message = 2 }

    struct Field {
        let name: String
        /// Negative for the built-in types, else a definition's index.
        let type: Int
        let isArray: Bool
        let value: UInt64
    }

    struct Definition {
        let name: String
        let kind: Kind
        let fields: [Field]
        /// Message fields and enum cases by their number.
        let byValue: [UInt64: Field]
    }

    struct Schema {
        let definitions: [Definition]
        let index: [String: Int]

        init(_ bytes: [UInt8]) throws {
            var r = Reader(bytes)
            let count = try r.count()
            var defs: [Definition] = []
            defs.reserveCapacity(count)
            for _ in 0..<count {
                let name = try r.string()
                guard let kind = Kind(rawValue: try r.byte()) else { throw ReadError.badSchema }
                let fieldCount = try r.count()
                var fields: [Field] = []
                fields.reserveCapacity(fieldCount)
                for _ in 0..<fieldCount {
                    let fieldName = try r.string()
                    let type = Int(try r.varInt())
                    let isArray = try r.byte() != 0
                    fields.append(Field(name: fieldName, type: type, isArray: isArray, value: try r.varUInt()))
                }
                var byValue: [UInt64: Field] = [:]
                for f in fields { byValue[f.value] = f }
                defs.append(Definition(name: name, kind: kind, fields: fields, byValue: byValue))
            }
            // Every field's type must be a built-in one or a definition here.
            for d in defs where d.kind != .enumeration {
                for f in d.fields where f.type >= defs.count || f.type < -8 { throw ReadError.badSchema }
            }
            definitions = defs
            var index: [String: Int] = [:]
            for (i, d) in defs.enumerated() { index[d.name] = i }
            self.index = index
        }

        /// Reads `bytes` as one value of the definition called `root`.
        func decode(_ bytes: [UInt8], as root: String) throws -> Value {
            guard let i = index[root] else { throw ReadError.badSchema }
            var r = Reader(bytes)
            return try value(of: i, from: &r, depth: 0)
        }

        private func value(of index: Int, from r: inout Reader, depth: Int) throws -> Value {
            guard depth < Kiwi.maxDepth else { throw ReadError.tooDeep }
            let d = definitions[index]
            switch d.kind {
            case .enumeration:
                let v = try r.varUInt()
                return .name(d.byValue[v]?.name ?? String(v))
            case .structure:
                var out: [String: Value] = [:]
                for f in d.fields { out[f.name] = try field(f, from: &r, depth: depth) }
                return .record(out)
            case .message:
                var out: [String: Value] = [:]
                while true {
                    let v = try r.varUInt()
                    if v == 0 { return .record(out) }
                    guard let f = d.byValue[v] else { throw ReadError.unknownField }
                    out[f.name] = try field(f, from: &r, depth: depth)
                }
            }
        }

        private func field(_ f: Field, from r: inout Reader, depth: Int) throws -> Value {
            guard f.isArray else { return try single(f.type, from: &r, depth: depth) }
            if f.type == -2 {
                let n = try r.count()
                return .bytes(try r.take(n))
            }
            let count = try r.count()
            var items: [Value] = []
            items.reserveCapacity(count)
            for _ in 0..<count { items.append(try single(f.type, from: &r, depth: depth)) }
            return .list(items)
        }

        private func single(_ type: Int, from r: inout Reader, depth: Int) throws -> Value {
            switch type {
            case -1: return .bool(try r.byte() != 0)
            case -2: return .int(Int64(try r.byte()))
            case -3: return .int(Int64(try r.varInt()))
            case -4: return .int(Int64(try r.varUInt()))
            case -5: return .float(try r.varFloat())
            case -6: return .string(try r.string())
            case -7: return .int(try r.varInt64())
            case -8: return .int(Int64(bitPattern: try r.varUInt64()))
            default: return try value(of: type, from: &r, depth: depth + 1)
            }
        }
    }

    // MARK: Reading bytes

    struct Reader {
        let bytes: [UInt8]
        var i = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var remaining: Int { bytes.count - i }

        mutating func byte() throws -> UInt8 {
            guard i < bytes.count else { throw ReadError.truncated }
            defer { i += 1 }
            return bytes[i]
        }

        mutating func varUInt() throws -> UInt64 {
            var v: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                let b = try byte()
                v |= UInt64(b & 127) << shift
                shift += 7
                if b & 128 == 0 || shift >= 35 { return v & 0xFFFF_FFFF }
            }
        }

        mutating func varInt() throws -> Int32 {
            let v = UInt32(truncatingIfNeeded: try varUInt())
            return v & 1 != 0 ? ~Int32(bitPattern: v >> 1) : Int32(bitPattern: v >> 1)
        }

        mutating func varUInt64() throws -> UInt64 {
            var v: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                let b = try byte()
                if shift == 56 { return v | UInt64(b) << 56 }
                v |= UInt64(b & 127) << shift
                shift += 7
                if b & 128 == 0 { return v }
            }
        }

        mutating func varInt64() throws -> Int64 {
            let v = try varUInt64()
            return v & 1 != 0 ? ~Int64(bitPattern: v >> 1) : Int64(bitPattern: v >> 1)
        }

        /// Kiwi's float: zero in one byte, else the bits moved so the
        /// exponent comes first.
        mutating func varFloat() throws -> Double {
            let first = try byte()
            if first == 0 { return 0 }
            var bits = UInt32(first)
            bits |= UInt32(try byte()) << 8
            bits |= UInt32(try byte()) << 16
            bits |= UInt32(try byte()) << 24
            bits = (bits << 23) | (bits >> 9)
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : 0
        }

        mutating func string() throws -> String {
            guard let end = bytes[i...].firstIndex(of: 0) else { throw ReadError.truncated }
            defer { i = end + 1 }
            return String(decoding: bytes[i..<end], as: UTF8.self)
        }

        /// A count of items still to come: never more than there are bytes.
        mutating func count() throws -> Int {
            let n = try varUInt()
            guard n <= UInt64(remaining) else { throw ReadError.truncated }
            return Int(n)
        }

        mutating func take(_ n: Int) throws -> [UInt8] {
            guard n <= remaining else { throw ReadError.truncated }
            defer { i += n }
            return Array(bytes[i..<i + n])
        }
    }
}
