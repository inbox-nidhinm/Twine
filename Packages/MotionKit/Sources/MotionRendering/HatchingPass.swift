import Foundation
import QuartzCore
import Metal
import IOSurface
import MotionModel

/// Runs the Charcoal Hatching shader (`Hatching`) over a picture of a layer
/// and hands back the hatched picture.
///
/// The shader is Figma's, written again in Metal line for line from the
/// WGSL of the Trupeer library's "Charcoal Hatching" (version 018cd66, 30
/// October 2026), so the two draw the same but for three things, all for
/// the look to hold wherever the layer is drawn:
/// - The lines are a fixed size: `Hatching.gap` in the layer's own points,
///   where Figma counts lines across the width, with the grain and rough
///   edges kept to the gap (see `Hatching`).
/// - Figma draws an effect at about the layer's own size. Twine draws it at
///   the pixels the layer covers on screen or in the export, so lines stay
///   sharp when zoomed or scaled; the gap is counted in the layer's own
///   points, so the lines never change with the zoom. Only the edges' softening follows
///   the real pixels, and each line is drawn as wide as carries the ink
///   Figma's softer one would (`matchedWidth`, `crossedWidth`), so the tone
///   is Figma's at any zoom: compared on the same photo on 3 December 2026,
///   the two match at 1x once Figma's own resampling is allowed for, and
///   without this a 2x picture had lighter highlights and darker shadows.
/// - The picture is the layer drawn by Twine itself (`GlassBehind`, through
///   `CARenderer`): Core Animation on screen will not run a filter of ours
///   (a custom Core Image filter set on a window's layer is never called,
///   3 December 2026), so the effect is drawn off screen everywhere and the
///   canvas and exports show the same picture.
///
/// The shader runs in two steps: the layer's tone, small, then the lines
/// from it at full size (see `draw`).
///
/// Pictures are `IOSurface`s, two or more drawn into in turn, as
/// `GlassBehind`'s are, so the screen never shows one half drawn.
final class HatchingPass {
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    /// Built once, the first time any layer is hatched. Nil without a GPU or
    /// when the shader fails to build, and then hatched layers draw plain.
    nonisolated(unsafe) private static var builtPipeline: Pipelines??
    private static let lock = NSLock()

    /// The two steps: the layer's tone, then the lines drawn from it.
    private struct Pipelines {
        var tone: MTLRenderPipelineState
        var lines: MTLRenderPipelineState
    }

    /// The tone step's picture, kept while its size holds.
    private var tone: MTLTexture?

    private var surfaces: [(surface: IOSurface, texture: MTLTexture)] = []
    private var shown = 0
    private var last: Key?

    private static var pipeline: Pipelines? {
        lock.lock()
        defer { lock.unlock() }
        if let builtPipeline { return builtPipeline }
        var made: Pipelines?
        if let device {
            do {
                let library = try device.makeLibrary(source: source, options: nil)
                func state(_ fragment: String, _ format: MTLPixelFormat) throws -> MTLRenderPipelineState {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = library.makeFunction(name: "hatchVertex")
                    descriptor.fragmentFunction = library.makeFunction(name: fragment)
                    descriptor.colorAttachments[0].pixelFormat = format
                    return try device.makeRenderPipelineState(descriptor: descriptor)
                }
                made = Pipelines(tone: try state("hatchTone", .rg16Float), lines: try state("hatchFragment", .bgra8Unorm))
            } catch {
                made = nil
            }
        }
        builtPipeline = .some(made)
        return made
    }

    /// Whether the shader builds on this Mac. For tests.
    static var isAvailable: Bool { pipeline != nil }

    private static let sampler: MTLSamplerState? = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        return device?.makeSamplerState(descriptor: d)
    }()

    /// `input` (the layer drawn upright, its top row first, premultiplied)
    /// hatched as `hatching` has it; `generation` is the drawer's count of
    /// pictures drawn, so a picture drawn again into the same surface is
    /// hatched again. `layout` is the layer's own size in
    /// points, which every length is measured against; the picture has
    /// `pixelsPerPoint` pixels a point. Nil without a GPU.
    func draw(_ input: IOSurface, generation: Int, hatching: Hatching, layout: CGSize, pixelsPerPoint: Double) -> IOSurface? {
        let width = IOSurfaceGetWidth(input), height = IOSurfaceGetHeight(input)
        guard width > 0, height > 0 else { return nil }
        // The same picture in (the drawer drew nothing new) with the same
        // settings: the same picture out.
        let key = Key(input: ObjectIdentifier(input), generation: generation, hatching: hatching, layout: layout,
                      pixelsPerPoint: pixelsPerPoint)
        if key == last, !surfaces.isEmpty { return surfaces[shown].surface }
        guard let device = Self.device, let queue = Self.queue, let pipeline = Self.pipeline, let sampler = Self.sampler,
              let source = Self.texture(for: input, device: device),
              let next = freeSurface(width: width, height: height),
              let buffer = queue.makeCommandBuffer() else { return nil }

        // The tone at no more than a pixel a point of the layer, as Figma
        // draws the whole effect: it is the dear step (some seventy reads of
        // the picture a pixel), and soft by its nature, so a zoomed or Retina
        // picture's four or more times the pixels buy nothing there.
        let toneWidth = min(width, max(Int(layout.width.rounded(.up)), 1))
        let toneHeight = min(height, max(Int(layout.height.rounded(.up)), 1))
        if tone?.width != toneWidth || tone?.height != toneHeight {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: toneWidth, height: toneHeight,
                                                             mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            tone = device.makeTexture(descriptor: d)
        }
        guard let tone else { return nil }

        var u = Self.uniforms(hatching, layout: layout, pixelsPerPoint: pixelsPerPoint)
        func step(_ state: MTLRenderPipelineState, into target: MTLTexture, reading textures: [MTLTexture]) -> Bool {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
            encoder.setRenderPipelineState(state)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            for (i, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: i) }
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            return true
        }
        guard step(pipeline.tone, into: tone, reading: [source]),
              step(pipeline.lines, into: surfaces[next].texture, reading: [source, tone]) else { return nil }
        buffer.commit()
        // Whole before the screen is handed it.
        buffer.waitUntilCompleted()

        shown = next
        last = key
        return surfaces[shown].surface
    }

    private struct Key: Equatable {
        var input: ObjectIdentifier
        var generation: Int
        var hatching: Hatching
        var layout: CGSize
        var pixelsPerPoint: Double
    }

    /// The shader's settings, laid out as its `Uniforms`: seven rows of
    /// four floats, as Figma's are, the last row carrying the layer's own
    /// size, the line weight and the picture's pixels a point.
    struct Uniforms {
        var lines: SIMD4<Float>
        var hand: SIMD4<Float>
        var tone: SIMD4<Float>
        var extra: SIMD4<Float>
        var paper: SIMD4<Float>
        var ink: SIMD4<Float>
        var size: SIMD4<Float>
    }

    static func uniforms(_ h: Hatching, layout: CGSize, pixelsPerPoint: Double) -> Uniforms {
        Uniforms(lines: SIMD4(Float(h.gap), Float(h.angle), Float(h.crossAngle), Float(h.crossFrom)),
                 hand: SIMD4(Float(h.wobble), Float(h.tooth), Float(h.rough), Float(h.soft)),
                 tone: SIMD4(Float(h.contrast), Float(h.brightness), Float(h.local), Float(h.haze)),
                 extra: SIMD4(Float(h.darkest), Float(h.drag), h.invert ? 1 : 0, Float(h.amount)),
                 paper: SIMD4(Float(h.paper.r), Float(h.paper.g), Float(h.paper.b), Float(h.paper.a)),
                 ink: SIMD4(Float(h.ink.r), Float(h.ink.g), Float(h.ink.b), Float(h.ink.a)),
                 size: SIMD4(Float(max(layout.width, 1)), Float(max(layout.height, 1)), Float(h.weight),
                             Float(max(pixelsPerPoint, 0.01))))
    }

    private static func texture(for surface: IOSurface, device: MTLDevice) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: IOSurfaceGetWidth(surface),
                                                         height: IOSurfaceGetHeight(surface), mipmapped: false)
        d.usage = [.shaderRead]
        d.storageMode = .shared
        return device.makeTexture(descriptor: d, iosurface: surface, plane: 0)
    }

    private func freeSurface(width: Int, height: Int) -> Int? {
        if let first = surfaces.first, first.texture.width != width || first.texture.height != height {
            surfaces = []
            shown = 0
            last = nil
        }
        if let free = surfaces.indices.first(where: { $0 != shown && !surfaces[$0].surface.isInUse }) { return free }
        if surfaces.count < GlassBehind.mostSurfaces, let made = GlassBehind.makeSurface(width: width, height: height) {
            surfaces.append(made)
            return surfaces.count - 1
        }
        return surfaces.isEmpty ? nil : (shown + 1) % surfaces.count
    }

    /// Figma's WGSL in Metal. `size.w` is new: the picture's pixels a point,
    /// where Figma's picture always had about one.
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
      float4 lines;   // gap (the layer's own points), angle, cross angle, cross from
      float4 hand;    // wobble, tooth, rough, soft
      float4 tone;    // contrast, brightness, local, haze
      float4 extra;   // darkest, drag, invert, amount
      float4 paper;
      float4 ink;
      float4 size;    // width, height (the layer's own points), line weight, pixels a point
    };

    struct VOut {
      float4 position [[position]];
      float2 uv;
    };

    vertex VOut hatchVertex(uint vid [[vertex_id]]) {
      // One triangle over the whole picture; uv runs down from the top left.
      float2 p = float2(float((vid << 1) & 2), float(vid & 2));
      VOut out;
      out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
      out.uv = float2(p.x, 1.0 - p.y);
      return out;
    }

    static float hash2(int x, int y) {
      uint h = as_type<uint>(x) * 374761393u + as_type<uint>(y) * 668265263u;
      h = (h ^ (h >> 13u)) * 1274126177u;
      h = h ^ (h >> 16u);
      return float(h) / 4294967295.0;
    }

    static float vnoise(float2 p) {
      float2 i = floor(p);
      float2 f = p - i;
      float2 u = f * f * (3.0 - 2.0 * f);
      int xi = int(i.x);
      int yi = int(i.y);
      float a = hash2(xi, yi);
      float b = hash2(xi + 1, yi);
      float c = hash2(xi, yi + 1);
      float d = hash2(xi + 1, yi + 1);
      return a + (b - a) * u.x + (c - a) * u.y + (a - b - c + d) * u.x * u.y;
    }

    static float sstep(float a, float b, float x) {
      float t = clamp((x - a) / (b - a), 0.0, 1.0);
      return t * t * (3.0 - 2.0 * t);
    }

    static float lumAt(texture2d<float> tex, sampler s, float2 uv) {
      float4 c = tex.sample(s, clamp(uv, float2(0.0), float2(1.0)), level(0.0));
      float3 rgb = c.rgb + float3(1.0 - c.a);
      return dot(rgb, float3(0.2126, 0.7152, 0.0722));
    }

    static float toDark(constant Uniforms& U, float l) {
      float v = clamp((l - 0.5) * U.tone.x + 0.5 + U.tone.y, 0.0, 1.0);
      float d = 1.0 - v;
      return U.extra.z > 0.5 ? 1.0 - d : d;
    }

    // A line's share of ink across its row when its edges are softened over
    // `a` (both in rows): the softened profile summed from the line's middle
    // to halfway to the next.
    static float coverG(float t) {
      return t <= 0.0 ? 0.0 : t >= 1.0 ? t - 0.5 : t * t * t - 0.5 * t * t * t * t;
    }

    static float cover(float hw, float a) {
      return 4.0 * a * (coverG((hw + a) / (2.0 * a)) - coverG((hw + a - 0.5) / (2.0 * a)));
    }

    // The half width that, softened over `a`, carries as much ink as `hw`
    // softened over Figma's `af`: lines stay sharp at any zoom and the tone
    // stays Figma's, where a sharper edge alone thins the faint lines and
    // opens the dark ones' gaps (3 December 2026, against Figma's render).
    static float matchedWidth(float hw, float a, float af) {
      if (abs(a - af) < 0.0001) { return hw; }
      float target = cover(hw, af);
      float lo = -a;
      float hi = 0.5 + a;
      for (int i = 0; i < 10; i = i + 1) {
        float mid = 0.5 * (lo + hi);
        if (cover(mid, a) < target) { lo = mid; } else { hi = mid; }
      }
      return 0.5 * (lo + hi);
    }

    // Where the darker of two softened lines shows, as the crossing lines are
    // drawn: the share of ink left, the two sets taken as falling anywhere
    // on each other. Each line's ink is above level t across the share of its
    // row nearer than hw + a - 2a s, s the softening's inverse at t; these
    // are the inverses at eight levels.
    constant float levels[8] = { 0.152273, 0.276851, 0.372218, 0.458236, 0.541764, 0.627782, 0.723149, 0.847727 };

    static float both(float h1, float h2, float a) {
      float miss = 0.0;
      for (int i = 0; i < 8; i = i + 1) {
        float s = 2.0 * a * levels[i];
        miss = miss + (1.0 - clamp((h1 + a - s) * 2.0, 0.0, 1.0)) * (1.0 - clamp((h2 + a - s) * 2.0, 0.0, 1.0));
      }
      return 1.0 - miss / 8.0;
    }

    // The crossing lines' half width that, over the first lines at `h1`,
    // leaves as much ink as the two at Figma's widths `f1` and `f2` softened
    // over `af`: sharper lines overlap less, so crossed shadows would darken.
    static float crossedWidth(float f1, float f2, float h1, float a, float af) {
      if (abs(a - af) < 0.0001) { return f2; }
      float target = both(f1, f2, af);
      float lo = -a;
      float hi = 0.5 + a;
      for (int i = 0; i < 7; i = i + 1) {
        float mid = 0.5 * (lo + hi);
        if (both(h1, mid, a) < target) { lo = mid; } else { hi = mid; }
      }
      return 0.5 * (lo + hi);
    }

    // A line's distance from the middle of its row, in rows, and the half
    // width Figma draws it at.
    static float2 lineAt(constant Uniforms& U, float2 q, float ang, float d, float seed, float sp) {
      float2 qt = q * (4.456 / sp);
      float ca = cos(ang);
      float sa = sin(ang);
      float a = -q.x * sa + q.y * ca;
      float u = (q.x * ca + q.y * sa) / sp;
      float row = floor(u);
      u = u + U.hand.x * (vnoise(float2(a / (sp * 7.0), row * 3.1 + seed)) - 0.5) * 0.45;
      float dist = abs(u - floor(u) - 0.5) + (vnoise(qt / 1.1 + float2(seed, 0.0)) - 0.5) * 0.22 * U.hand.z;
      float wmod = 0.7 + 0.6 * vnoise(float2(a / (sp * 2.5), row * 7.7 + seed + 40.0));
      // line weight scales every line; darkest line caps how wide the darkest can grow
      return float2(dist, 0.5 * min(U.extra.x, d * wmod * U.size.z));
    }

    // The first step: how light the layer is at each place once softened and
    // its local contrast drawn out (r), and smeared down its column for drag
    // (g). Drawn small, a pixel a point of the layer at most.
    fragment float4 hatchTone(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]],
                              texture2d<float> inputTex [[texture(0)]], sampler samp [[sampler(0)]]) {
      float2 uv = in.uv;
      float2 res = max(U.size.xy, float2(1.0));
      // Measured on a layer about 1400 units wide, so the look holds at any zoom.
      float2 refs = float2(1400.0, 1400.0 * res.y / res.x);

      // soft focus: two rings of taps around the pixel
      float sigma = max(U.hand.w * 1400.0 / 1.7, 0.01);
      float acc = lumAt(inputTex, samp, uv);
      float wsum = 1.0;
      for (int i = 0; i < 12; i = i + 1) {
        float ang = float(i) * 0.5235988;
        float2 o = float2(cos(ang), sin(ang));
        float2 o2 = float2(cos(ang + 0.2618), sin(ang + 0.2618));
        acc = acc + 0.8 * lumAt(inputTex, samp, uv + o * sigma * 0.7 / refs)
                  + 0.35 * lumAt(inputTex, samp, uv + o2 * sigma * 1.6 / refs);
        wsum = wsum + 1.15;
      }
      float l = acc / wsum;

      // local contrast, so a backlit face keeps its features
      float bacc = 0.0;
      for (int i = 0; i < 12; i = i + 1) {
        float ang = float(i) * 0.5235988 + 0.13;
        float2 o = float2(cos(ang), sin(ang));
        bacc = bacc + lumAt(inputTex, samp, uv + o * 30.0 / refs) + lumAt(inputTex, samp, uv + o * 70.0 / refs);
      }
      float blurred = bacc / 24.0;
      l = clamp(l + U.tone.z * (l - blurred), 0.0, 1.0);

      // drag: a vertical smear, only read when it is asked for
      float smeared = l;
      if (U.extra.y > 0.0) {
        float vacc = 0.0;
        for (int k = -4; k <= 4; k = k + 1) {
          vacc = vacc + lumAt(inputTex, samp, uv + float2(0.0, float(k) * 0.03 * refs.y) / refs);
        }
        smeared = vacc / 9.0;
      }
      return float4(l, smeared, 0.0, 1.0);
    }

    // The second step: the lines, grain and colours, at the picture's own pixels.
    fragment float4 hatchFragment(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]],
                                  texture2d<float> inputTex [[texture(0)]], texture2d<float> toneTex [[texture(1)]],
                                  sampler samp [[sampler(0)]]) {
      float2 uv = in.uv;
      float4 src = inputTex.sample(samp, uv, level(0.0));
      float2 tone = toneTex.sample(samp, uv, level(0.0)).rg;
      float2 res = max(U.size.xy, float2(1.0));
      float2 refs = float2(1400.0, 1400.0 * res.y / res.x);
      float2 q = uv * refs;
      // Points of the layer's own a reference unit, as Figma's pixels were.
      float pxPer = res.x / 1400.0;
      float d = toDark(U, tone.r);

      // The gap between lines is in the layer's own points, never under 2.5
      // (Figma's floor), so every layer shows lines of one size. The paper's
      // grain and the lines' rough edges keep to the gap, sized as Figma's
      // are on the user's 786-wide coast photo at its floor (4.456 units a
      // line), so that one draws exactly as in Figma: `qt` measures them.
      float sp = max(U.lines.x, 2.5) / pxPer;
      float2 qt = q * (4.456 / sp);

      // drag: a vertical smear in streaky columns
      float dv = toDark(U, tone.g);
      float m = sstep(0.45, 0.75, vnoise(float2(q.x / (sp * 2.2), 0.5))) * U.extra.y;
      d = mix(d, dv, m);

      // Edges softened over 0.9 of the picture's own pixels, each line as
      // wide as it would be softened over 0.9 of the layer's own points.
      float aaF = 0.9 / (sp * pxPer);
      float aa = aaF / U.size.w;
      float t1 = U.lines.y * M_PI_F / 180.0;
      float t2 = U.lines.z * M_PI_F / 180.0;
      float2 line1 = lineAt(U, q, t1, d, 0.0, sp);
      float h1 = matchedWidth(line1.y, aa, aaF);
      float k1 = sstep(h1 + aa, h1 - aa, line1.x);
      float crossFrom = U.lines.w;
      float d2 = crossFrom < 0.999 ? max(0.0, (d - crossFrom) / max(1.0 - crossFrom, 0.001)) : 0.0;
      if (d2 > 0.0) {
        float2 line2 = lineAt(U, q, t2, d2, 91.0, sp);
        float h2 = crossedWidth(line1.y, line2.y, h1, aa, aaF);
        k1 = max(k1, sstep(h2 + aa, h2 - aa, line2.x));
      }

      // paper tooth: fine fibres plus coarser mottling; dark strokes press harder and skip less
      float tooth = 0.55 * vnoise(qt / 1.3) + 0.3 * vnoise(float2(qt.x / 3.5 + 50.0, qt.y / 9.0 + 50.0)) + 0.15 * vnoise(qt / 20.0);
      float grainT = U.hand.y;
      float held = sstep(grainT - 0.22, grainT + 0.12, tooth + 0.38 * d);
      float inkAmt = clamp(max(k1 * held, U.tone.w * d * d * (0.3 + 0.7 * tooth)), 0.0, 1.0);
      float fib = 0.965 + 0.05 * vnoise(float2(qt.x / 2.0, qt.y / 6.0)) + 0.02 * vnoise(qt / 40.0);
      float3 col = U.paper.rgb * fib * (1.0 - inkAmt) + U.ink.rgb * inkAmt;

      // premultiplied: keep the layer's own alpha
      float4 drawn = float4(col * src.a, src.a);
      return mix(src, drawn, clamp(U.extra.w, 0.0, 1.0));
    }
    """
}
