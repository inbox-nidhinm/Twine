import Foundation
import AVFoundation
import CoreVideo
import VideoToolbox
import ImageIO
import Accelerate
import UniformTypeIdentifiers
import Synchronization
import MotionModel
import MotionEvaluation
import MotionRendering

/// Why an export stopped, in words a person can act on.
public enum ExportError: LocalizedError, Equatable {
    case cancelled
    case noGPU
    case tooLarge(format: ExportFormat, width: Int, height: Int)
    /// Sounds in the composition that could not be read, by name.
    case soundUnreadable([String])
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: "The export was cancelled."
        case .noGPU: "The export couldn't start."
        case .tooLarge: "The export is too large for this format."
        case .soundUnreadable: "The sound couldn't be read."
        case .failed: "The export couldn't be finished."
        }
    }

    public var failureReason: String? {
        switch self {
        case .cancelled: nil
        case .noGPU: "There is no graphics processor available to draw the frames."
        case .tooLarge(let format, let width, let height):
            "\(format.title) can't encode a \(width) × \(height) picture. Try a smaller size, or "
                + (format == .h264 ? "HEVC or ProRes." : "ProRes.")
        case .soundUnreadable(let names):
            "\(names.joined(separator: ", ")) couldn't be heard: \(names.count == 1 ? "its file is" : "their files are") missing or unreadable. Nothing was exported, so no movie is missing its sound."
        case .failed(let reason): reason
        }
    }

    /// What an alert shows under the title. AppKit's alerts read this rather
    /// than the failure reason.
    public var recoverySuggestion: String? { failureReason }
}

/// One export in flight, so another thread can stop it. Cancelling is
/// checked before every frame.
public final class ExportJob: Sendable {
    private let cancelled = Mutex(false)

    public init() {}

    public func cancel() { cancelled.withLock { $0 = true } }
    public var isCancelled: Bool { cancelled.withLock { $0 } }
}

/// What an export could not hold, to tell the person.
public struct ExportOutcome: Sendable, Equatable {
    /// What a Lottie left out (shadows, blur, video), by name; empty for
    /// every other format, which draws everything.
    public var leftOut: [String] = []

    public init(leftOut: [String] = []) {
        self.leftOut = leftOut
    }
}

/// Frames from somewhere other than a Twine project, for the same exporter:
/// another app's own renderer draws each one, and everything else (the
/// codecs, GIF and WebM, the sound, timing, cancelling, the file put in place
/// only when whole) is Twine's. Braid, the 3D app beside Twine, exports
/// through this.
public struct ExportFrames {
    /// The picture's size, rate and length, and whether its background is
    /// see-through.
    public var composition: Composition
    /// The sound, already laid out in time.
    public var clips: [AudioClip]
    /// Each sound file's name, for an error that has to name one.
    public var soundNames: [UUID: String]
    /// Draws the moment `time` (seconds into the composition) into a
    /// 32BGRA buffer of the export's size, colour premultiplied as Core
    /// Animation's is. `seeThrough` says whether the background is left
    /// clear: false whenever the format cannot keep it.
    public var draw: (_ time: Double, _ seeThrough: Bool, _ buffer: CVPixelBuffer) throws -> Void

    public init(composition: Composition, clips: [AudioClip] = [], soundNames: [UUID: String] = [:],
                draw: @escaping (_ time: Double, _ seeThrough: Bool, _ buffer: CVPixelBuffer) throws -> Void) {
        self.composition = composition
        self.clips = clips
        self.soundNames = soundNames
        self.draw = draw
    }
}

/// What a movie, GIF or WebM is written from: a Twine project drawn by
/// Twine's own renderer, or frames someone else draws.
private struct FrameSource {
    var composition: Composition
    var clips: [AudioClip]
    var names: [UUID: String]
    /// Makes whatever draws a frame of this size. Called only once the
    /// encoder has agreed to the size, so a size it refuses never takes the
    /// memory for a picture that large.
    var makeDraw: (_ width: Int, _ height: Int) throws -> (Double, CVPixelBuffer) throws -> Void
}

/// Writes exports. Everything here blocks until the file is written, and is
/// meant to run off the main thread. Frames are drawn one after another from
/// `evaluate`, never from playback, so a slow machine takes longer but writes
/// the same file.
///
/// The file is written beside its destination under a temporary name and
/// only moved into place once it is complete, so a cancelled or failed
/// export never leaves half a movie, or destroys the file it would replace.
public enum Exporter {
    /// Writes `settings.format` to `url`. For a movie that is the whole
    /// composition, or only `frames` of it; for a PNG it is the frame at
    /// `time`. A movie is made at `settings.frameRate` when one is chosen,
    /// and `frames` count at that rate. `progress` is called
    /// from the exporting thread after each frame, from 0 to 1.
    /// `media` locates each imported file by its id, for pictures, video
    /// frames and sound. `ffmpeg` is the ffmpeg that makes WebM.
    @discardableResult
    public static func export(_ project: Project, settings: ExportSettings, at time: Double = 0,
                              frames: Range<Int>? = nil, to url: URL,
                              media: [UUID: URL] = [:], ffmpeg: URL? = nil, job: ExportJob = ExportJob(),
                              progress: (Double) -> Void = { _ in }) throws -> ExportOutcome {
        var project = project.withoutGuides
        project.composition = settings.exported(project.composition)
        if !settings.format.keepsTransparency {
            project.composition.background.isTransparent = false
        }
        let fileManager = FileManager.default
        // A folder is never a file to replace (a project is a folder too):
        // moving the export into its place would delete it and all it holds.
        var isFolder: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            throw ExportError.failed("\(url.lastPathComponent) is a folder, and an export never replaces a folder.")
        }
        let folder = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent(url.lastPathComponent)

        let library = MediaLibrary(locate: { media[$0] }, followsTags: project.followsTags)
        let drawn = project
        let source = FrameSource(
            composition: project.composition, clips: settings.includesAudio && settings.format.carriesSound ? audioClips(project) : [],
            names: Dictionary(project.media.map { ($0.id, $0.originalName) }, uniquingKeysWith: { a, _ in a }),
            makeDraw: { width, height in
                guard let renderer = OffscreenRenderer(pixelWidth: width, pixelHeight: height) else { throw ExportError.noGPU }
                renderer.media = library
                let evaluation = EvaluationCache()
                return { time, buffer in
                    renderer.render(evaluate(drawn, at: time, motionBlur: .export, cache: evaluation), into: buffer)
                }
            })
        var outcome = ExportOutcome()
        if settings.format.isLottie {
            outcome.leftOut = try writeLottie(project, settings: settings, frames: frames, library: library, media: media,
                                              name: url.deletingPathExtension().lastPathComponent, to: temporary,
                                              job: job, progress: progress)
        } else if settings.format.isMovie {
            try write(source, settings: settings, frames: frames, media: media, ffmpeg: ffmpeg, folder: folder,
                      to: temporary, job: job, progress: progress)
        } else {
            try writeStill(project, settings: settings, library: library, at: time, to: temporary)
            progress(1)
        }
        if job.isCancelled { throw ExportError.cancelled }

        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: url)
        }
        return outcome
    }

    /// The same for frames drawn by someone else (see `ExportFrames`): every
    /// format but Lottie, which holds vectors and has no frames to take.
    public static func export(_ source: ExportFrames, settings: ExportSettings, at time: Double = 0,
                              frames: Range<Int>? = nil, to url: URL,
                              media: [UUID: URL] = [:], ffmpeg: URL? = nil, job: ExportJob = ExportJob(),
                              progress: (Double) -> Void = { _ in }) throws {
        guard !settings.format.isLottie else {
            throw ExportError.failed("A Lottie is made of vectors, and there are only pictures to make it from.")
        }
        var composition = settings.exported(source.composition)
        if !settings.format.keepsTransparency { composition.background.isTransparent = false }
        let seeThrough = composition.background.isTransparent
        let fileManager = FileManager.default
        var isFolder: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            throw ExportError.failed("\(url.lastPathComponent) is a folder, and an export never replaces a folder.")
        }
        let folder = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent(url.lastPathComponent)

        let draw = source.draw
        let frameSource = FrameSource(composition: composition, clips: source.clips, names: source.soundNames,
                                      makeDraw: { _, _ in { time, buffer in try draw(time, seeThrough, buffer) } })
        if settings.format.isMovie {
            try write(frameSource, settings: settings, frames: frames, media: media, ffmpeg: ffmpeg, folder: folder,
                      to: temporary, job: job, progress: progress)
        } else {
            let (width, height) = settings.pixelSize(of: composition)
            let buffer = try pixelBuffer(width: width, height: height)
            try draw(composition.frameRate.snapped(time), seeThrough, buffer)
            try writeStill(buffer, to: temporary)
            progress(1)
        }
        if job.isCancelled { throw ExportError.cancelled }

        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: url)
        }
    }

    /// A movie, GIF or WebM of `source`, by whichever writer the format needs.
    private static func write(_ source: FrameSource, settings: ExportSettings, frames: Range<Int>?,
                              media: [UUID: URL], ffmpeg: URL?, folder: URL, to url: URL, job: ExportJob,
                              progress: (Double) -> Void) throws {
        if settings.format == .gif {
            try writeGIF(source, settings: settings, frames: frames, to: url, job: job, progress: progress)
        } else if settings.format == .webm {
            guard let ffmpeg else { throw ExportError.failed("WebM needs ffmpeg, which isn't installed on this Mac.") }
            try writeWebM(source, settings: settings, frames: frames, media: media, ffmpeg: ffmpeg,
                          folder: folder, to: url, job: job, progress: progress)
        } else {
            try writeMovie(source, settings: settings, frames: frames, media: media, to: url, job: job,
                           progress: progress)
        }
    }

    /// A frame someone else drew, as a PNG. The buffer is BGRA with
    /// premultiplied colour, which is how the picture is read.
    private static func writeStill(_ buffer: CVPixelBuffer, to url: URL) throws {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let base = CVPixelBufferGetBaseAddress(buffer), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: info),
              let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ExportError.failed("The frame couldn't be drawn.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.failed("The picture couldn't be saved.")
        }
    }

    // MARK: Lottie

    /// A Lottie of the composition (or `frames` of it): JSON with its
    /// pictures inside, or a dotLottie with them beside it. Returns what it
    /// left out.
    private static func writeLottie(_ project: Project, settings: ExportSettings, frames: Range<Int>?,
                                    library: MediaLibrary, media: [UUID: URL], name: String, to url: URL,
                                    job: ExportJob, progress: (Double) -> Void) throws -> [String] {
        let timing = ExportTiming(project.composition, frames: frames)
        let writer = LottieWriter(project: project, timing: timing, media: media, library: library,
                                  embedsImages: settings.format == .lottie)
        let animation = try writer.write(name: name, job: job, progress: progress).data
        if job.isCancelled { throw ExportError.cancelled }
        let file = settings.format == .lottie
            ? animation
            : DotLottie.archive(animation: animation, id: "animation", images: writer.images)
        do {
            try file.write(to: url)
        } catch {
            throw ExportError.failed("The file couldn't be saved.")
        }
        return writer.leftOut
    }

    // MARK: Still

    private static func writeStill(_ project: Project, settings: ExportSettings, library: MediaLibrary, at time: Double,
                                   to url: URL) throws {
        let (width, height) = settings.pixelSize(of: project.composition)
        guard let renderer = OffscreenRenderer(pixelWidth: width, pixelHeight: height) else { throw ExportError.noGPU }
        renderer.media = library
        let snapped = project.composition.frameRate.snapped(time)
        guard let image = renderer.image(of: evaluate(project, at: snapped, motionBlur: .export)),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ExportError.failed("The frame couldn't be drawn.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.failed("The picture couldn't be saved.")
        }
    }

    // MARK: Movie

    private static func writeMovie(_ source: FrameSource, settings: ExportSettings, frames: Range<Int>?,
                                   media: [UUID: URL], to url: URL, job: ExportJob,
                                   progress: (Double) -> Void) throws {
        let composition = source.composition
        let timing = ExportTiming(composition, frames: frames)
        let (width, height) = settings.pixelSize(of: composition)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: isMOV(settings.format) ? .mov : .mp4)
        } catch {
            throw ExportError.failed(error.localizedDescription)
        }
        let output = videoSettings(settings, width: width, height: height, frameRate: composition.frameRate)
        guard writer.canApply(outputSettings: output, forMediaType: .video) else {
            throw ExportError.tooLarge(format: settings.format, width: width, height: height)
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: output)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else {
            throw ExportError.tooLarge(format: settings.format, width: width, height: height)
        }
        writer.add(input)
        // Only once the encoder has agreed to the size, so a size it refuses
        // never takes the memory for a picture that large.
        let draw = try source.makeDraw(width, height)

        // The sound, mixed from its clips and read alongside the frames.
        let sound = settings.includesAudio
            ? try AudioMixdown(clips: source.clips, media: media, names: source.names, start: timing.startTime,
                               duration: timing.duration.seconds, compressed: !isMOV(settings.format))
            : nil
        if let sound {
            guard writer.canAdd(sound.input) else { throw ExportError.failed("The sound couldn't be added to the movie.") }
            writer.add(sound.input)
        }

        // An encoder may accept the settings and refuse the size only while
        // finishing, with no useful message. A failure at a size past what
        // H.264 and HEVC hardware encodes is put down to the size.
        func failure() -> ExportError {
            if max(width, height) > 4096 && settings.format.hasQuality {
                return .tooLarge(format: settings.format, width: width, height: height)
            }
            return .failed(writer.error?.localizedDescription ?? "The movie couldn't be written.")
        }
        guard writer.startWriting() else { throw failure() }
        writer.startSession(atSourceTime: .zero)
        sound?.start(job: job)
        // However the frames stop, the sound's reader stops with them and
        // the half-written movie goes: a failed frame used to leave the
        // sound reading its files on its own queue.
        do {
            for frame in 0..<timing.frameCount {
                while !input.isReadyForMoreMediaData {
                    if job.isCancelled || writer.status == .failed { break }
                    Thread.sleep(forTimeInterval: 0.001)
                }
                if job.isCancelled {
                    sound?.cancel()
                    writer.cancelWriting()
                    throw ExportError.cancelled
                }
                guard writer.status == .writing else { throw failure() }

                var made: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
                else { throw ExportError.failed("There wasn't enough memory for the next frame.") }
                try draw(timing.time(ofFrame: frame), buffer)
                if settings.format.keepsTransparency { unpremultiply(buffer) }
                describe(buffer)
                guard adaptor.append(buffer, withPresentationTime: timing.presentationTime(ofFrame: frame)) else {
                    throw failure()
                }
                progress(Double(frame + 1) / Double(timing.frameCount))
            }

            input.markAsFinished()
            sound?.wait(until: { job.isCancelled || writer.status != .writing })
            if job.isCancelled {
                writer.cancelWriting()
                throw ExportError.cancelled
            }
            // A movie missing its sound is not finished.
            if let problem = sound?.failure {
                writer.cancelWriting()
                throw ExportError.failed(problem)
            }
            // The last frame lasts one frame, not until the movie's first.
            writer.endSession(atSourceTime: timing.duration)
            let done = DispatchSemaphore(value: 0)
            writer.finishWriting { done.signal() }
            done.wait()
            guard writer.status == .completed else { throw failure() }
        } catch {
            sound?.cancel()
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }

    static func isMOV(_ format: ExportFormat) -> Bool { format.fileExtension == "mov" }

    // MARK: GIF

    private static func writeGIF(_ source: FrameSource, settings: ExportSettings, frames: Range<Int>?,
                                 to url: URL, job: ExportJob,
                                 progress: (Double) -> Void) throws {
        let composition = source.composition
        let timing = ExportTiming(composition, frames: frames)
        let (width, height) = settings.pixelSize(of: composition)
        let draw = try source.makeDraw(width, height)
        let buffer = try pixelBuffer(width: width, height: height)
        let gif = try GIFWriter(url: url, width: width, height: height, transparent: composition.background.isTransparent)
        // Frame times in hundredths, each frame's delay the step between its
        // start and the next's, rounded from the exact times so they never drift.
        func hundredths(_ frame: Int) -> Int { Int((timing.presentationTime(ofFrame: frame).seconds * 100).rounded()) }
        do {
            for frame in 0..<timing.frameCount {
                if job.isCancelled { throw ExportError.cancelled }
                try draw(timing.time(ofFrame: frame), buffer)
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw ExportError.failed("The frame couldn't be drawn.") }
                try gif.add(base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), delay: hundredths(frame + 1) - hundredths(frame))
                progress(Double(frame + 1) / Double(timing.frameCount))
            }
            try gif.finish()
        } catch {
            gif.abandon()
            throw error
        }
    }

    private static func pixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made) == kCVReturnSuccess,
              let made else { throw ExportError.failed("There wasn't enough memory for a frame.") }
        return made
    }

    // MARK: WebM

    /// VP9 from ffmpeg, fed the drawn frames as they are made; the sound is
    /// mixed first into a WAV beside it, which ffmpeg makes Opus.
    private static func writeWebM(_ source: FrameSource, settings: ExportSettings, frames: Range<Int>?,
                                  media: [UUID: URL], ffmpeg: URL, folder: URL,
                                  to url: URL, job: ExportJob, progress: (Double) -> Void) throws {
        let composition = source.composition
        let timing = ExportTiming(composition, frames: frames)
        let (width, height) = settings.pixelSize(of: composition)
        let alpha = composition.background.isTransparent
        let draw = try source.makeDraw(width, height)
        let buffer = try pixelBuffer(width: width, height: height)

        let wav = folder.appendingPathComponent("sound.wav")
        let hasSound = settings.includesAudio
            ? try writeSound(source, from: timing, to: wav, media: media, job: job)
            : false
        if job.isCancelled { throw ExportError.cancelled }

        let rate = composition.frameRate
        var arguments = ["-hide_banner", "-loglevel", "error", "-y",
                         "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(width)x\(height)",
                         "-framerate", "\(rate.frames)/\(rate.seconds)", "-i", "pipe:0"]
        if hasSound { arguments += ["-i", wav.path] }
        arguments += ["-map", "0:v"] + (hasSound ? ["-map", "1:a", "-c:a", "libopus", "-b:a", "192k"] : [])
        arguments += ["-vf", "scale=out_color_matrix=bt709:out_range=tv",
                      "-c:v", "libvpx-vp9", "-pix_fmt", alpha ? "yuva420p" : "yuv420p",
                      "-crf", "30", "-b:v", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4",
                      "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
        if alpha { arguments += ["-auto-alt-ref", "0"] }
        arguments += ["-f", "webm", url.path]

        // A write into a pipe ffmpeg has closed would otherwise end the app.
        signal(SIGPIPE, SIG_IGN)
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = arguments
        let input = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { throw ExportError.failed("ffmpeg couldn't be started: \(error.localizedDescription)") }
        let said = Mutex(Data())
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            said.withLock { $0 = data }
            reading.leave()
        }
        func reason() -> String {
            reading.wait()
            let text = said.withLock { String(decoding: $0, as: UTF8.self) }
            return text.split(separator: "\n").last.map { "ffmpeg: \($0)" } ?? "ffmpeg stopped."
        }

        let rowBytes = width * 4
        var row = Data(count: rowBytes * height)
        do {
            for frame in 0..<timing.frameCount {
                if job.isCancelled { throw ExportError.cancelled }
                guard process.isRunning else { throw ExportError.failed(reason()) }
                try draw(timing.time(ofFrame: frame), buffer)
                if alpha { unpremultiply(buffer) }
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                if let base = CVPixelBufferGetBaseAddress(buffer) {
                    let stride = CVPixelBufferGetBytesPerRow(buffer)
                    row.withUnsafeMutableBytes { out in
                        for y in 0..<height {
                            out.baseAddress!.advanced(by: y * rowBytes).copyMemory(from: base + y * stride, byteCount: rowBytes)
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                do { try input.fileHandleForWriting.write(contentsOf: row) } catch { throw ExportError.failed(reason()) }
                // The last tenth is ffmpeg finishing the file.
                progress(Double(frame + 1) / Double(timing.frameCount) * 0.95)
            }
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ExportError.failed(reason()) }
            progress(1)
        } catch {
            if process.isRunning { process.terminate() }
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            throw error
        }
    }

    /// The mixed sound for the export's frames as 16-bit WAV at `url`.
    /// False when there is no sound.
    private static func writeSound(_ source: FrameSource, from timing: ExportTiming, to url: URL,
                                   media: [UUID: URL], job: ExportJob) throws -> Bool {
        guard let sound = try AudioMixdown(clips: source.clips, media: media, names: source.names, start: timing.startTime,
                                           duration: timing.duration.seconds, compressed: false) else { return false }
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: .wav) } catch {
            throw ExportError.failed("The sound couldn't be prepared: \(error.localizedDescription)")
        }
        guard writer.canAdd(sound.input) else { throw ExportError.failed("The sound couldn't be prepared.") }
        writer.add(sound.input)
        guard writer.startWriting() else { throw ExportError.failed(writer.error?.localizedDescription ?? "The sound couldn't be prepared.") }
        writer.startSession(atSourceTime: .zero)
        sound.start(job: job)
        sound.wait(until: { job.isCancelled || writer.status != .writing })
        if job.isCancelled { writer.cancelWriting(); throw ExportError.cancelled }
        if let problem = sound.failure { writer.cancelWriting(); throw ExportError.failed(problem) }
        writer.endSession(atSourceTime: timing.duration)
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw ExportError.failed(writer.error?.localizedDescription ?? "The sound couldn't be prepared.")
        }
        return true
    }

    /// Rec. 709 throughout, as video players expect. The composition's sRGB
    /// colours go in unchanged: the two share their primaries.
    private static let colorProperties: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    static func videoSettings(_ settings: ExportSettings, width: Int, height: Int,
                              frameRate: FrameRate) -> [String: Any] {
        var output: [String: Any] = [
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colorProperties,
        ]
        let keyFrames = max(1, Int((frameRate.perSecond * 2).rounded()))
        let bitRate = settings.bitRate(width: width, height: height, frameRate: frameRate)
        switch settings.format {
        case .h264:
            output[AVVideoCodecKey] = AVVideoCodecType.h264
            output[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: keyFrames,
                AVVideoExpectedSourceFrameRateKey: frameRate.perSecond,
            ] as [String: Any]
        case .hevc, .hevcAlpha:
            output[AVVideoCodecKey] = settings.format == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.hevcWithAlpha
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
                AVVideoMaxKeyFrameIntervalKey: keyFrames,
                AVVideoExpectedSourceFrameRateKey: frameRate.perSecond,
            ]
            if settings.format == .hevcAlpha {
                compression[kVTCompressionPropertyKey_AlphaChannelMode as String] =
                    kVTAlphaChannelMode_StraightAlpha as String
                compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = 1.0
            }
            output[AVVideoCompressionPropertiesKey] = compression
        case .proRes422:
            output[AVVideoCodecKey] = AVVideoCodecType.proRes422
        case .proRes4444:
            output[AVVideoCodecKey] = AVVideoCodecType.proRes4444
        case .png, .gif, .webm, .lottie, .dotLottie:
            break
        }
        return output
    }

    /// Core Animation draws premultiplied colour, where a half-transparent
    /// red is stored as half red. Movies with transparency store straight
    /// colour, full red at half opacity, which is what ProRes specifies and
    /// what editing apps expect; given premultiplied colour they draw dark
    /// fringes round every soft edge.
    private static func unpremultiply(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        var image = vImage_Buffer(data: base, height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
                                  width: vImagePixelCount(CVPixelBufferGetWidth(buffer)),
                                  rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        // Alpha is the last byte, as in RGBA, and the colour order does not matter.
        vImageUnpremultiplyData_RGBA8888(&image, &image, vImage_Flags(kvImageNoFlags))
    }

    /// Tells the encoder what the pixels are: already in the movie's colour
    /// space, so nothing is converted, and straight alpha.
    private static func describe(_ buffer: CVPixelBuffer) {
        let attachments: [CFString: CFString] = [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
            kCVImageBufferAlphaChannelModeKey: kCVImageBufferAlphaChannelMode_StraightAlpha,
        ]
        for (key, value) in attachments {
            CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
        }
    }
}
