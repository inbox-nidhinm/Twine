import Foundation
import Compression
import CZstd

/// Figma's own copy, as it puts it on the clipboard when you press ⌘C, read
/// without the plugin.
///
/// Figma writes HTML holding two hidden parts: `(figmeta)`, base64 JSON
/// naming the file and giving a download link for each picture, and
/// `(figma)`, base64 of `fig-kiwi`: an eight-byte name, a version, then
/// chunks each led by its length: the schema (deflated) and the layers
/// (Zstandard, or deflated in older copies), in Kiwi. The format is Figma's
/// own and undocumented: it may change with any Figma update, which is why
/// the plugin stays.
///
/// `read` turns the copy into the plugin's payload, so `FigmaImport` builds
/// both the same way. Pictures come as links (they expire after some days)
/// unless the copy carries them; the app downloads them before building.
public enum FigmaClipboard {
    public enum ReadError: Error, Equatable {
        case notACopy, unreadable, empty
    }

    /// The most a copy may unpack to: far past any real selection, short of
    /// what would exhaust memory.
    static let maxUnpacked = 512 * 1024 * 1024

    public struct Copy: Sendable {
        /// The selection, as the plugin would have described it, with the
        /// pictures the copy itself carried.
        public var payload: FigmaPayload
        /// Download links for the pictures the copy did not carry, by
        /// Figma's hash: only Figma's own, https ones.
        public var pictureLinks: [String: URL]
    }

    /// Whether `html` is a copy from Figma, without reading it all.
    public static func isCopy(_ html: String) -> Bool {
        html.contains("(figma)") && html.contains("(/figma)")
    }

    public static func read(html: String) throws -> Copy {
        guard let buffer = part(of: html, between: "(figma)", and: "(/figma)").flatMap({ Data(base64Encoded: $0) })
        else { throw ReadError.notACopy }
        let meta = part(of: html, between: "(figmeta)", and: "(/figmeta)")
            .flatMap { Data(base64Encoded: $0) }
            .flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }

        let message: Kiwi.Value
        do {
            let chunks = try Self.chunks(of: [UInt8](buffer))
            guard chunks.count >= 2 else { throw ReadError.unreadable }
            let schema = try Kiwi.Schema(inflate(chunks[0]))
            message = try schema.decode(unpack(chunks[1]), as: "Message")
        } catch {
            throw ReadError.unreadable
        }

        var scene = FigmaScene(message: message)
        let nodes = scene.selection()
        guard !nodes.isEmpty else { throw ReadError.empty }
        var links: [String: URL] = [:]
        for hash in scene.pictureHashes where scene.pictures[hash] == nil {
            if let text = meta?.imageHashes?[hash], let url = URL(string: text), isFigmaLink(url) { links[hash] = url }
        }
        let payload = FigmaPayload(format: FigmaPayload.formatName, version: 1, nodes: nodes,
                                   images: scene.pictures.mapValues { $0.base64EncodedString() },
                                   warnings: scene.warnings)
        return Copy(payload: payload, pictureLinks: links)
    }

    /// Whether `url` is one of Figma's own, so a copy cannot send Twine to
    /// download from anywhere else.
    public static func isFigmaLink(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "figma.com" || host.hasSuffix(".figma.com")
    }

    // MARK: Parts

    private struct Meta: Decodable {
        var fileKey: String?
        var imageHashes: [String: String]?
    }

    private static func part(of html: String, between start: String, and end: String) -> String? {
        guard let a = html.range(of: start), let b = html.range(of: end, range: a.upperBound..<html.endIndex) else { return nil }
        return String(html[a.upperBound..<b.lowerBound])
    }

    /// The chunks after `fig-kiwi` and its version, each led by its length.
    static func chunks(of bytes: [UInt8]) throws -> [[UInt8]] {
        guard bytes.count >= 12, bytes.starts(with: Array("fig-".utf8)) else { throw ReadError.unreadable }
        var out: [[UInt8]] = []
        var i = 12
        while i + 4 <= bytes.count {
            let n = Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24
            i += 4
            guard n <= bytes.count - i else { throw ReadError.unreadable }
            out.append(Array(bytes[i..<i + n]))
            i += n
        }
        return out
    }

    /// Zstandard when the chunk starts with its mark, else deflate.
    static func unpack(_ bytes: [UInt8]) throws -> [UInt8] {
        bytes.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) ? try unzstd(bytes) : try inflate(bytes)
    }

    /// Raw deflate, which is what Apple calls zlib.
    static func inflate(_ bytes: [UInt8]) throws -> [UInt8] {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { throw ReadError.unreadable }
        defer { compression_stream_destroy(stream) }
        let size = 1 << 16
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: size)
        return try bytes.withUnsafeBufferPointer { input in
            guard let base = input.baseAddress else { throw ReadError.unreadable }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = input.count
            while true {
                let status = chunk.withUnsafeMutableBufferPointer { buffer -> compression_status in
                    stream.pointee.dst_ptr = buffer.baseAddress!
                    stream.pointee.dst_size = size
                    return compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                out += chunk[0..<(size - stream.pointee.dst_size)]
                guard out.count <= maxUnpacked else { throw ReadError.unreadable }
                switch status {
                case COMPRESSION_STATUS_END: return out
                case COMPRESSION_STATUS_OK:
                    // Neither input left nor output made: it ended early.
                    if stream.pointee.src_size == 0 && stream.pointee.dst_size == size { throw ReadError.unreadable }
                default: throw ReadError.unreadable
                }
            }
        }
    }

    /// Zstandard, through zstd's own decoder, a frame at a time.
    static func unzstd(_ bytes: [UInt8]) throws -> [UInt8] {
        guard let context = ZSTD_createDCtx() else { throw ReadError.unreadable }
        defer { ZSTD_freeDCtx(context) }
        let size = Int(ZSTD_DStreamOutSize())
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: size)
        return try bytes.withUnsafeBufferPointer { source in
            var input = ZSTD_inBuffer(src: source.baseAddress, size: source.count, pos: 0)
            // What zstd still has to give: not zero until the last frame ends.
            var pending = 1
            while input.pos < input.size || pending != 0 {
                let before = input.pos
                let made = try chunk.withUnsafeMutableBufferPointer { buffer -> Int in
                    var output = ZSTD_outBuffer(dst: buffer.baseAddress, size: size, pos: 0)
                    let result = ZSTD_decompressStream(context, &output, &input)
                    if ZSTD_isError(result) != 0 { throw ReadError.unreadable }
                    pending = result
                    return output.pos
                }
                // Nothing taken and nothing made: the data is cut short.
                if made == 0 && input.pos == before { throw ReadError.unreadable }
                out += chunk[0..<made]
                guard out.count <= maxUnpacked else { throw ReadError.unreadable }
            }
            return out
        }
    }
}
