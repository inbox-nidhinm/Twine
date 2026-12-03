import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import ImageIO
import MotionModel
import VideoToolbox

/// Where a renderer gets the pictures for image and video layers.
public protocol MediaProvider: AnyObject {
    func image(_ mediaID: UUID) -> CGImage?
    /// The frame showing at `time` seconds into the file: the last one to
    /// start at or before it.
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage?
}

/// Pictures and video frames read straight from the files, each file opened
/// once and kept. Used from one thread at a time: the canvas has one on the
/// main thread, and each export makes its own.
public final class MediaLibrary: MediaProvider {
    private let locate: (UUID) -> URL?
    private var images: [UUID: CGImage?] = [:]
    /// Each video file's readers: one for each moment of it being shown at
    /// once, up to `mostReaders`. Empty for a file that could not be opened.
    private var videos: [UUID: [Reader]] = [:]
    private var asked = 0

    private struct Reader {
        let frames: VideoFrames
        /// When it was last read from, in requests counted by `asked`.
        var used: Int
    }

    /// The most readers one file is given. Layers showing the same file at
    /// more moments than this share, and read slowly, as all did with one.
    static let mostReaders = 4
    /// A reader no layer has read from for this many requests, of any file,
    /// is closed: its decoder and frames take memory.
    static let idleRequests = 600

    /// `locate` finds a file by its media id, or nil if it is missing.
    public init(locate: @escaping (UUID) -> URL?) {
        self.locate = locate
    }

    public func image(_ mediaID: UUID) -> CGImage? {
        if let cached = images[mediaID] { return cached }
        let loaded = locate(mediaID).flatMap(Self.loadImage)
        images[mediaID] = loaded
        return loaded
    }

    /// One reader a file was the rule until 4 December 2026: two layers
    /// showing one clip at different moments (the clip used twice, or one
    /// layer playing while another waits on its first frame) each sent the
    /// reader to their own moment on every draw, a new decoder and a seek
    /// each time, 200 to 900 ms a frame in a 4K export of the launch
    /// benchmark. Now each request goes to the reader that already holds
    /// that moment or can read on to it soonest, and a new one is opened
    /// when none can.
    public func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? {
        asked += 1
        var readers = videos[mediaID] ?? []
        if videos[mediaID] == nil {
            if let first = locate(mediaID).flatMap(VideoFrames.init) { readers = [Reader(frames: first, used: asked)] }
            videos[mediaID] = readers
        }
        guard !readers.isEmpty else { return nil }
        var best: (index: Int, wait: Double)?
        for (i, reader) in readers.enumerated() {
            guard let wait = reader.frames.wait(for: time), wait < best?.wait ?? .infinity else { continue }
            best = (i, wait)
        }
        // One that has not started yet (the file's first) costs what a new
        // one would, and is here already.
        var index = best?.index ?? readers.firstIndex { $0.frames.restarts == 0 }
        if index == nil, readers.count < Self.mostReaders, let url = locate(mediaID), let made = VideoFrames(url) {
            readers.append(Reader(frames: made, used: asked))
            index = readers.count - 1
        }
        // None can read on and there is no room for another: the one left
        // alone longest starts again from there.
        let chosen = index ?? readers.indices.min { readers[$0].used < readers[$1].used }!
        readers[chosen].used = asked
        let frames = readers[chosen].frames
        // Every layer showing a video asks once a draw, so a reader left
        // this long has no layer any more.
        readers.removeAll { $0.frames !== frames && asked - $0.used > Self.idleRequests }
        videos[mediaID] = readers
        return frames.frame(at: time)
    }

    /// How many readers a file has open, and how many times they have
    /// started reading between them. For the tests.
    func readers(of mediaID: UUID) -> Int { videos[mediaID]?.count ?? 0 }
    func restarts(of mediaID: UUID) -> Int { (videos[mediaID] ?? []).reduce(0) { $0 + $1.frames.restarts } }

    /// Forgets a file, as when it has just been imported under an id that
    /// was missing before.
    public func forget(_ mediaID: UUID) {
        images[mediaID] = nil
        videos[mediaID] = nil
    }

    /// Lets go of every picture and video not in `used`, closing their
    /// decoders, so files no layer shows any more take no memory. One that
    /// comes back (an undo) is read from its file again when next drawn.
    public func keep(only used: Set<UUID>) {
        images = images.filter { used.contains($0.key) }
        videos = videos.filter { used.contains($0.key) }
    }

    /// The whole picture, turned the way its camera says it should be, in
    /// sRGB like everything else the renderer draws.
    ///
    /// A picture past `FileSafety.pictureFits` is read shrunk to fit it, as
    /// it is read, so it never takes more memory than the largest allowed;
    /// one past `FileSafety.pictureFileFits` is not read at all (4 October
    /// 2026: a few megabytes of PNG can say it is 30,000 pixels square).
    static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let width = Double(properties?[kCGImagePropertyPixelWidth] as? Int ?? 0)
        let height = Double(properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard FileSafety.pictureFileFits(width: width, height: height) else { return nil }
        let scale = FileSafety.pictureDrawingScale(width: width, height: height)
        let loaded: CGImage?
        if orientation == 1, scale == 1 {
            loaded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        } else {
            let longest = (max(width, height) * scale).rounded(.down)
            loaded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(Int(longest), 1),
            ] as CFDictionary)
        }
        guard let image = loaded else { return nil }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        if image.colorSpace?.name == CGColorSpace.sRGB { return image }
        // Drawn into sRGB, so Core Graphics matches the colours; Core
        // Animation off screen would take the numbers as they are.
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}

/// One video file's frames, decoded in order. Asking for the next moment
/// reads on from where it is, which is quick enough for playback and exact
/// for export; asking for a moment behind it, or far ahead, starts reading
/// again from there.
final class VideoFrames {
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let duration: Double
    private let transform: CGAffineTransform
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    /// The frame showing now, and the next one, read but not yet due.
    private var current: (time: Double, buffer: CVPixelBuffer)?
    private var pending: (time: Double, buffer: CVPixelBuffer)?
    private var image: CGImage?
    private var readFrom = 0.0
    /// Whether `current` is the first frame the reader gave since it was
    /// last started: with nothing before it back to `readFrom`.
    private var currentIsFirst = false
    /// Set once looking further back has found nothing before that first
    /// frame, so it is the one to show for any time between.
    private var settledOnFirst = false
    /// How many times a reader has been started, for the tests: each is a
    /// new decoder and a new picture, so it must not happen on every draw.
    private(set) var restarts = 0
    private let context = CIContext(options: [.cacheIntermediates: false,
                                              .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    init?(_ url: URL) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        // Loaded synchronously: these reads happen on a worker thread in
        // export and once per file on the canvas.
        guard let track = Self.load({ try await asset.loadTracks(withMediaType: .video).first }) ?? nil,
              let duration = Self.load({ try await asset.load(.duration) }) else { return nil }
        self.asset = asset
        self.track = track
        self.duration = duration.seconds
        transform = Self.load({ try await track.load(.preferredTransform) }) ?? .identity
    }

    /// Runs an async load to completion from synchronous code. AVFoundation's
    /// loads never need the calling thread, so waiting here cannot stall
    /// them; the unchecked boxes carry values AVFoundation does not mark as
    /// sendable across that one hop and back.
    private static func load<T>(_ work: @escaping () async throws -> T) -> T? {
        let box = ResultBox<T>()
        let job = Unchecked(value: work)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = try? await job.value()
            done.signal()
        }
        done.wait()
        return box.value
    }

    /// How far the reader must read on to show the frame at `requested`: 0
    /// when it holds it, nil when it would have to start again (the moment
    /// is behind it, far ahead, or it has not started).
    func wait(for requested: Double) -> Double? {
        let t = min(max(requested, 0), max(duration - 1e-3, 0))
        let nothingEarlier = currentIsFirst && settledOnFirst && t >= readFrom - 1e-6
        if let current, current.time <= t + 1e-6 || nothingEarlier, pending.map({ $0.time > t + 1e-6 }) ?? false { return 0 }
        guard reader != nil, let position = current?.time else { return nil }
        if (t + 1e-6 < position && !nothingEarlier) || t > position + 2 { return nil }
        return max(t - position, 0)
    }

    func frame(at requested: Double) -> CGImage? {
        let t = min(max(requested, 0), max(duration - 1e-3, 0))
        // The first frame there is, when it starts after `t` (a file whose
        // picture begins late, as some screen recordings do), is the
        // nearest to show: nothing lies before it. Taken for a frame from
        // the future, it used to send the reader back to the start on
        // every draw.
        var nothingEarlier: Bool { currentIsFirst && settledOnFirst && t >= readFrom - 1e-6 }
        if let current, current.time <= t + 1e-6 || nothingEarlier, pending.map({ $0.time > t + 1e-6 }) ?? false {
            return picture()
        }
        let position = current?.time ?? readFrom
        if reader == nil || (t + 1e-6 < position && !nothingEarlier) || t > position + 2 { restart(at: t, back: 0.5) }
        // Reading starts a little before `t`, for the frame already showing
        // then. Where frames are far apart (a slideshow, a screen recording
        // of a still screen) that frame began longer ago, so reading starts
        // further back, in a few widening steps, until it is found.
        var back = 0.5
        while true {
            advance(to: t)
            guard let current, current.time > t + 1e-6, currentIsFirst else { break }
            if readFrom <= 0 || back >= 100 {
                settledOnFirst = true
                break
            }
            back *= 6
            restart(at: t, back: back)
        }
        return picture()
    }

    /// Reads on until `current` is the frame showing at `t` and `pending`
    /// the one after it.
    private func advance(to t: Double) {
        guard let output else { return }
        while true {
            let next: (time: Double, buffer: CVPixelBuffer)
            if let waiting = pending {
                next = waiting
                pending = nil
            } else if let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                next = (CMSampleBufferGetPresentationTimeStamp(sample).seconds, buffer)
            } else {
                break    // the end of the file: the last frame stays
            }
            if next.time <= t + 1e-6 || current == nil {
                currentIsFirst = current == nil
                current = next
                image = nil
                if next.time > t + 1e-6 { break }
            } else {
                pending = next
                break
            }
        }
    }

    private func restart(at t: Double, back: Double) {
        reader?.cancelReading()
        // Let go of the old reader first: were the new one not to start,
        // the cancelled one would stay, never restarting, and the layer
        // would show nothing until a jump back.
        reader = nil
        output = nil
        current = nil
        pending = nil
        image = nil
        currentIsFirst = false
        settledOnFirst = false
        restarts += 1
        // A little before, so the frame already showing at `t` is read too.
        readFrom = max(0, t - back)
        guard let reader = try? AVAssetReader(asset: asset) else { return }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: readFrom, preferredTimescale: 600), end: .positiveInfinity)
        guard reader.canAdd(output) else { return }
        reader.add(output)
        guard reader.startReading() else { return }
        self.reader = reader
        self.output = output
    }

    /// The current frame as a picture, the right way round for a phone
    /// video filmed upright.
    ///
    /// Its colours are taken as sRGB, as they come, whatever the file says
    /// or the decoder guesses: that is how an export writes them (sRGB values
    /// in a Rec. 709 file), so a movie made here comes back in unchanged, and
    /// a clip shows the colours its pixels hold rather than a conversion from
    /// a guessed standard.
    private func picture() -> CGImage? {
        if let image { return image }
        guard let buffer = current?.buffer else { return nil }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, sRGB, .shouldPropagate)
        if transform.isIdentity {
            var made: CGImage?
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made)
            image = made
        } else {
            image = context.createCGImage(Self.upright(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: sRGB]),
                                                       transform: transform),
                                          from: CGRect(origin: .zero, size: Self.uprightSize(buffer, transform)),
                                          format: .BGRA8, colorSpace: sRGB)
        }
        return image
    }
}

extension VideoFrames {
    /// A frame turned the way the file says it should show.
    ///
    /// The file's transform is written for pixels counted from the top-left,
    /// y running down, as AVFoundation counts them; Core Image counts from
    /// the bottom-left, y running up. Applied as it is, a quarter turn came
    /// out upside down (both ways round), so it is applied between two flips:
    /// into the file's way of counting, turned, and back.
    static func upright(_ frame: CIImage, transform: CGAffineTransform) -> CIImage {
        let height = frame.extent.height
        var turned = frame.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height))
            .transformed(by: transform)
        turned = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
        return turned.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: turned.extent.height))
    }

    /// The size of a frame once turned.
    static func uprightSize(_ buffer: CVPixelBuffer, _ transform: CGAffineTransform) -> CGSize {
        let box = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            .applying(transform)
        return CGSize(width: abs(box.width).rounded(), height: abs(box.height).rounded())
    }
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

private struct Unchecked<T>: @unchecked Sendable {
    let value: T
}
