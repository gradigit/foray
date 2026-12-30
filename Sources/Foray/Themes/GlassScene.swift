import Metal
import QuartzCore
import simd

/// A bundle of light fibres that leaves the left edge, goes round, and comes home. Blue on the way out, ice on the way back.
/// First run: each step sends it further out. Update: the lit share of the line is the share of the download.
final class GlassScene: ThemeScene {
  /// As `Cable` in the shader.
  private struct Cable {
    var res = SIMD2<Float>(), pointer = SIMD2<Float>()
    var ground0 = SIMD4<Float>(), ground1 = SIMD4<Float>()
    var time: Float = 0, segments: Float = 220, dpr: Float = 2, twist: Float = 13, flow: Float = 0.13
    var pulse: Float = -1, pulseLight: Float = 0, lit0: Float = 0, lit: Float = -1
    var count: Float = 140, near: Float = 0, paper: Float = 0
  }
  private let device: MTLDevice
  private let fibres, develop: MTLRenderPipelineState
  private let smooth: MTLSamplerState
  private var light: MTLTexture?
  /// How strongly the pointer is felt, 0...1, for each place: it comes and goes softly.
  private var near = [SceneState.Place: (amount: Double, at: CGPoint, time: CFTimeInterval)]()

  init(_ device: MTLDevice) throws {
    self.device = device
    let library = try device.makeLibrary(source: Self.shader, options: nil)
    let line = MTLRenderPipelineDescriptor()
    line.vertexFunction = library.makeFunction(name: "fibre")
    line.fragmentFunction = library.makeFunction(name: "fibreLight")
    let add = line.colorAttachments[0]!
    add.pixelFormat = .rg11b10Float  // half the memory of RGBA16F, and light needs no alpha
    add.isBlendingEnabled = true
    (add.sourceRGBBlendFactor, add.destinationRGBBlendFactor) = (.one, .one)
    fibres = try device.makeRenderPipelineState(descriptor: line)
    let post = MTLRenderPipelineDescriptor()
    post.vertexFunction = library.makeFunction(name: "whole")
    post.fragmentFunction = library.makeFunction(name: "develop")
    post.colorAttachments[0].pixelFormat = .bgra8Unorm
    develop = try device.makeRenderPipelineState(descriptor: post)
    let s = MTLSamplerDescriptor()
    (s.minFilter, s.magFilter, s.mipFilter) = (.linear, .linear, .linear)
    guard let sampler = device.makeSamplerState(descriptor: s) else { throw CocoaError(.featureUnsupported) }
    smooth = sampler
  }

  func moves(_ s: SceneState) -> Bool {
    if let e = s.event, e < Self.pulseLength * 1.35 + 0.05 { return true }
    if let n = near[s.place], abs(n.amount - (s.pointer == nil ? 0 : 1)) > 0.01 { return true }
    switch s.place {
    case .firstRun: return true
    case .update: return false  // each byte that arrives draws the next frame
    case .preview: return s.time < Self.settle * 5
    }
  }

  private static let pulseLength = 0.95, settle = 12.0
  /// The time the fibres turn and flow by. An update has no clock but its bytes, and a preview comes to rest,
  /// so both can sleep and wake without a jump.
  private func clock(_ s: SceneState) -> Double {
    switch s.place {
    case .firstRun: return s.time
    case .update: return 14 + s.progress * 10
    case .preview: return 4 + Self.settle * (1 - exp(-s.time / Self.settle))
    }
  }

  func draw(_ s: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
    let path = Self.sample(Self.route(s))
    var c = Cable()
    c.res = SIMD2(Float(target.width), Float(target.height))
    c.dpr = Float(s.scale)
    c.time = Float(clock(s))
    c.pointer = feel(s) * c.dpr
    c.near = Float(near[s.place]?.amount ?? 0)
    if let event = s.event, event < Self.pulseLength * 1.35 {
      let p = event / Self.pulseLength
      c.pulse = Float((p < 1 ? 1 - pow(1 - p, 1.7) : 1 + (p - 1) * 0.6) * 1.02)
      c.pulseLight = Float(0.8 * min(1, max(0, (1.35 - p) * 4)))
    }
    if s.place == .update {
      // From where the line enters the picture to where it leaves it.
      let a = path.first { $0.x >= 0 }?.w ?? 0, b = path.last { $0.x >= 0 }?.w ?? 1
      c.lit0 = a
      c.lit = a + (b - a) * Float(s.progress)
    }
    c.paper = s.dark ? 0 : 1
    c.ground0 = s.dark ? SIMD4(0.022, 0.034, 0.082, 1) : SIMD4(0.90, 0.935, 0.985, 1)
    c.ground1 = s.dark ? SIMD4(0.008, 0.012, 0.028, 1) : SIMD4(0.80, 0.86, 0.955, 1)

    guard let light = canvas(target.width, target.height) else { return }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = light
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    if let e = commands.makeRenderCommandEncoder(descriptor: pass) {
      e.setRenderPipelineState(fibres)
      e.setVertexBytes(&c, length: MemoryLayout<Cable>.stride, index: 0)
      e.setVertexBytes(path, length: MemoryLayout<SIMD4<Float>>.stride * path.count, index: 1)
      e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: (Int(c.segments) + 1) * 2, instanceCount: Int(c.count))
      e.endEncoding()
    }
    if let e = commands.makeBlitCommandEncoder() {
      e.generateMipmaps(for: light)
      e.endEncoding()
    }
    let out = MTLRenderPassDescriptor()
    out.colorAttachments[0].texture = target
    out.colorAttachments[0].loadAction = .dontCare
    if let e = commands.makeRenderCommandEncoder(descriptor: out) {
      e.setRenderPipelineState(develop)
      e.setFragmentBytes(&c, length: MemoryLayout<Cable>.stride, index: 0)
      e.setFragmentTexture(light, index: 0)
      e.setFragmentSamplerState(smooth, index: 0)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      e.endEncoding()
    }
  }

  private func canvas(_ w: Int, _ h: Int) -> MTLTexture? {
    if let light, light.width == w, light.height == h { return light }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg11b10Float, width: w, height: h, mipmapped: true)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .private
    d.mipmapLevelCount = min(d.mipmapLevelCount, 8)
    light = device.makeTexture(descriptor: d)
    return light
  }

  /// Where the pointer is felt. It keeps its last place while it fades.
  private func feel(_ s: SceneState) -> SIMD2<Float> {
    let now = CACurrentMediaTime()
    var n = near[s.place] ?? (0, .zero, now)
    n.amount += ((s.pointer == nil ? 0 : 1) - n.amount) * (1 - exp(-7 * min(1.0 / 30, now - n.time)))
    if s.pointer == nil, n.amount < 0.01 { n.amount = 0 }
    if let p = s.pointer { n.at = p }
    n.time = now
    near[s.place] = n
    return SIMD2(Float(n.at.x), Float(n.at.y))
  }

  /// Control points: x, y and the bundle's radius, in points from the top left.
  static func route(_ s: SceneState) -> [SIMD3<Double>] {
    let w = s.size.width, h = s.size.height, k = min(1.3, max(0.55, h / 300))
    var reach = 1.0, tall = 0.8
    if s.place == .firstRun {
      // The six steps of the first run hold things of different heights; the line makes room for each.
      let heights = [0.56, 1, 0.71, 0.83, 0.91, 0.81], at = s.progress * 5, i = min(4, Int(at))
      (reach, tall) = (s.progress, heights[i] + (heights[i + 1] - heights[i]) * (at - Double(i)))
    }
    let ry = h * 0.35 * tall, rx = min(w * 0.17, ry * 1.25), cx = w * (0.40 + 0.38 * reach), cy = h * 0.49
    let bend = cx - rx * 0.42, top = cy - ry, bottom = cy + ry
    var p = [SIMD3(-w * 0.08, top + 12 * k, 40 * k), SIMD3(bend * 0.18, top + 7 * k, 28 * k), SIMD3(bend * 0.56, top + 1 * k, 18 * k)]
    let radii = [12, 9.6, 8.6, 8, 8, 8, 8.6, 9.6, 12]
    p.append(SIMD3(bend, top, 13 * k))
    for (i, r) in radii.enumerated() {
      let a = (-90 + 22.5 * Double(i)) * .pi / 180
      p.append(SIMD3(cx + rx * max(0, cos(a)), cy + ry * sin(a), r * k))
    }
    p.append(SIMD3(bend, bottom, 13 * k))
    p += [SIMD3(bend * 0.56, bottom + 3 * k, 18 * k), SIMD3(bend * 0.18, bottom + 11 * k, 28 * k), SIMD3(-w * 0.08, bottom + 20 * k, 40 * k)]
    return p.map { $0 * SIMD3(repeating: s.scale) }
  }

  /// 256 steps of x, y, radius and share of the length. Slopes weigh each side by its length, so a long run
  /// into a short bend neither bulges nor bunches.
  static func sample(_ p: [SIMD3<Double>]) -> [SIMD4<Float>] {
    let n = p.count - 1
    func gap(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { hypot(b.x - a.x, b.y - a.y) }
    var at = [0.0]
    for i in 0..<n { at.append(at[i] + max(1, gap(p[i], p[i + 1]))) }
    let slope = p.indices.map { i -> SIMD3<Double> in
      if i == 0 { return (p[1] - p[0]) / at[1] }
      if i == n { return (p[n] - p[n - 1]) / (at[n] - at[n - 1]) }
      let a = at[i] - at[i - 1], b = at[i + 1] - at[i]
      return ((p[i] - p[i - 1]) / a * b + (p[i + 1] - p[i]) / b * a) / (a + b)
    }
    var j = 0, length = 0.0, last = p[0]
    var out = [SIMD4<Float>]()
    out.reserveCapacity(256)
    for i in 0..<256 {
      let d = Double(i) / 255 * at[n]
      while j < n - 1, at[j + 1] < d { j += 1 }
      let h = at[j + 1] - at[j], t = (d - at[j]) / h, t2 = t * t, t3 = t2 * t
      let from = p[j] * (2 * t3 - 3 * t2 + 1) + slope[j] * ((t3 - 2 * t2 + t) * h)
      let q = from + p[j + 1] * (3 * t2 - 2 * t3) + slope[j + 1] * ((t3 - t2) * h)
      length += gap(last, q)
      last = q
      out.append(SIMD4(Float(q.x), Float(q.y), Float(max(2, q.z)), Float(length)))
    }
    for i in out.indices { out[i].w /= Float(length) }
    return out
  }

  private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Cable {
      float2 res, pointer; float4 ground0, ground1;
      float time, segments, dpr, twist, flow, pulse, pulseLight, lit0, lit, count, near, paper;
    };
    float h(float n) { return fract(sin(n * 127.1 + 3.7) * 43758.5453); }
    float h1(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float3 lightAt(float u) {  // leaves blue, whitens at the turn, comes home ice
      float3 c = mix(float3(.03, .13, .95), float3(.16, .40, 1.), smoothstep(0., .42, u));
      c = mix(c, float3(.72, .86, 1.), smoothstep(.36, .62, u));
      return mix(c, float3(.90, .95, 1.), smoothstep(.7, 1., u));
    }
    float4 along(constant float4 *way, float u) {
      float x = clamp(u, 0., 1.) * 255.; int i = int(x);
      return mix(way[i], way[min(i + 1, 255)], x - float(i));
    }
    // One fibre winds round the way: xy on screen, z toward us.
    float3 place(constant Cable &c, constant float4 *way, float u, float id) {
      float4 p = along(way, u);
      float2 t = normalize(along(way, u + .006).xy - along(way, u - .006).xy + 1e-5), n = float2(-t.y, t.x);
      float r = sqrt(h(id + .3)), ang = 6.2832 * h(id) + u * c.twist * (.7 + .6 * h(id + 9.)) + c.time * .12;
      float loose = smoothstep(14., 90., p.z);
      float o = cos(ang) * r * p.z * mix(1., .75, loose)
        + loose * p.z * .55 * sin(u * (9. + 7. * h(id + 5.)) + 6.28 * h(id + 2.) + c.time * (.10 + .12 * h(id + 7.)));
      float2 q = p.xy + n * o, d = q - c.pointer;
      // Pushed aside softly: a fibre right under the pointer must not jump from one side to the other.
      float near = exp(-dot(d, d) / (110. * 110. * c.dpr * c.dpr)) * c.near;
      q += d / (length(d) + 12. * c.dpr) * near * 30. * c.dpr * (.4 + .6 * h(id + 4.));
      return float3(q, sin(ang) * r);
    }
    struct Fibre { float4 at [[position]]; float3 light; float side; };
    vertex Fibre fibre(uint v [[vertex_id]], uint i [[instance_id]], constant Cable &c [[buffer(0)]], constant float4 *way [[buffer(1)]]) {
      float id = float(i), k = float(v >> 1) / c.segments, side = float(v & 1) * 2. - 1.;
      float4 w0 = along(way, k);
      float3 p = place(c, way, k, id), a = place(c, way, k - 1. / c.segments, id), b = place(c, way, k + 1. / c.segments, id);
      float2 t = normalize(b.xy - a.xy + 1e-5), n = float2(-t.y, t.x);
      float w = (.55 + .75 * h(id + 8.) * h(id + 8.) + .35 * max(p.z, 0.)) * c.dpr;
      float s = w0.w, size = clamp(w0.z / (26. * c.dpr), .10, 1.6), front = max(.5 + .5 * p.z, 0.), loose = smoothstep(14., 90., w0.z);
      float f = fract(s * (1.2 + 1.6 * h(id + 6.)) - c.time * c.flow * (.6 + .8 * h(id + 1.)) + h(id + 3.));
      float run = smoothstep(0., .75, f) * (1. - smoothstep(.93, 1., f)), own = .12 + 1.35 * pow(h(id + 11.), 2.6);
      float l = mix(.16, 1., smoothstep(0., .62, s)) * (.10 + .42 * front * front + .65 * run * run) * own * mix(1.15, .50, smoothstep(.36, .60, s));
      l *= mix(1., .62, loose) * pow(size, .72) * sqrt(150. / c.count);
      float3 L = lightAt(clamp(s + .10 * (h(id + 12.) - .5), 0., 1.));
      if (c.lit >= 0.) {  // the arrived share is lit, the rest only shows the way
        float js = s + .004 * (h(id + 14.) - .5);
        float on = (1. - smoothstep(c.lit - .0015, c.lit + .0015, js)) * smoothstep(c.lit0 - .0015, c.lit0 + .0015, js);
        l = mix(.075, .60, on) * pow(size, .6) * (.25 + .6 * front * front) * own;
        L = mix(float3(.10, .24, .95), float3(.84, .93, 1.), on);
      }
      float2 d = p.xy - c.pointer;  // and the pointer lights what it is near
      l *= 1. + .9 * c.near * exp(-dot(d, d) / (90. * 90. * c.dpr * c.dpr));
      float ahead = max((c.pulse - s) * (c.pulse > s ? 15. : 60.), 0.), behind = max((s - c.pulse) * 60., 0.);
      float pulse = exp(-ahead * ahead - behind * behind) * c.pulseLight, flash = h(id + 13.);
      Fibre o;
      o.light = L * l + mix(L, float3(1.), .55) * pulse * (.12 + 1.1 * flash * flash) * pow(size, .6) * sqrt(150. / c.count);
      float2 q = p.xy + n * side * (w + .7);
      o.at = float4(q.x / c.res.x * 2. - 1., 1. - q.y / c.res.y * 2., 0., 1.);
      o.side = side * (w + .7) / w;
      return o;
    }
    fragment float4 fibreLight(Fibre i [[stage_in]]) { return float4(i.light * (1. - smoothstep(.55, 1.35, abs(i.side))), 1.); }

    struct Whole { float4 at [[position]]; float2 uv; };
    vertex Whole whole(uint v [[vertex_id]]) {
      float2 p = float2((v << 1) & 2, v & 2);
      return { float4(p.x * 2. - 1., 1. - p.y * 2., 0., 1.), p };
    }
    // Cubic reading of a small copy, or the glow shows its squares.
    float3 soft(texture2d<float> s, sampler m, float2 uv, uint size) {
      float2 z = float2(s.get_width(size), s.get_height(size)), p = uv * z - .5, f = fract(p);
      p -= f;
      float2 w0 = (1. - f) * (1. - f) * (1. - f) / 6., w1 = (4. - 6. * f * f + 3. * f * f * f) / 6., w3 = f * f * f / 6., w2 = 1. - w0 - w1 - w3;
      float2 a = w0 + w1, b = w2 + w3, x = (p - .5 + w1 / a) / z, y = (p + 1.5 + w3 / b) / z;
      auto l = level(float(size));
      return ((s.sample(m, x, l) * a.x + s.sample(m, float2(y.x, x.y), l) * b.x) * a.y
        + (s.sample(m, float2(x.x, y.y), l) * a.x + s.sample(m, y, l) * b.x) * b.y).rgb;
    }
    fragment float4 develop(Whole i [[stage_in]], constant Cable &c [[buffer(0)]], texture2d<float> s [[texture(0)]], sampler m [[sampler(0)]]) {
      // The mockup drew at 1.5 pixels a point; the glow keeps its size in points at any scale.
      float o = clamp(log2(c.dpr / 1.5), 0., 1.), much[] = { 0., .40, .36, .34, .36, .34, 0. };
      float3 glow = 0.;
      for (uint k = 1; k < 7; k++) glow += soft(s, m, i.uv, k + 1) * mix(much[k], much[k - 1], o);
      float3 l = s.sample(m, i.uv, level(0)).rgb * 1.05 + glow * float3(.72, .86, 1.12);
      float3 ground = mix(c.ground1.rgb, c.ground0.rgb, clamp(1. - i.uv.y + .15 * (i.uv.x - .5), 0., 1.)), out;
      float grain = h1(i.at.xy) - .5;
      if (c.paper > .5) {  // by day the light is ink on pale glass
        float ink = 1. - exp(-dot(l, float3(.3, .5, .45)) * 1.5);
        out = mix(ground, float3(.20, .40, .95), ink * .62) + grain * .028;
      } else {
        out = ground + (1. - exp(-l * 1.5));
        out += grain * .034 * (.35 + out);
      }
      return float4(out, 1.);
    }
    """
}
