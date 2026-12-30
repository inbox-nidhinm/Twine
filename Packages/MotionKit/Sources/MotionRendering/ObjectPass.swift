import CoreGraphics
import Foundation
import IOSurface
import Metal
import MotionEvaluation
import MotionModel
import simd

/// Draws 3D objects, each into a picture its layer shows, seen straight on:
/// the shape of the picture is the object's outline, so a mask of one cuts
/// to it. One a renderer, so the layers a mask covers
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

    /// What a drawing of an object is for.
    enum Kind: Hashable {
        /// The object as itself.
        case seen
        /// A mask: as itself, with its see-through parts solid, so what it
        /// masks shows whole in a tower's windows.
        case solid
        /// Its light and dark alone, to lie over what it masks: black where
        /// a surface is turned from the light, as solid as it is dark, and a
        /// little white where it is turned to it.
        case shading
    }

    /// One surface of an object, for a layer that shows only there. The
    /// whole object is drawn, so what is in front of the surface hides it.
    struct Part: Hashable {
        var name: String
        /// Those that layers in front of that one show on. Where two
        /// surfaces meet, a pixel is part one and part the other, and two
        /// soft edges laid one over the other let what is behind through as
        /// a thin line. So the layer behind takes all that the ones in front
        /// leave: its share over one less theirs, which comes to exactly
        /// what the object covers. It holds under motion blur, too, where
        /// such pixels are a wide band.
        var inFront: Set<String> = []

        init(name: String, inFront: some Sequence<String> = []) {
            self.name = name
            self.inFront = Set(inFront).subtracting([name])
        }
    }

    private struct Key: Hashable {
        var mesh: ObjectIdentifier
        /// Where in its own movement it is; nil when it has none.
        var moment: Double?
        /// One, or for motion blur every one it is averaged from.
        var turns: [SIMD3<Double>]
        var view: ObjectView?
        var perspective: Double
        var light: SIMD2<Double>
        var color: SIMD3<Double>?
        var box: SIMD2<Double>
        var pixels: Double
        var kind: Kind
        var part: Part?
    }

    private struct Kept {
        weak var picture: Picture?
    }

    private let pool = Pool()
    private var kept: [Key: Kept] = [:]
    /// What the last drawing was made in, and the last one worked on once
    /// more after it (shading, or motion blur).
    private var plain: Samples?
    private var worked: Samples?
    /// How many times an object has been drawn. For the tests.
    private(set) var drawings = 0

    /// The most pixels one drawing has: a 4K frame twice over.
    static let mostPixels = 16_777_216.0
    static let longestSide = 8192.0

    func letGo() {
        pool.empty()
        kept = [:]
        plain = nil
        worked = nil
    }

    /// `mesh` as `model` has it turned, lit and coloured, standing in a box
    /// of `box` points, at `pixels` a point. `part` leaves only that surface
    /// of it; one it has not got is the whole object.
    func picture(_ mesh: ObjectMesh, as model: ResolvedObject, box: Size2, pixels: Double, kind: Kind = .seen, part: Part? = nil) -> Picture? {
        guard box.width > 0, box.height > 0, pixels > 0, pixels.isFinite else { return nil }
        let moment = mesh.moment(model.time), pose = mesh.pose(at: moment ?? 0)
        let turns = Self.turns(of: mesh, as: model, pose: pose, box: box, pixels: pixels)
        // Shading has no colour of the object's in it.
        let color = kind == .shading ? nil : model.color.map { SIMD3($0.r, $0.g, $0.b) }
        let part = kind == .shading ? nil : part.flatMap { mesh.surfaces.contains($0.name) ? $0 : nil }
        let key = Key(mesh: ObjectIdentifier(mesh), moment: moment, turns: turns.map { SIMD3($0.x, $0.y, $0.z) }, view: model.view, perspective: model.perspective,
                      light: SIMD2(model.light.angle, model.light.height), color: color, box: SIMD2(box.width, box.height), pixels: pixels, kind: kind, part: part)
        if let picture = kept[key]?.picture { return picture }
        kept = kept.filter { $0.value.picture != nil }
        guard let made = draw(mesh, as: model, pose: pose, turns: turns, box: box, pixels: pixels, kind: kind, part: part) else { return nil }
        kept[key] = Kept(picture: made)
        return made
    }

    /// The turns to draw it at: as many of the shutter's as leave no gap of
    /// more than a pixel between one and the next, so a slow turn costs two
    /// drawings and a fast one all of them; just its own when nothing on it
    /// travels far enough to see (`MotionSpread.leastTravel`).
    static func turns(of mesh: ObjectMesh, as model: ResolvedObject, pose: ObjectMesh.Pose, box: Size2, pixels: Double) -> [Turn3D] {
        let all = model.shutter
        guard all.count > 1 else { return [model.turn] }
        let fit = mesh.fit(in: box)
        var travel = 0.0, last: [SIMD2<Double>]?
        for turn in all {
            guard let now = mesh.stance(turn, perspective: model.perspective, view: model.view, fit: fit, reach: pose.reach).reach(pose.corners)?.corners else { return [model.turn] }
            if let last { travel += zip(now, last).map { simd_distance($0, $1) }.max() ?? 0 }
            last = now
        }
        travel *= fit * pixels
        guard travel.isFinite, travel >= MotionSpread.leastTravel else { return [model.turn] }
        let count = min(Int(min(travel, 1000).rounded(.up)) + 1, all.count)
        guard count < all.count else { return all }
        return (0..<count).map { i in
            let at = Double(i) * Double(all.count - 1) / Double(count - 1)
            let k = min(Int(at), all.count - 2), f = at - Double(k), a = all[k], b = all[k + 1]
            return Turn3D(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f, z: a.z + (b.z - a.z) * f)
        }
    }

    private struct Uniforms {
        /// Turns and scales the object into pixels from its middle, then the
        /// same for the ways it faces (`ObjectMesh.Stance`).
        var turn: simd_float3x3
        var facing: simd_float3x3
        var upright: simd_float3x3
        /// Towards the light.
        var light: SIMD3<Float>
        /// The colour over the file's, linear; `recolors` when there is one.
        var color: SIMD3<Float>
        /// The middle in the picture, half its size, and how far the object
        /// reaches in depth, all in pixels.
        var middle: SIMD2<Float>
        var half: SIMD2<Float>
        var scale: Float
        var deep: Float
        /// How much nearer to the eye a pixel towards it is.
        var near: Float
        var recolors: UInt32
        var shades: UInt32
        /// What each drawing counts for in the average.
        var share: Float
        /// Whether the drawing says what each surface covers, not its colour.
        var covers: UInt32
    }

    /// Where a part is in the object, and the same for the ways it faces.
    private struct Move {
        var place: simd_float4x4
        var facing: simd_float3x3

        init(_ place: simd_float4x4) {
            self.place = place
            let c = place.columns
            let turn = simd_float3x3(SIMD3(c.0.x, c.0.y, c.0.z), SIMD3(c.1.x, c.1.y, c.1.z), SIMD3(c.2.x, c.2.y, c.2.z))
            facing = abs(turn.determinant) > 1e-20 ? turn.inverse.transpose : turn
        }
    }

    private struct PaintUniforms {
        var color: SIMD4<Float>
        var cutoff: Float
        var hasPicture: UInt32
        var solid: UInt32
        /// Of the one surface shown, of one a layer in front shows on, or of
        /// neither.
        var mine: UInt32
        var inFront: UInt32
    }

    private func draw(_ mesh: ObjectMesh, as model: ResolvedObject, pose: ObjectMesh.Pose, turns: [Turn3D], box: Size2, pixels: Double, kind: Kind, part: Part?) -> Picture? {
        guard let programs = Self.programs, let buffer = Self.queue?.makeCommandBuffer() else { return nil }
        let shades = kind == .shading, blurs = turns.count > 1
        // By its looks (a mask by Luminance) the other surfaces are black.
        let covers = part != nil && kind == .solid, aside = blurs || shades || covers
        let fit = mesh.fit(in: box)
        let stances = turns.map { mesh.stance($0, perspective: model.perspective, view: model.view, fit: fit, reach: pose.reach) }
        // Not drawn at all with a part of it at the eye, as a flat layer is not.
        var reach = SIMD3<Double>(0, 0, 0)
        for stance in stances {
            guard let one = stance.reach(pose.corners) else { return nil }
            reach = max(reach, one.box * fit)
        }
        guard reach.x.isFinite, reach.y.isFinite, reach.z.isFinite else { return nil }
        // As fine as asked, unless it would be larger than allowed.
        let wide = max(reach.x * 2, 0.01), tall = max(reach.y * 2, 0.01)
        let perPoint = min(pixels, (Self.longestSide - 64) / max(wide, tall), (Self.mostPixels / (wide * tall)).squareRoot())
        // Room for the soft edge, and sides in whole steps, so a turning
        // object's pictures are mostly one size and used again.
        func side(_ points: Double) -> Int { (Int((points * perPoint).rounded(.up)) + 4 + 31) / 32 * 32 }
        let width = side(wide), height = side(tall)
        guard let target = pool.take(width: width, height: height), let samples = samples(width: width, height: height, aside: shades || covers, blurs: blurs) else { return nil }
        // On the layer's own pixels, so its edges are as sharp as a shape's.
        let middle = SIMD2(box.width, box.height) / 2 * perPoint
        let left = (middle.x - Double(width) / 2).rounded(), top = (middle.y - Double(height) / 2).rounded()
        let scale = fit * perPoint
        let light = model.light.direction
        let color = model.color.map { c in
            let v = [c.r, c.g, c.b].map { v -> Float in
                let v = v.isFinite ? min(max(v, 0), 1) : 0
                return Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
            }
            return SIMD3(v[0], v[1], v[2])
        }
        var u = Uniforms(turn: stances[0].turn, facing: stances[0].facing, upright: stances[0].upright,
                         light: SIMD3(Float(light.x), Float(light.y), Float(light.z)), color: color ?? .zero,
                         middle: SIMD2(Float(middle.x - left), Float(middle.y - top)),
                         half: SIMD2(Float(width), Float(height)) / 2, scale: Float(scale),
                         deep: Float(max(reach.z * perPoint, 0.5) * 1.01),
                         near: 0, recolors: color == nil ? 0 : 1, shades: shades ? 1 : 0, share: 1 / Float(turns.count), covers: covers ? 1 : 0)
        for (i, stance) in stances.enumerated() {
            (u.turn, u.facing, u.upright, u.near) = (stance.turn, stance.facing, stance.upright, Float(stance.near / scale))
            guard drawn(mesh, pose, &u, kind: kind, part: part, into: aside ? samples.lit : target.texture, samples, width: width, height: height, buffer) else { return nil }
            guard blurs else { continue }
            // Added up in halves, which keep what each share of 255 leaves over.
            guard laid(over: samples.sum, first: i == 0, programs.sum, from: samples.lit, &u, width: width, height: height, buffer) else { return nil }
        }
        if aside {
            guard laid(over: target.texture, first: true, shades ? programs.shading : covers ? programs.part : programs.copy, from: blurs ? samples.sum : samples.lit, &u,
                       width: width, height: height, buffer) else { return nil }
        }
        buffer.commit()
        // Whole before the screen is handed it.
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        drawings += 1
        return Picture(target, frame: CGRect(x: left / perPoint, y: top / perPoint,
                                             width: Double(width) / perPoint, height: Double(height) / perPoint), pool: pool)
    }

    /// Draws the object once, as `u` has it, into `texture`.
    private func drawn(_ mesh: ObjectMesh, _ pose: ObjectMesh.Pose, _ u: inout Uniforms, kind: Kind, part: Part?, into texture: MTLTexture?, _ samples: Samples, width: Int, height: Int,
                       _ buffer: MTLCommandBuffer) -> Bool {
        guard let programs = Self.programs, let state = Self.depthState, let over = Self.overState, let blank = Self.blank else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = samples.colour
        pass.colorAttachments[0].resolveTexture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.depthAttachment.texture = samples.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1))
        encoder.setVertexBuffer(mesh.corners, offset: 0, index: 0)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        var placed: Int?
        for run in mesh.runs {
            if placed != run.mover {
                var move = Move(pose.moves.indices.contains(run.mover) ? pose.moves[run.mover] : matrix_identity_float4x4)
                encoder.setVertexBytes(&move, length: MemoryLayout<Move>.stride, index: 2)
                placed = run.mover
            }
            let paint = mesh.paints[run.material]
            // Shown through, the far side of a part would come and go with
            // the order of its triangles, so nothing see-through hides what
            // is drawn after it.
            let through = paint.look.blends && kind == .seen
            encoder.setRenderPipelineState(through ? programs.through : programs.solid)
            encoder.setDepthStencilState(through ? over : state)
            var p = PaintUniforms(color: paint.look.color, cutoff: paint.look.cutoff, hasPicture: paint.picture == nil ? 0 : 1, solid: through ? 0 : 1,
                                  mine: part == nil || part?.name == paint.look.name ? 1 : 0, inFront: part?.inFront.contains(paint.look.name) == true ? 1 : 0)
            encoder.setFragmentBytes(&p, length: MemoryLayout<PaintUniforms>.stride, index: 2)
            encoder.setFragmentTexture(paint.picture ?? blank, index: 0)
            encoder.setFragmentSamplerState(Self.sampler(paint.look.edges), index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: run.count, indexType: .uint32,
                                          indexBuffer: mesh.indices, indexBufferOffset: run.start * MemoryLayout<UInt32>.stride)
        }
        encoder.endEncoding()
        return true
    }

    /// Runs `program` over every pixel of the drawing in `from`, into
    /// `texture`: in place of what is there when it is the `first`.
    private func laid(over texture: MTLTexture?, first: Bool, _ program: MTLRenderPipelineState, from: MTLTexture?, _ u: inout Uniforms,
                      width: Int, height: Int, _ buffer: MTLCommandBuffer) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = first ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1))
        encoder.setRenderPipelineState(program)
        encoder.setFragmentTexture(from, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// What a drawing is made in: four samples of colour and depth, which
    /// never leave the GPU's own memory.
    private struct Samples {
        var colour: MTLTexture
        var depth: MTLTexture
        /// The drawing with its samples put together, for shading, one
        /// surface and motion blur to be worked out from.
        var lit: MTLTexture?
        /// Motion blur's drawings added up.
        var sum: MTLTexture?

        init?(width: Int, height: Int, lit: Bool, sum: Bool) {
            guard let device = ObjectMesh.device else { return nil }
            func made(_ format: MTLPixelFormat, samples: Int) -> MTLTexture? {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
                if samples > 1 {
                    d.textureType = .type2DMultisample
                    d.sampleCount = samples
                    d.usage = .renderTarget
                    d.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
                } else {
                    d.usage = [.renderTarget, .shaderRead]
                    d.storageMode = .private
                }
                return device.makeTexture(descriptor: d)
            }
            guard let colour = made(.bgra8Unorm, samples: 4), let depth = made(.depth32Float, samples: 4) else { return nil }
            self.colour = colour
            self.depth = depth
            if lit {
                guard let made = made(.bgra8Unorm, samples: 1) else { return nil }
                self.lit = made
            }
            if sum {
                guard let made = made(.rgba16Float, samples: 1) else { return nil }
                self.sum = made
            }
        }
    }

    private func samples(width: Int, height: Int, aside: Bool, blurs: Bool) -> Samples? {
        guard aside || blurs else {
            if plain?.colour.width != width || plain?.colour.height != height { plain = Samples(width: width, height: height, lit: false, sum: false) }
            return plain
        }
        // One picture large enough for every angle of a turn: a new one for
        // each cost more than all the rest at 4K. Let go when far too large.
        if let worked, !blurs || worked.sum != nil {
            let now = worked.colour
            if now.width >= width, now.height >= height, now.width * now.height <= 4 * width * height { return worked }
        }
        func room(_ side: Int) -> Int { min((side + side / 4 + 255) / 256 * 256, Int(Self.longestSide)) }
        worked = Samples(width: max(room(width), width), height: max(room(height), height), lit: true, sum: blurs || worked?.sum != nil)
        return worked
    }

    private static let queue = ObjectMesh.device?.makeCommandQueue()

    private static let depthState = depth(writes: true)
    private static let overState = depth(writes: false)

    private static func depth(writes: Bool) -> MTLDepthStencilState? {
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .less
        d.isDepthWriteEnabled = writes
        return ObjectMesh.device?.makeDepthStencilState(descriptor: d)
    }

    /// Stands for the picture of a material with none. Never written to.
    nonisolated(unsafe) private static let blank: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        return ObjectMesh.device?.makeTexture(descriptor: d)
    }()

    /// One for each way a picture goes on past its edges, across and down.
    private static let samplers: [MTLSamplerState?] = (0..<9).map { i in
        let modes: [MTLSamplerAddressMode] = [.repeat, .mirrorRepeat, .clampToEdge]
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.maxAnisotropy = 8
        d.sAddressMode = modes[i / 3]
        d.tAddressMode = modes[i % 3]
        return ObjectMesh.device?.makeSamplerState(descriptor: d)
    }

    private static func sampler(_ edges: (across: ObjectMaterial.Edge, down: ObjectMaterial.Edge)) -> MTLSamplerState? {
        func place(_ e: ObjectMaterial.Edge) -> Int { e == .repeats ? 0 : e == .mirrors ? 1 : 2 }
        return samplers[place(edges.across) * 3 + place(edges.down)]
    }

    private struct Programs {
        var solid, through, shading, part, sum, copy: MTLRenderPipelineState
    }

    private static let programs: Programs? = {
        guard let device = ObjectMesh.device, let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "objectVertex")
        d.fragmentFunction = library.makeFunction(name: "objectFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = 4
        guard let solid = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        let c = d.colorAttachments[0]!
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one
        c.sourceAlphaBlendFactor = .one
        c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let through = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        let s = MTLRenderPipelineDescriptor()
        s.vertexFunction = library.makeFunction(name: "shadingVertex")
        s.fragmentFunction = library.makeFunction(name: "shadingFragment")
        s.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let shading = try? device.makeRenderPipelineState(descriptor: s) else { return nil }
        s.fragmentFunction = library.makeFunction(name: "partFragment")
        guard let part = try? device.makeRenderPipelineState(descriptor: s) else { return nil }
        s.fragmentFunction = library.makeFunction(name: "copyFragment")
        guard let copy = try? device.makeRenderPipelineState(descriptor: s) else { return nil }
        s.fragmentFunction = library.makeFunction(name: "shareFragment")
        let a = s.colorAttachments[0]!
        a.pixelFormat = .rgba16Float
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .one
        a.destinationAlphaBlendFactor = .one
        guard let sum = try? device.makeRenderPipelineState(descriptor: s) else { return nil }
        return Programs(solid: solid, through: through, shading: shading, part: part, sum: sum, copy: copy)
    }()

    /// Each surface in its own colour under one soft light, which stays where
    /// it is while the object turns, and a little light from everywhere.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Corner { packed_float3 place; packed_float3 normal; float2 spot; uchar4 color; };
    struct Uniforms {
      float3x3 turn; float3x3 facing; float3x3 upright; float3 light; float3 color; float2 middle; float2 half_; float scale; float deep; float near;
      uint recolors; uint shades; float share; uint covers;
    };
    struct Move { float4x4 place; float3x3 facing; };
    struct Paint { float4 color; float cutoff; uint hasPicture; uint solid; uint mine; uint inFront; };
    struct VOut { float4 position [[position]]; float3 place; float3 normal; float2 spot; float4 color; };

    float3 toLinear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
    float3 srgb(float3 c) { return select(1.055 * pow(max(c, 0.0), 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }

    /// How bright a surface facing `n` is, 1 square on to the light.
    float lightOn(float3 n, float3 light) { return 0.18 + 0.82 * saturate(dot(n, light)); }

    vertex VOut objectVertex(uint i [[vertex_id]], const device Corner* corners [[buffer(0)]], constant Uniforms& u [[buffer(1)]],
                             constant Move& move [[buffer(2)]]) {
      // Files have y up, layers y down.
      const float3 down = float3(1, -1, 1);
      float3 p = u.turn * ((move.place * float4(float3(corners[i].place), 1.0)).xyz * down) * u.scale;
      // The eye is straight in front of the middle: what is nearer to it
      // spreads out from there. Depth runs from 0 nearest to 1 farthest.
      float w = 1.0 - p.z * u.near;
      float2 at = p.xy / u.half_ + (u.middle / u.half_ - 1.0) * w;
      VOut out;
      out.position = float4(at.x, -at.y, (1.0 + u.near * u.deep) * 0.5 * (1.0 - p.z / u.deep), w);
      out.place = p;
      out.normal = u.facing * (move.facing * float3(corners[i].normal) * down);
      out.spot = corners[i].spot;
      float4 c = float4(corners[i].color) / 255.0;
      out.color = float4(toLinear(c.rgb), c.a);
      return out;
    }

    fragment float4 objectFragment(VOut in [[stage_in]], constant Uniforms& u [[buffer(1)]], constant Paint& paint [[buffer(2)]],
                                   texture2d<float> picture [[texture(0)]], sampler edges [[sampler(0)]]) {
      // The surface's own flat side, towards the eye: lit as the side seen,
      // whichever way round the file has it.
      float3 flat_ = cross(dfdx(in.place), dfdy(in.place));
      float l = length(flat_);
      flat_ = l > 0.0 ? flat_ / l : float3(0, 0, 1);
      float3 eye = float3(-in.place.xy * u.near, 1.0 - in.place.z * u.near);
      if (dot(flat_, eye) < 0.0) { flat_ = -flat_; }
      flat_ = normalize(u.upright * flat_);
      float3 n = in.normal;
      l = length(n);
      n = l > 0.0 ? n / l : flat_;
      if (dot(n, flat_) < 0.0) { n = -n; }

      float4 c = paint.color * in.color;
      if (paint.hasPicture != 0) { c *= picture.sample(edges, in.spot); }
      if (paint.cutoff > 0.0 && c.a < paint.cutoff) { discard_fragment(); }
      if (u.covers != 0) { return float4(paint.mine != 0 ? 1.0 : 0.0, paint.inFront != 0 ? 1.0 : 0.0, 0.0, 1.0); }
      float light = lightOn(n, u.light);
      if (u.shades != 0) { return float4(srgb(float3(light)), 1.0); }
      if (u.recolors != 0) { c.rgb = u.color; }
      if (paint.mine == 0) { c.rgb = 0.0; }
      float a = paint.solid != 0 ? 1.0 : saturate(c.a);
      return float4(srgb(c.rgb * light) * a, a);
    }

    struct SOut { float4 position [[position]]; };

    vertex SOut shadingVertex(uint i [[vertex_id]]) {
      SOut out;
      out.position = float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0);
      return out;
    }

    /// One drawing's share of motion blur's average, and the average as it is.
    fragment float4 shareFragment(SOut in [[stage_in]], constant Uniforms& u [[buffer(1)]], texture2d<float> lit [[texture(0)]]) {
      return lit.read(uint2(in.position.xy)) * u.share;
    }
    fragment float4 copyFragment(SOut in [[stage_in]], texture2d<float> lit [[texture(0)]]) {
      return lit.read(uint2(in.position.xy));
    }

    /// One surface as a mask: what it covers of the pixel, out of what the
    /// surfaces in front leave of it (`ObjectPass.Part`).
    fragment float4 partFragment(SOut in [[stage_in]], texture2d<float> lit [[texture(0)]]) {
      float4 c = lit.read(uint2(in.position.xy));
      float left = 1.0 - c.g;
      return float4(left > 0.001 ? saturate(c.r / left) : 0.0);
    }

    /// The light and dark as black and white to lay over a picture. At the
    /// object's edge, where the drawing is part empty, the light is the
    /// covered part's own, and it runs one pixel past it, so the mask's soft
    /// edge has all of it and no line of bare picture shows round the shape.
    fragment float4 shadingFragment(SOut in [[stage_in]], constant Uniforms& u [[buffer(1)]], texture2d<float> lit [[texture(0)]]) {
      int2 at = int2(in.position.xy), most = int2(u.half_ * 2.0) - 1;
      float4 c = lit.read(uint2(at));
      if (c.a <= 0.0) {
        for (int y = -1; y <= 1; y++) {
          for (int x = -1; x <= 1; x++) { c += lit.read(uint2(clamp(at + int2(x, y), int2(0), most))); }
        }
      }
      if (c.a <= 0.0) { return float4(0.0); }
      // Left as it is: a surface between facing the viewer and facing the
      // light. Mostly darkened, as white laid over a picture is a haze.
      float seen = c.r / c.a, facing = srgb(float3(max(lightOn(float3(0, 0, 1), u.light), 0.3))).r;
      float plain = mix(facing, 1.0, 0.5);
      if (seen <= plain) { return float4(0.0, 0.0, 0.0, 1.0 - seen / plain); }
      return float4(0.14 * (seen - plain) / max(1.0 - plain, 0.001));
    }
    """
}
