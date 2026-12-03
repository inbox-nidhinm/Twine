import Foundation
import Testing
import QuartzCore
import AVFoundation
import MotionModel
import MotionEvaluation
@testable import MotionExport
@testable import MotionRendering

/// A stand-in for a product launch video (4 December 2026, the user's
/// plan): 40 seconds at 60 frames a second, pictures and videos under
/// Charcoal Hatching moving, scaling and resizing, up to four at once, with
/// titles and shapes moving in over them. Four parts of ten seconds:
/// 1. a hatched video filling the frame, slowly scaling, a hatched picture
///    sliding in and resizing;
/// 2. two hatched videos side by side, both resizing, two hatched pictures
///    moving and turning;
/// 3. four hatched pictures in a grid, all resizing at once;
/// 4. a hatched video filling the frame and a hatched picture scaling.
/// What is not on stage is faded out, as it would be in a real project.
///
/// The media is not in the repo: `TWINE_BENCH_MEDIA` is a folder holding
/// `photo1.jpg`, `photo2.jpg`, `clip1.mp4` and `clip2.mp4` (1080p, 10 s).
func launchProject() -> (project: Project, files: [UUID: String]) {
    let photo1 = MediaAsset(kind: .image, fileName: "photo1.jpg", originalName: "photo1.jpg", contentHash: "p1",
                            pixelWidth: 1500, pixelHeight: 1125)
    let photo2 = MediaAsset(kind: .image, fileName: "photo2.jpg", originalName: "photo2.jpg", contentHash: "p2",
                            pixelWidth: 1777, pixelHeight: 1333)
    let clip1 = MediaAsset(kind: .video, fileName: "clip1.mp4", originalName: "clip1.mp4", contentHash: "c1",
                           pixelWidth: 1920, pixelHeight: 1080, duration: 10)
    let clip2 = MediaAsset(kind: .video, fileName: "clip2.mp4", originalName: "clip2.mp4", contentHash: "c2",
                           pixelWidth: 1920, pixelHeight: 1080, duration: 10)
    var layers: [Layer] = []
    var actions: [Action] = []
    var hatch = Effect(kind: .hatching(Hatching()))
    // `TWINE_BENCH_PLAIN`: the same video without the hatching, to tell its cost.
    hatch.isEnabled = ProcessInfo.processInfo.environment["TWINE_BENCH_PLAIN"] == nil

    /// On stage from `from` to `to` seconds: faded out before and after.
    func stage(_ layer: inout Layer, _ from: Double, _ to: Double) {
        if from > 0 {
            layer.opacity = 0
            actions.append(Action(target: layer.id, start: from, duration: 0.4, spec: .opacity(OpacityAction(end: 1))))
        }
        if to < 40 { actions.append(Action(target: layer.id, start: to - 0.4, duration: 0.4, spec: .opacity(OpacityAction(end: 0)))) }
    }
    func picture(_ name: String, _ asset: MediaAsset, _ size: Size2, _ at: Vec2, _ from: Double, _ to: Double) -> Layer {
        var layer = Layer(name: name, content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: CornerRadii(all: 16)),
                                                                   fills: [Fill(paint: .image(ImagePaint(mediaID: asset.id)))])),
                          size: size, position: at)
        layer.effects = [hatch]
        stage(&layer, from, to)
        return layer
    }
    func video(_ name: String, _ asset: MediaAsset, _ size: Size2, _ at: Vec2, _ from: Double, _ to: Double) -> Layer {
        var layer = Layer(name: name, content: .video(VideoContent(mediaID: asset.id, isMuted: true)), size: size, position: at)
        layer.effects = [hatch]
        stage(&layer, from, to)
        actions.append(Action(target: layer.id, start: from, duration: to - from, spec: .play(PlayAction())))
        return layer
    }
    func move(_ l: Layer, _ start: Double, _ d: Double, by: Vec2) {
        actions.append(Action(target: l.id, start: start, duration: d, easing: .preset(.slowDown, intensity: 0.6),
                              spec: .move(MoveAction(mode: .by, end: by))))
    }
    func scale(_ l: Layer, _ start: Double, _ d: Double, to: Double) {
        actions.append(Action(target: l.id, start: start, duration: d, easing: .linear, spec: .scale(ScaleAction(mode: .to, end: Vec2(to, to)))))
    }
    func resize(_ l: Layer, _ start: Double, _ d: Double, to: Size2) {
        actions.append(Action(target: l.id, start: start, duration: d, spec: .resize(ResizeAction(end: to))))
    }
    func turn(_ l: Layer, _ start: Double, _ d: Double, by: Double) {
        actions.append(Action(target: l.id, start: start, duration: d, spec: .rotate(RotateAction(mode: .by, end: by))))
    }

    // 1: 0 to 10 s.
    let a = video("Film 1", clip1, Size2(1920, 1080), Vec2(960, 540), 0, 10)
    scale(a, 0, 10, to: 1.12)
    let b = picture("Slide in", photo1, Size2(640, 480), Vec2(2400, 540), 0, 10)
    move(b, 1, 1.2, by: Vec2(-1000, 0))
    resize(b, 3, 2, to: Size2(900, 620))
    resize(b, 6, 2, to: Size2(520, 760))
    layers += [a, b]

    // 2: 10 to 20 s.
    let c = video("Film left", clip1, Size2(900, 620), Vec2(500, 540), 10, 20)
    let d = video("Film right", clip2, Size2(900, 620), Vec2(1420, 540), 10, 20)
    resize(c, 11, 3, to: Size2(700, 900)); resize(c, 15, 3, to: Size2(920, 520))
    resize(d, 11, 3, to: Size2(1000, 480)); resize(d, 15, 3, to: Size2(760, 860))
    let e = picture("Drift 1", photo2, Size2(420, 320), Vec2(300, 200), 10, 20)
    let f = picture("Drift 2", photo1, Size2(420, 320), Vec2(1620, 880), 10, 20)
    move(e, 10.5, 8, by: Vec2(500, 300)); turn(e, 10.5, 8, by: 25)
    move(f, 10.5, 8, by: Vec2(-500, -300)); turn(f, 10.5, 8, by: -25)
    layers += [c, d, e, f]

    // 3: 20 to 30 s.
    for k in 0..<4 {
        let p = picture("Grid \(k + 1)", k % 2 == 0 ? photo1 : photo2, Size2(860, 460),
                        Vec2(500 + Double(k % 2) * 920, 290 + Double(k / 2) * 500), 20, 30)
        resize(p, 21 + Double(k) * 0.3, 3, to: Size2(700, 380))
        resize(p, 25 + Double(k) * 0.3, 3, to: Size2(900, 480))
        layers.append(p)
    }

    // 4: 30 to 40 s.
    let g = video("Film 2", clip2, Size2(1920, 1080), Vec2(960, 540), 30, 40)
    scale(g, 30, 10, to: 1.1)
    let h = picture("Hero", photo2, Size2(700, 520), Vec2(960, 540), 30, 40)
    scale(h, 31, 6, to: 1.5)
    layers += [g, h]

    // Over them all the way: titles and shapes moving in, a new set every five seconds.
    for part in 0..<8 {
        let t = Double(part) * 5
        var title = Layer(name: "Title \(part + 1)", content: .text(TextContent(text: "Launch title \(part + 1)", fontSize: 96)),
                          size: Size2(900, 120), position: Vec2(960, 1240))
        stage(&title, t, t + 5)
        move(title, t + 0.3, 0.9, by: Vec2(0, -380))
        layers.append(title)
        for k in 0..<6 {
            let geometry: ShapeGeometry = k % 2 == 0 ? .ellipse(arc: .full) : .rectangle(cornerRadii: CornerRadii(all: 10))
            var shape = Layer(name: "Shape \(part + 1).\(k + 1)",
                              content: .shape(ShapeContent(geometry: geometry, fills: [Fill(paint: .solid(RGBA(0.13, 0.5, 0.85)))],
                                                           strokes: k % 3 == 0 ? [Stroke(paint: .solid(.white), width: 3)] : [])),
                              size: Size2(70, 70), position: Vec2(-100, 140 + Double(k) * 60))
            stage(&shape, t, t + 5)
            move(shape, t + 0.2 + Double(k) * 0.08, 1, by: Vec2(260 + Double(k) * 90, 0))
            turn(shape, t + 0.2, 4, by: 180)
            layers.append(shape)
        }
    }

    let project = Project(composition: Composition(width: 1920, height: 1080, frameRate: .fps60, duration: 40,
                                                   background: Background(color: RGBA(0.914, 0.875, 0.816))),
                          layers: layers, actions: actions, media: [photo1, photo2, clip1, clip2])
    return (project, Dictionary(uniqueKeysWithValues: project.media.map { ($0.id, $0.fileName) }))
}

/// The process's memory as Activity Monitor counts it, in megabytes.
private func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

/// `TWINE_BENCH=1 TWINE_BENCH_MEDIA=folder swift test -c release --filter LaunchVideoBenchmark`.
/// `TWINE_BENCH_OUT=path.twine` also writes the project, media and all, to
/// open in the app; `TWINE_BENCH_MOVIE=path.mp4` keeps the export.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TWINE_BENCH"] != nil
                              && ProcessInfo.processInfo.environment["TWINE_BENCH_MEDIA"] != nil))
struct LaunchVideoBenchmark {
    private var folder: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["TWINE_BENCH_MEDIA"]!) }

    private func media(_ files: [UUID: String]) -> [UUID: URL] { files.mapValues { folder.appendingPathComponent($0) } }

    /// Each part's frames drawn off screen as an export draws them, at 4K:
    /// milliseconds a frame, the slowest frame, and the memory after.
    @Test func parts() throws {
        let (project, files) = launchProject()
        print("LAUNCH scene: \(project.allLayers.count) layers, \(project.actions.count) actions")
        if let out = ProcessInfo.processInfo.environment["TWINE_BENCH_OUT"] {
            let package = URL(fileURLWithPath: out), fm = FileManager.default
            try? fm.removeItem(at: package)
            let mediaFolder = package.appendingPathComponent(ProjectFormat.mediaFolderName)
            try fm.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
            try ProjectFormat.encode(project).write(to: package.appendingPathComponent(ProjectFormat.documentFileName))
            for name in files.values { try fm.copyItem(at: folder.appendingPathComponent(name), to: mediaFolder.appendingPathComponent(name)) }
        }
        let scale = Int(ProcessInfo.processInfo.environment["TWINE_BENCH_SCALE"] ?? "2") ?? 2
        let renderer = try #require(OffscreenRenderer(pixelWidth: 1920 * scale, pixelHeight: 1080 * scale))
        let library = MediaLibrary(locate: { self.media(files)[$0] })
        renderer.media = library
        let cache = EvaluationCache()
        print("LAUNCH memory at the start: \(Int(footprint())) MB")
        for part in 0..<4 {
            var total = 0.0, worst = 0.0
            // Every `step`th frame (`TWINE_BENCH_STEP`, 1 by default), for a quicker look.
            let step = Int(ProcessInfo.processInfo.environment["TWINE_BENCH_STEP"] ?? "1") ?? 1
            let frames = 600 / step
            for k in stride(from: 0, to: 600, by: step) {
                let start = CACurrentMediaTime()
                try autoreleasepool {
                    let scene = evaluate(project, at: Double(part) * 10 + Double(k) / 60, cache: cache)
                    _ = try #require(renderer.image(of: scene))
                }
                let took = CACurrentMediaTime() - start
                total += took
                if k > 0 { worst = max(worst, took) }
            }
            print(String(format: "LAUNCH part %d: %.1f ms a frame, slowest %.0f ms, memory %d MB",
                         part + 1, total / Double(frames) * 1000, worst * 1000, Int(footprint())))
        }
    }

    /// The whole 40 seconds exported as an H.264 movie at 4K: how long it
    /// took, the most memory on the way, and that every frame is there.
    @Test func export() async throws {
        let (project, files) = launchProject()
        let kept = ProcessInfo.processInfo.environment["TWINE_BENCH_MOVIE"].map { URL(fileURLWithPath: $0) }
        let url = kept ?? FileManager.default.temporaryDirectory.appendingPathComponent("Twine-launch-\(UUID().uuidString).mp4")
        defer { if kept == nil { try? FileManager.default.removeItem(at: url) } }
        try? FileManager.default.removeItem(at: url)
        let began = CACurrentMediaTime()
        var peak = footprint()
        var last = 0.0
        try Exporter.export(project, settings: ExportSettings(format: .h264, scale: 2), to: url, media: media(files)) { progress in
            if progress - last >= 0.05 {
                last = progress
                peak = max(peak, footprint())
                print(String(format: "LAUNCH export %.0f%%, %.0f s, memory %d MB", progress * 100, CACurrentMediaTime() - began, Int(footprint())))
            }
        }
        let took = CACurrentMediaTime() - began
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        let length = try await asset.load(.duration).seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        // Only buffers that carry a frame: a reader passing samples through
        // also hands over a few empty ones that mark edits and the end.
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0, CMSampleBufferGetDataBuffer(sample) != nil { count += 1 }
        }
        print(String(format: "LAUNCH export done: %.0f s for %d frames (%.1f ms a frame), %dx%d, %.2f s long, peak memory %d MB",
                     took, count, took / 2400 * 1000, Int(size.width), Int(size.height), length, Int(peak)))
        #expect(count == 2400)
        #expect(abs(length - 40) < 0.05)
    }
}
