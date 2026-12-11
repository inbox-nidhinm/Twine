import Foundation
import Accelerate
import QuartzCore
import Metal
import CoreGraphics
import CoreVideo
import MotionEvaluation

/// Renders scenes off screen, through the same `CoreAnimationRenderer` the
/// canvas uses, into a Metal texture. Thumbnails and stills read it back as an
/// image; movie export copies it straight into each frame's pixel buffer.
///
/// `CARenderer` draws the layer tree on the GPU without a window, and does so
/// only when asked, so the output depends on the scene and never on a clock.
public final class OffscreenRenderer {
    public let pixelWidth: Int
    public let pixelHeight: Int

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let texture: MTLTexture
    private let caRenderer: CARenderer
    private let root = CALayer()
    let renderer = CoreAnimationRenderer()
    /// For averaging motion blur's moments, made when a frame first has
    /// some and kept: the moment's pixels, their sum, and a row's worth of
    /// numbers to work in.
    private var pixels: UnsafeMutablePointer<UInt8>?
    private var sum: UnsafeMutablePointer<Float>?
    private var values: UnsafeMutablePointer<Float>?

    /// For tests: motion blur the plain way, every one of its moments
    /// drawn whole, to hold the quicker way against.
    var drawsEveryMoment = false

    deinit {
        pixels?.deallocate()
        sum?.deallocate()
        values?.deallocate()
    }

    /// Where image and video layers get their pictures.
    public var media: MediaProvider? {
        get { renderer.media }
        set { renderer.media = newValue }
    }

    /// Nil when there is no GPU to render with.
    public init?(pixelWidth: Int, pixelHeight: Int) {
        guard pixelWidth > 0, pixelHeight > 0,
              let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixelWidth,
                                                                  height: pixelHeight, mipmapped: false)
        // CARenderer writes into the texture from a compute pass as well as a
        // render pass. Without `.shaderWrite` it draws nothing at all.
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.device = device
        self.queue = queue
        self.texture = texture
        caRenderer = CARenderer(mtlTexture: texture, options: [
            kCARendererMetalCommandQueue as String: queue,
            kCARendererColorSpace as String: CGColorSpace(name: CGColorSpace.sRGB)!,
        ])

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        // No flip here. Layers lay out with y up, but a Metal texture stores
        // its rows top first, and the two cancel: the composition's top-left
        // lands on the image's top-left as it is.
        root.addSublayer(renderer.rootLayer)
        renderer.contentsScale = 1
        renderer.flipsContents = true
        // Glass as the canvas draws it, so an export is the canvas exactly
        // and glass in a faded group still sees what is behind it (a
        // backdrop there sees only its own group).
        renderer.drawsGlassBehind = true
        CATransaction.commit()
        caRenderer.layer = root
        caRenderer.bounds = root.bounds
        CATransaction.flush()
    }

    /// Draws `scene` scaled to fill the output and returns the pixels, with
    /// alpha kept where the background is transparent.
    public func image(of scene: ResolvedScene) -> CGImage? {
        let bytesPerRow = pixelWidth * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)
        bytes.withUnsafeMutableBytes { frame(of: scene, into: $0.baseAddress!, bytesPerRow: bytesPerRow) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Draws `scene` into `buffer`, which must be 32-bit BGRA at this
    /// renderer's size. The pixels are premultiplied, as Core Animation
    /// draws them, with the top row first.
    public func render(_ scene: ResolvedScene, into buffer: CVPixelBuffer) {
        precondition(CVPixelBufferGetWidth(buffer) == pixelWidth && CVPixelBufferGetHeight(buffer) == pixelHeight
                     && CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                     "the pixel buffer must match the renderer")
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        frame(of: scene, into: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
    }

    /// Draws `scene` and copies its pixels to `base`. With motion blur worked
    /// out exactly, it draws the scene at every moment across the shutter and
    /// averages them in full precision, rounding once at the end: Core
    /// Animation's own copies are each rounded to a whole step of 255 first,
    /// which added a light card up to white.
    ///
    /// Only the first moment is drawn whole (11 December 2026). For each
    /// one after it Core Animation draws again only where the scene
    /// changed, and says where; only that box is read back, and only the
    /// boxes' union is averaged. Before, every moment was the whole scene
    /// drawn, read back and summed, so one small layer blurring in a heavy
    /// scene cost sixteen heavy frames (Revamp 08: 678 ms a frame where a
    /// plain one took 36). A scene with glass, a background blur, hatching
    /// or a progressive blur is still drawn whole each time
    /// (`CoreAnimationRenderer.seesBehind`).
    private func frame(of scene: ResolvedScene, into base: UnsafeMutableRawPointer, bytesPerRow: Int) {
        let region = MTLRegionMake2D(0, 0, pixelWidth, pixelHeight)
        guard let moments = scene.shutterScenes else {
            draw(scene)
            texture.getBytes(base, bytesPerRow: bytesPerRow, from: region, mipmapLevel: 0)
            return
        }
        let rowBytes = pixelWidth * 4, length = rowBytes * pixelHeight
        let pixels = self.pixels ?? .allocate(capacity: length)
        let sum = self.sum ?? .allocate(capacity: length)
        let values = self.values ?? .allocate(capacity: rowBytes)
        (self.pixels, self.sum, self.values) = (pixels, sum, values)

        draw(moments[0])
        texture.getBytes(pixels, bytesPerRow: rowBytes, from: region, mipmapLevel: 0)
        let whole = PixelBox(x0: 0, y0: 0, x1: pixelWidth, y1: pixelHeight)
        let partly = !drawsEveryMoment && !renderer.seesBehind
        // The box that has changed in any moment so far, the only pixels
        // summed: everywhere else every moment is the first.
        var blurred: PixelBox?
        for k in 1..<moments.count {
            var changed: PixelBox? = whole
            if partly {
                changed = drawChanges(moments[k])
            } else {
                draw(moments[k])
            }
            if let changed {
                // Pixels the box newly takes in have been the same in
                // every moment until now, and still hold that.
                let grown = blurred?.union(changed) ?? changed
                for y in grown.y0..<grown.y1 {
                    func seed(_ x0: Int, _ x1: Int) {
                        guard x1 > x0 else { return }
                        let at = y * rowBytes + x0 * 4, count = vDSP_Length((x1 - x0) * 4)
                        var times = Float(k)
                        vDSP_vfltu8(pixels + at, 1, sum + at, 1, count)
                        vDSP_vsmul(sum + at, 1, &times, sum + at, 1, count)
                    }
                    if let blurred, y >= blurred.y0, y < blurred.y1 {
                        seed(grown.x0, blurred.x0)
                        seed(blurred.x1, grown.x1)
                    } else {
                        seed(grown.x0, grown.x1)
                    }
                }
                blurred = grown
                texture.getBytes(pixels + changed.y0 * rowBytes + changed.x0 * 4, bytesPerRow: rowBytes,
                                 from: MTLRegionMake2D(changed.x0, changed.y0, changed.x1 - changed.x0, changed.y1 - changed.y0),
                                 mipmapLevel: 0)
            }
            if let blurred {
                let count = vDSP_Length((blurred.x1 - blurred.x0) * 4)
                for y in blurred.y0..<blurred.y1 {
                    let at = y * rowBytes + blurred.x0 * 4
                    vDSP_vfltu8(pixels + at, 1, values, 1, count)
                    vDSP_vadd(sum + at, 1, values, 1, sum + at, 1, count)
                }
            }
        }
        if let blurred {
            var share = 1 / Float(moments.count)
            let count = vDSP_Length((blurred.x1 - blurred.x0) * 4)
            for y in blurred.y0..<blurred.y1 {
                let at = y * rowBytes + blurred.x0 * 4
                vDSP_vsmul(sum + at, 1, &share, values, 1, count)
                vDSP_vfixru8(values, 1, pixels + at, 1, count)
            }
        }
        for row in 0..<pixelHeight {
            (base + row * bytesPerRow).copyMemory(from: pixels + row * rowBytes, byteCount: rowBytes)
        }
    }

    /// A box of the texture's pixels: columns `x0` up to `x1`, rows `y0` up
    /// to `y1`, counted from the top-left.
    private struct PixelBox {
        var x0, y0, x1, y1: Int

        init(x0: Int, y0: Int, x1: Int, y1: Int) {
            (self.x0, self.y0, self.x1, self.y1) = (x0, y0, x1, y1)
        }

        /// The whole pixels `rect` touches inside `bounds`; nil for none.
        init?(_ rect: CGRect, within bounds: PixelBox) {
            guard !rect.isNull, !rect.isEmpty, !rect.isInfinite else { return nil }
            x0 = max(Int(rect.minX.rounded(.down)), bounds.x0)
            y0 = max(Int(rect.minY.rounded(.down)), bounds.y0)
            x1 = min(Int(rect.maxX.rounded(.up)), bounds.x1)
            y1 = min(Int(rect.maxY.rounded(.up)), bounds.y1)
            guard x1 > x0, y1 > y0 else { return nil }
        }

        func union(_ other: PixelBox) -> PixelBox {
            PixelBox(x0: min(x0, other.x0), y0: min(y0, other.y0), x1: max(x1, other.x1), y1: max(y1, other.y1))
        }
    }

    /// One frame, with a pool of its own: an export draws thousands on a
    /// background queue, where nothing drains what Metal and Core Animation
    /// leave to be let go later, so it all stayed until the export ended.
    private func draw(_ scene: ResolvedScene) {
        autoreleasepool { _ = drawFrame(scene, whole: true) }
    }

    /// Draws `scene` over the frame last drawn, only where the two differ,
    /// and returns the box that was drawn again: nil when nothing changed.
    private func drawChanges(_ scene: ResolvedScene) -> PixelBox? {
        autoreleasepool { drawFrame(scene, whole: false) }
    }

    /// `target`, by default the frame's own texture, made transparent all over.
    private func clear(_ target: MTLTexture? = nil) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target ?? texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        if let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.endEncoding()
            buffer.commit()
        }
    }

    /// A box of the frame's texture made transparent, by copying nothing
    /// over it from `blank`.
    private func clear(_ box: PixelBox, from blank: MTLTexture) {
        guard let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: blank, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: box.x0, y: box.y0, z: 0),
                  sourceSize: MTLSize(width: box.x1 - box.x0, height: box.y1 - box.y0, depth: 1),
                  to: texture, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: box.x0, y: box.y0, z: 0))
        blit.endEncoding()
        buffer.commit()
    }

    /// A texture of nothing, as big as the frame: made when a page that is
    /// not opaque first blurs.
    private lazy var blank: MTLTexture? = {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixelWidth,
                                                                  height: pixelHeight, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        guard let made = device.makeTexture(descriptor: descriptor) else { return nil }
        clear(made)
        return made
    }()

    private func drawFrame(_ scene: ResolvedScene, whole: Bool) -> PixelBox? {
        let sx = scene.size.width > 0 ? Double(pixelWidth) / scene.size.width : 1
        let sy = scene.size.height > 0 ? Double(pixelHeight) / scene.size.height : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if renderer.contentsScale != max(sx, sy) { renderer.contentsScale = max(sx, sy) }
        renderer.rootLayer.transform = CATransform3DMakeScale(sx, sy, 1)
        CATransaction.commit()
        // Outside any transaction of ours: glass that draws what is behind
        // it flushes its own renderers.
        renderer.render(scene)
        // Off the main thread nothing flushes transactions on its own, and
        // CARenderer only sees what has been flushed.
        CATransaction.flush()

        let all = PixelBox(x0: 0, y0: 0, x1: pixelWidth, y1: pixelHeight)
        var drawn: PixelBox? = all
        // Start from transparent, so a transparent background stays so.
        if whole { clear() }
        caRenderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        if whole {
            caRenderer.addUpdate(caRenderer.bounds)
        } else {
            // Asked for nothing more, Core Animation draws only what
            // differs from the frame before, which is still on the
            // texture, and its bounds run as the texture's rows do.
            drawn = PixelBox(caRenderer.updateBounds(), within: all)
            // Over a page that is not opaque, what was there would show
            // through what is drawn again, so the box is emptied first, and
            // then all of it is asked for: left to itself Core Animation
            // draws only the parts of it that changed.
            if let box = drawn, scene.background.map({ $0.a < 1 }) ?? true {
                if let blank {
                    clear(box, from: blank)
                    caRenderer.addUpdate(CGRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
                } else {
                    clear()
                    caRenderer.addUpdate(caRenderer.bounds)
                    drawn = all
                }
            }
        }
        caRenderer.render()
        caRenderer.endFrame()

        // CARenderer encodes onto the same queue, so an empty buffer committed
        // after it completes only once the frame is on the texture.
        if let fence = queue.makeCommandBuffer() {
            fence.commit()
            fence.waitUntilCompleted()
        }
        return drawn
    }
}
