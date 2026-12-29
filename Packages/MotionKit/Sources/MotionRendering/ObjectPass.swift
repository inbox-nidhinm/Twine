import CoreGraphics
import Foundation
import IOSurface
import Metal
import MotionModel
import simd

/// Draws 3D objects, each into a picture its layer shows, seen straight on
/// with no perspective: the shape of the picture is the object's outline,
/// so a mask of one cuts to it. One a renderer, so the layers a mask covers
/// share the one drawing of it.
final class ObjectPass {
    /// An object drawn at one turn: what the layer shows and where, in the
    /// layer's own points. The surface goes back to be drawn into again once
    /// nothing holds this.
    final class Picture {
        let surface: IOSurface
        let frame: CGRect
        fileprivate let texture: MTLTexture
        private let pool: Pool

        fileprivate init(_ target: Target, frame: CGRect, pool: Pool) {
            surface = target.surface
            texture = target.texture
            self.frame = frame
            self.pool = pool
        }

        deinit { pool.give(back: Target(surface: surface, texture: texture)) }
    }

    fileprivate struct Target {
        let surface: IOSurface
        let texture: MTLTexture
    }

    /// Surfaces no layer shows any more. The screen may still be showing one
    /// until the next frame reaches it (`isInUse`), and the last given back
    /// is always passed over.
    fileprivate final class Pool {
        private var free: [Target] = []

        func take(width: Int, height: Int) -> Target? {
            if let i = free.dropLast().firstIndex(where: {
                $0.texture.width == width && $0.texture.height == height && !$0.surface.isInUse
            }) { return free.remove(at: i) }
            guard let made = GlassBehind.makeSurface(width: width, height: height) else { return nil }
            return Target(surface: made.surface, texture: made.texture)
        }

        func give(back target: Target) {
            free.append(target)
            if free.count > 4 { free.removeFirst() }
        }

        func empty() { free = [] }
    }

    private struct Key: Hashable {
        var mesh: ObjectIdentifier
        var turn: SIMD3<Double>
        var box: SIMD2<Double>
        var pixels: Double
    }

    private struct Kept {
        weak var picture: Picture?
    }

    private let pool = Pool()
    private var kept: [Key: Kept] = [:]
    private var colour: MTLTexture?
    private var depth: MTLTexture?
    /// How many times an object has been drawn. For the tests.
    private(set) var drawings = 0

    /// The most pixels one drawing has: a 4K frame twice over.
    static let mostPixels = 16_777_216.0
    static let longestSide = 8192.0

    func letGo() {
        pool.empty()
        kept = [:]
        colour = nil
        depth = nil
    }

    /// `mesh` turned, standing in a box of `box` points, at `pixels` a point.
    func picture(_ mesh: ObjectMesh, turn: Turn3D, box: Size2, pixels: Double) -> Picture? {
        guard box.width > 0, box.height > 0, pixels > 0, pixels.isFinite else { return nil }
        let key = Key(mesh: ObjectIdentifier(mesh), turn: SIMD3(turn.x, turn.y, turn.z), box: SIMD2(box.width, box.height), pixels: pixels)
        if let picture = kept[key]?.picture { return picture }
        kept = kept.filter { $0.value.picture != nil }
        guard let made = draw(mesh, turn: turn, box: box, pixels: pixels) else { return nil }
        kept[key] = Kept(picture: made)
        return made
    }

    private struct Uniforms {
        /// Turns and scales the object into pixels from its middle.
        var turn: simd_float3x3
        /// The middle in the picture, half its size, and how far the object
        /// reaches in depth, all in pixels.
        var middle: SIMD2<Float>
        var half: SIMD2<Float>
        var scale: Float
        var deep: Float
    }

    private func draw(_ mesh: ObjectMesh, turn: Turn3D, box: Size2, pixels: Double) -> Picture? {
        guard let pipeline = Self.pipeline, let state = Self.depthState, let buffer = Self.queue?.makeCommandBuffer() else { return nil }
        let fit = mesh.fit(in: box)
        let reach = mesh.reach(turn) * fit
        guard reach.x.isFinite, reach.y.isFinite else { return nil }
        // As fine as asked, unless it would be larger than allowed.
        let wide = max(reach.x * 2, 0.01), tall = max(reach.y * 2, 0.01)
        let perPoint = min(pixels, (Self.longestSide - 64) / max(wide, tall), (Self.mostPixels / (wide * tall)).squareRoot())
        // Room for the soft edge, and sides in whole steps, so a turning
        // object's pictures are mostly one size and used again.
        func side(_ points: Double) -> Int { (Int((points * perPoint).rounded(.up)) + 4 + 31) / 32 * 32 }
        let width = side(wide), height = side(tall)
        guard let target = pool.take(width: width, height: height), prepare(width: width, height: height) else { return nil }
        // On the layer's own pixels, so its edges are as sharp as a shape's.
        let middle = SIMD2(box.width, box.height) / 2 * perPoint
        let left = (middle.x - Double(width) / 2).rounded(), top = (middle.y - Double(height) / 2).rounded()
        let scale = fit * perPoint
        var u = Uniforms(turn: ObjectMesh.matrix(turn),
                         middle: SIMD2(Float(middle.x - left), Float(middle.y - top)),
                         half: SIMD2(Float(width), Float(height)) / 2, scale: Float(scale),
                         deep: Float(scale) * simd_length(mesh.size) / 2 * 1.01)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = colour
        pass.colorAttachments[0].resolveTexture = target.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(state)
        encoder.setVertexBuffer(mesh.corners, offset: 0, index: 0)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.triangles * 3, indexType: .uint32,
                                      indexBuffer: mesh.indices, indexBufferOffset: 0)
        encoder.endEncoding()
        buffer.commit()
        // Whole before the screen is handed it.
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        drawings += 1
        return Picture(target, frame: CGRect(x: left / perPoint, y: top / perPoint,
                                             width: Double(width) / perPoint, height: Double(height) / perPoint), pool: pool)
    }

    /// The four-sample colour and depth a drawing is made in, which never
    /// leave the GPU's own memory.
    private func prepare(width: Int, height: Int) -> Bool {
        if colour?.width == width, colour?.height == height { return true }
        func made(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = .type2DMultisample
            d.sampleCount = 4
            d.usage = .renderTarget
            guard let device = ObjectMesh.device else { return nil }
            d.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
            return device.makeTexture(descriptor: d)
        }
        colour = made(.bgra8Unorm)
        depth = made(.depth32Float)
        return colour != nil && depth != nil
    }

    private static let queue = ObjectMesh.device?.makeCommandQueue()

    private static let depthState: MTLDepthStencilState? = {
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .less
        d.isDepthWriteEnabled = true
        return ObjectMesh.device?.makeDepthStencilState(descriptor: d)
    }()

    private static let pipeline: MTLRenderPipelineState? = {
        guard let device = ObjectMesh.device, let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "objectVertex")
        d.fragmentFunction = library.makeFunction(name: "objectFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = 4
        return try? device.makeRenderPipelineState(descriptor: d)
    }()

    /// Plain light grey with one soft light from the upper left, which stays
    /// where it is while the object turns.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Corner { float3 place; float3 normal; };
    struct Uniforms { float3x3 turn; float2 middle; float2 half_; float scale; float deep; };
    struct VOut { float4 position [[position]]; float3 normal; };

    vertex VOut objectVertex(uint i [[vertex_id]], const device Corner* corners [[buffer(0)]], constant Uniforms& u [[buffer(1)]]) {
      // Files have y up, layers y down.
      const float3 down = float3(1, -1, 1);
      float3 p = u.turn * (corners[i].place * down) * u.scale;
      float2 at = (p.xy + u.middle) / u.half_ - 1.0;
      VOut out;
      out.position = float4(at.x, -at.y, 0.5 - 0.5 * p.z / u.deep, 1.0);
      out.normal = u.turn * (corners[i].normal * down);
      return out;
    }

    fragment float4 objectFragment(VOut in [[stage_in]]) {
      float3 n = in.normal;
      float l = length(n);
      n = l > 0.0 ? n / l : float3(0, 0, 1);
      // Seen from behind, a surface is lit as its other side.
      if (n.z < 0.0) { n = -n; }
      float light = 0.35 + 0.65 * saturate(dot(n, normalize(float3(-0.5, -0.6, 0.7))));
      return float4(float3(light * 0.92), 1.0);
    }
    """
}
