import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import ImageIO
import IOSurface
import MotionModel
import VideoToolbox

/// Where a renderer gets the pictures for image and video layers.
public protocol MediaProvider: AnyObject {
    func image(_ mediaID: UUID) -> CGImage?
    /// The frame showing at `time` seconds into the file: the last one to
    /// start at or before it.
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage?
    /// Whether a picture `image` had nothing for is being read and will
    /// come: the layer then shows nothing, where a missing file shows grey.
    func isBeingRead(_ mediaID: UUID) -> Bool
    /// What a layer showing the picture is given to show: the picture, or,
    /// where the provider holds it as one, a surface, which the screen
    /// takes as it is (see `MediaLibrary.whenRead`).
    func contents(_ mediaID: UUID) -> AnyObject?
    /// A 3D object, nil while it is being read or when it cannot be.
    func object(_ mediaID: UUID) -> ObjectMesh?
}

public extension MediaProvider {
    func isBeingRead(_ mediaID: UUID) -> Bool { false }
    func contents(_ mediaID: UUID) -> AnyObject? { image(mediaID) }
    func object(_ mediaID: UUID) -> ObjectMesh? { nil }
}

/// Pictures and video frames read straight from the files, each file opened
/// once and kept. Used from one thread at a time: the canvas has one on the
/// main thread, and each export makes its own.
///
/// Asked directly, it reads a picture there and then, which is what an
/// export, a thumbnail and a still need. The canvas asks through `whenRead`
/// (11 December 2026), which never waits: a picture not yet read is read on
/// a background queue and shows when it arrives. Read on the main thread as
/// they first showed, the pictures of a heavy project stopped playback for
/// a third of a second at a time.
///
/// A library the canvas uses holds each picture as a surface, not a
/// `CGImage`. Given a `CGImage`, Core Animation draws a copy of it in the
/// screen's colours before showing it, on the main thread, in the frame
/// that first shows it: that drawing was half the stall, and the copy
/// doubled every picture's memory. A surface tagged sRGB goes to the
/// screen as it is.
public final class MediaLibrary: MediaProvider {
    private let locate: (UUID) -> URL?
    private var images: [UUID: CGImage?] = [:]
    /// The pictures as surfaces, once `whenRead` has been asked for.
    private var surfaces: [UUID: IOSurface?] = [:]
    /// The 3D objects, nil for one that would not read.
    private var objects: [UUID: ObjectMesh?] = [:]
    /// The pictures being read aside, each with the mark of its own read:
    /// one forgotten or let go while it is read is not kept when it comes.
    private var reads: [UUID: Read] = [:]
    private var aside: WhenRead?

    private struct Read {
        let operation: Operation
        let ticket: Ticket
    }

    private final class Ticket: Sendable {}

    /// Three at a time for the whole app: each takes a core and, while it
    /// is read, the picture's size in memory twice over.
    private static let readers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Twine pictures"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()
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

    /// `locate` finds a file by its media id, or nil if it is missing;
    /// `followsTags` says which videos are shown as their tags ask
    /// (`MediaAsset.followsTags`).
    public init(locate: @escaping (UUID) -> URL?, followsTags: @escaping (UUID) -> Bool = { _ in false }) {
        self.locate = locate
        self.followsTags = followsTags
    }

    private let followsTags: (UUID) -> Bool
    private func open(_ mediaID: UUID) -> VideoFrames? {
        locate(mediaID).flatMap { VideoFrames($0, followsTags: followsTags(mediaID)) }
    }

    public func image(_ mediaID: UUID) -> CGImage? {
        if let cached = images[mediaID] { return cached }
        // One held as a surface is copied out of it: for the few things
        // that need the pixels themselves (an adjusted picture, the crop
        // marks, the inspector's preview).
        let loaded: CGImage?
        if let surface = surfaces[mediaID] ?? nil {
            loaded = Self.image(of: surface)
        } else {
            loaded = locate(mediaID).flatMap(Self.loadImage)
        }
        images[mediaID] = loaded
        return loaded
    }

    /// The picture for a layer to show, read now if it has not been: a
    /// surface in a library the canvas uses, else the picture itself.
    public func contents(_ mediaID: UUID) -> AnyObject? {
        guard aside != nil else { return image(mediaID) }
        if let held = surfaces[mediaID] { return held }
        // Wanted now: a read of it under way aside is left to end unused.
        reads[mediaID]?.operation.cancel()
        reads[mediaID] = nil
        let loaded = locate(mediaID).flatMap(Self.loadSurface)
        surfaces[mediaID] = .some(loaded)
        return loaded
    }

    /// The 3D object in a file, read now if it has not been.
    public func object(_ mediaID: UUID) -> ObjectMesh? {
        if let held = objects[mediaID] { return held }
        reads[mediaID]?.operation.cancel()
        reads[mediaID] = nil
        let loaded = locate(mediaID).flatMap { try? ObjectFile.read($0) }
        objects[mediaID] = .some(loaded)
        return loaded
    }

    // MARK: Reading aside

    /// What the canvas draws from: the same pictures and video, but a
    /// picture not read yet comes back as nothing and is read aside. For a
    /// library used on the main thread, where `arrived` is then called.
    public var whenRead: MediaProvider {
        if let aside { return aside }
        let made = WhenRead(self)
        aside = made
        return made
    }

    /// Called each time a picture read aside has arrived, so whoever shows
    /// it can draw again.
    public var arrived: (() -> Void)?

    public func isBeingRead(_ mediaID: UUID) -> Bool { reads[mediaID] != nil }

    /// How many pictures are held and how many are being read, for the
    /// test kit and the tests.
    public var pictureCounts: (read: Int, reading: Int) {
        (surfaces.values.reduce(0) { $0 + ($1 == nil ? 0 : 1) }, reads.count)
    }

    /// The most memory, in bytes, the pictures read ahead of their showing
    /// may fill: a gigabyte, several times what the heaviest project so
    /// far holds (Revamp 08's 58 pictures are 374 MB).
    public static let mostReadAhead = 1 << 30

    /// Starts reading pictures that will be wanted, behind any the canvas
    /// is already waiting for: those of layers not showing yet, so they are
    /// there when playback reaches them.
    public func readAhead(_ ids: some Sequence<UUID>) {
        for id in ids where surfaces[id] == nil { startReading(id, urgent: false) }
    }

    /// The same for 3D objects.
    public func readObjectsAhead(_ ids: some Sequence<UUID>) {
        for id in ids { _ = objectWhenRead(id) }
    }

    fileprivate func contentsWhenRead(_ mediaID: UUID) -> AnyObject? {
        if let held = surfaces[mediaID] { return held }
        startReading(mediaID, urgent: true)
        return nil
    }

    fileprivate func imageWhenRead(_ mediaID: UUID) -> CGImage? {
        if surfaces[mediaID] != nil { return image(mediaID) }
        startReading(mediaID, urgent: true)
        return nil
    }

    /// The object if it is here; if not, it is read aside as pictures are.
    fileprivate func objectWhenRead(_ mediaID: UUID) -> ObjectMesh? {
        if let held = objects[mediaID] { return held }
        guard reads[mediaID] == nil else { return nil }
        guard let url = locate(mediaID) else {
            objects[mediaID] = .some(nil)
            return nil
        }
        let ticket = Ticket()
        let library = Unchecked(value: Weak(self))
        let operation = BlockOperation {
            let mesh = try? ObjectFile.read(url)
            DispatchQueue.main.async { library.value.object?.finishReading(mediaID, ticket, object: mesh) }
        }
        operation.queuePriority = .high
        reads[mediaID] = Read(operation: operation, ticket: ticket)
        Self.readers.addOperation(operation)
        return nil
    }

    private func finishReading(_ mediaID: UUID, _ ticket: Ticket, object: ObjectMesh?) {
        guard reads[mediaID]?.ticket === ticket else { return }
        reads[mediaID] = nil
        objects[mediaID] = .some(object)
        arrived?()
    }

    private func startReading(_ mediaID: UUID, urgent: Bool) {
        if let read = reads[mediaID] {
            // One read ahead and now wanted on screen goes to the front,
            // if it has not started.
            if urgent { read.operation.queuePriority = .high }
            return
        }
        guard let url = locate(mediaID) else {
            surfaces[mediaID] = .some(nil)
            return
        }
        let ticket = Ticket()
        let library = Unchecked(value: Weak(self))
        let operation = BlockOperation()
        operation.queuePriority = urgent ? .high : .low
        let cancelled = Unchecked(value: Weak(operation))
        operation.addExecutionBlock {
            if cancelled.value.object?.isCancelled != false { return }
            let surface = Unchecked(value: Self.loadSurface(url))
            DispatchQueue.main.async {
                library.value.object?.finishReading(mediaID, ticket, surface.value)
            }
        }
        reads[mediaID] = Read(operation: operation, ticket: ticket)
        Self.readers.addOperation(operation)
    }

    private func finishReading(_ mediaID: UUID, _ ticket: Ticket, _ surface: IOSurface?) {
        guard reads[mediaID]?.ticket === ticket else { return }
        reads[mediaID] = nil
        surfaces[mediaID] = .some(surface)
        arrived?()
    }

    /// Lets go of every picture and closes every video, as when the project
    /// is out of sight or memory is short. They are read again from their
    /// files when next wanted.
    public func letGo() {
        for read in reads.values { read.operation.cancel() }
        reads = [:]
        images = [:]
        surfaces = [:]
        objects = [:]
        videos = [:]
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
            if let first = open(mediaID) { readers = [Reader(frames: first, used: asked)] }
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
        if index == nil, readers.count < Self.mostReaders, let made = open(mediaID) {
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
        reads[mediaID]?.operation.cancel()
        reads[mediaID] = nil
        images[mediaID] = nil
        surfaces[mediaID] = nil
        objects[mediaID] = nil
        videos[mediaID] = nil
    }

    /// Lets go of every picture and video not in `used`, closing their
    /// decoders, so files no layer shows any more take no memory. One that
    /// comes back (an undo) is read from its file again when next drawn.
    public func keep(only used: Set<UUID>) {
        for (id, read) in reads where !used.contains(id) {
            read.operation.cancel()
            reads[id] = nil
        }
        images = images.filter { used.contains($0.key) }
        surfaces = surfaces.filter { used.contains($0.key) }
        objects = objects.filter { used.contains($0.key) }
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
        guard let image = openImage(url) else { return nil }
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

    /// The same picture drawn out into a surface tagged sRGB, for a layer
    /// to show as it is. This is where its pixels are worked out (a picture
    /// as Image I/O hands it over is only opened), so it belongs on the
    /// thread that reads it.
    static func loadSurface(_ url: URL) -> IOSurface? {
        guard let image = openImage(url) else { return nil }
        let width = image.width, height = image.height
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB), let surface = makeSurface(width: width, height: height) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: surface.bytesPerRow, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return surface
    }

    /// An empty surface for a picture, tagged sRGB so the screen reads its
    /// colours as everything else Twine draws.
    static func makeSurface(width: Int, height: Int) -> IOSurface? {
        guard width > 0, height > 0 else { return nil }
        // Rows on whole steps of 64 bytes, as the renderer's own surfaces.
        let rowBytes = (width * 4 + 63) / 64 * 64
        guard let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes,
            .pixelFormat: kCVPixelFormatType_32BGRA,
        ]) else { return nil }
        if let list = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, list)
        }
        return surface
    }

    /// A surface's picture copied out as a `CGImage`.
    static func image(of surface: IOSurface) -> CGImage? {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let context = CGContext(data: surface.baseAddress, width: surface.width, height: surface.height, bitsPerComponent: 8,
                                bytesPerRow: surface.bytesPerRow, space: sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue)
        return context?.makeImage()
    }

    /// The picture as Image I/O opens it: whole or shrunk to what Twine
    /// draws, turned upright, in whatever colours the file is in.
    private static func openImage(_ url: URL) -> CGImage? {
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
        return loaded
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
    private let followsTags: Bool
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    /// The frame showing now, and the next one, read but not yet due.
    private var current: (time: Double, buffer: CVPixelBuffer)?
    private var pending: (time: Double, buffer: CVPixelBuffer)?
    private var image: CGImage?
    /// What converted frames are drawn into.
    private var pool: CVPixelBufferPool?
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

    init?(_ url: URL, followsTags: Bool = false) {
        self.followsTags = followsTags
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
    /// a guessed standard. One that `followsTags` is converted, on the
    /// graphics chip, from what its tags say: Rec. 709 with none, as Core
    /// Image reads such video for Thread.
    private func picture() -> CGImage? {
        if let image { return image }
        guard var buffer = current?.buffer else { return nil }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        if followsTags, let converted = converted(buffer, to: sRGB) { buffer = converted }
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

    private func converted(_ buffer: CVPixelBuffer, to space: CGColorSpace) -> CVPixelBuffer? {
        var tags = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [CFString: Any] ?? [:]
        if tags[kCVImageBufferTransferFunctionKey] == nil { tags[kCVImageBufferTransferFunctionKey] = kCVImageBufferTransferFunction_ITU_R_709_2 }
        if tags[kCVImageBufferColorPrimariesKey] == nil { tags[kCVImageBufferColorPrimariesKey] = kCVImageBufferColorPrimaries_ITU_R_709_2 }
        if tags[kCVImageBufferYCbCrMatrixKey] == nil { tags[kCVImageBufferYCbCrMatrixKey] = kCVImageBufferYCbCrMatrix_ITU_R_709_2 }
        guard let own = CVImageBufferCreateColorSpaceFromAttachments(tags as CFDictionary)?.takeRetainedValue() else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        if pool == nil {
            CVPixelBufferPoolCreate(nil, nil, [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true,
            ] as CFDictionary, &pool)
        }
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made else { return nil }
        context.render(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: own]), to: made,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: space)
        return made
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

/// The canvas's way into a library: see `MediaLibrary.whenRead`.
private final class WhenRead: MediaProvider {
    private weak var library: MediaLibrary?

    init(_ library: MediaLibrary) { self.library = library }

    func image(_ mediaID: UUID) -> CGImage? { library?.imageWhenRead(mediaID) }
    func videoFrame(_ mediaID: UUID, at time: Double) -> CGImage? { library?.videoFrame(mediaID, at: time) }
    func isBeingRead(_ mediaID: UUID) -> Bool { library?.isBeingRead(mediaID) ?? false }
    func contents(_ mediaID: UUID) -> AnyObject? { library?.contentsWhenRead(mediaID) }
    func object(_ mediaID: UUID) -> ObjectMesh? { library?.objectWhenRead(mediaID) }
}

private final class Weak<T: AnyObject> {
    weak var object: T?
    init(_ object: T) { self.object = object }
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

private struct Unchecked<T>: @unchecked Sendable {
    let value: T
}
