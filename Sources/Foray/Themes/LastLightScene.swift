import AppKit
import Metal

/// A dark body, its lit edge, and a star that travels along that edge. One full-screen shader, no textures but the grain.
/// Always dark, on a light Mac too.
final class LastLightScene: ThemeScene {
  /// Where the light is, in points from the top left. `angle` is the star's place: 0 at the top of the body, clockwise.
  struct View {
    var center: SIMD2<Float>
    var radius, angle, unit: Float
    var amount: Float = 1, grain: Float = 1, star: Float = 1, dots: Float = 1, trail: Float = 0, direction: Float = 1
    var size: Float = 0.8, warm: Float = 1, core: Float = 1.5
  }

  private let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState, grain: MTLTexture

  init(_ device: MTLDevice) throws {
    self.device = device
    let library = try device.makeLibrary(source: Self.source, options: nil), pipe = MTLRenderPipelineDescriptor()
    pipe.vertexFunction = library.makeFunction(name: "lastLightCorner")
    pipe.fragmentFunction = library.makeFunction(name: "lastLight")
    pipe.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: pipe)
    guard let queue = device.makeCommandQueue(), let grain = Self.makeGrain(device) else { throw Failure("No memory for the scene") }
    (self.queue, self.grain) = (queue, grain)
  }

  /// Nothing drifts by itself, so a scene at rest costs nothing: only the flare moves, besides the progress and the pointer.
  func moves(_ state: SceneState) -> Bool { (state.event ?? .infinity) < Self.flare }
  private static let flare = 0.7

  func draw(_ state: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
    let light = LastLight.at(state.hour)
    var view = Self.view(state)
    if let t = state.event, t < Self.flare { view.amount *= 1 + (state.place == .firstRun ? 0.22 : 0.35) * Float(sin(.pi * t / Self.flare)) }
    // Light stays behind a moving star, more the faster it goes.
    view.trail = Float(min(1, abs(state.speed) * 1.2))
    if state.speed < 0 { view.direction *= -1 }
    encode(view, light, scale: Float(state.scale), into: target, with: commands)
  }

  private static func view(_ s: SceneState) -> View {
    let w = Float(s.size.width), h = Float(s.size.height), p = Float(s.progress)
    var view: View, lean: Float
    switch s.place {
    case .firstRun:
      // A wide, nearly level edge. The star goes out by stops, and the last quarter brings it home.
      let f = w / 940, r = 2400 * f, x = w * (0.13 + 0.56 * (p < 0.75 ? p / 0.75 : (1 - p) / 0.25))
      view = View(center: SIMD2(w / 2, min(146 * f, h / 2) + r), radius: r, angle: asin((x - w / 2) / r), unit: 560 * f)
      view.direction = p < 0.75 ? 1 : -1
      lean = 0.004
    case .update:
      // The star's place is the real progress.
      let tall = max(h, w * 0.6), r = 1.55 * tall
      view = View(center: SIMD2(0.16 * w, 0.45 * h + r), radius: r, angle: -0.04 + 0.62 * p, unit: 0.95 * tall)
      lean = 0.01
    case .preview:
      // Out and back. At rest it stands higher on the shoulder at midday, lower at night.
      let tall = max(h, w * 0.55), r = 1.3 * tall, rest = 0.35 - 0.08 * cos(Float(s.hour - 13) / 12 * .pi)
      view = View(center: SIMD2(0.2 * w, 0.4 * h + r), radius: r, angle: rest - 0.5 * sin(.pi * p), unit: 0.94 * tall)
      view.direction = p < 0.5 ? -1 : 1
      lean = 0.03
    }
    if let at = s.pointer {
      // The star leans to the pointer. Nothing at the view's border, so it does not jump when the pointer comes or goes.
      let u = Float(at.x) / w * 2 - 1, v = Float(at.y) / h * 2 - 1
      view.angle += lean * 2.6 * u * max(0, 1 - u * u) * max(0, 1 - v * v)
    }
    return view
  }

  /// A square picture, for the icon.
  func picture(_ view: View, _ light: LastLight, side: Int, scale: Float) -> CGImage? {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
    d.usage = .renderTarget
    d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer() else { return nil }
    encode(view, light, scale: scale, into: texture, with: commands)
    commands.commit()
    commands.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
    return CGContext(
      data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
  }

  private func encode(_ v: View, _ light: LastLight, scale: Float, into target: MTLTexture, with commands: MTLCommandBuffer) {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
    // The same order as `Uniforms` below: 32 bit floats in rows of four.
    let uniforms: [SIMD4<Float>] = light.colors.map { SIMD4($0, 0) } + [
      SIMD4(v.center.x, v.center.y, v.radius, v.angle), SIMD4(v.unit, scale, light.amount * v.amount, light.reach),
      SIMD4(v.grain, v.star, light.stars * v.dots, v.trail), SIMD4(v.direction, v.size, v.warm, v.core),
    ]
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(uniforms, length: MemoryLayout<SIMD4<Float>>.stride * uniforms.count, index: 0)
    encoder.setFragmentTexture(grain, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }

  /// Four fields of soft noise that repeat every 256 pixels. Always the same, so the speckle never crawls.
  private static func makeGrain(_ device: MTLDevice) -> MTLTexture? {
    let n = 256
    var seed: UInt32 = 7
    func random() -> Float {
      seed = seed &* 1_664_525 &+ 1_013_904_223
      return Float(seed) / 4_294_967_296
    }
    func soft() -> Float { random() + random() + random() - 1.5 }
    let raw = (0..<n * n).map { _ in SIMD4<Float>(soft(), soft(), soft(), soft()) }
    var bytes = [SIMD4<UInt8>](repeating: .zero, count: n * n)
    raw.withUnsafeBufferPointer { raw in
      for y in 0..<n {
        for x in 0..<n {
          let right = (x + 1) % n, below = (y + 1) % n * n, row = y * n
          let near = (raw[row + right] + raw[below + x]) * 0.30
          let v = raw[row + x] * 0.86 + near + raw[below + right] * 0.12
          bytes[row + x] = SIMD4<UInt8>((v * 122 + 127.5).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255)), rounding: .towardZero)
        }
      }
    }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
    let texture = device.makeTexture(descriptor: d)
    texture?.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n * 4)
    return texture
  }

  private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms {
      float4 c[6];  // void, deep, body, ice, pearl, warm in Oklab
      float2 cen; float R, A;
      float unit, dpr, exposure, reach;
      float grain, star, dots, trail;
      float dir, size, warm, core;
    };
    vertex float4 lastLightCorner(uint i [[vertex_id]]) {
      return float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1);
    }
    static float3 rgb(float3 c) {
      float l = c.x + .3963377774 * c.y + .2158037573 * c.z, m = c.x - .1055613458 * c.y - .0638541728 * c.z, s = c.x - .0894841775 * c.y - 1.291485548 * c.z;
      l *= l * l; m *= m * m; s *= s * s;
      return max(float3(4.0767416621 * l - 3.3077115913 * m + .2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - .3413193965 * s,
                        -.0041960863 * l - .7034186147 * m + 1.707614701 * s), 0);
    }
    // The way from the void through blue to pearl, as one smooth curve.
    static float3 road(float t, constant Uniforms &u) {
      t = saturate(t) * 4;
      int i = min(int(t), 3);
      float f = t - i, f2 = f * f, f3 = f2 * f;
      float3 a = u.c[max(i - 1, 0)].xyz, b = u.c[i].xyz, c = u.c[i + 1].xyz, d = u.c[min(i + 2, 4)].xyz;
      float3 m0 = i == 0 ? c - b : (c - a) * .5, m1 = i == 3 ? c - b : (d - b) * .5;
      return rgb((2 * f3 - 3 * f2 + 1) * b + (f3 - 2 * f2 + f) * m0 + (3 * f2 - 2 * f3) * c + (f3 - f2) * m1);
    }
    static float3 under(float t, constant Uniforms &u) {
      t = saturate(t);
      return rgb(mix(mix(u.c[0].xyz, u.c[5].xyz, smoothstep(0, .62, t)), u.c[4].xyz, smoothstep(.66, 1, t)));
    }
    // How far along the edge a point is from the star.
    static float along(float2 q, constant Uniforms &u) {
      float a = atan2(q.x, -q.y) - u.A + M_PI_F;
      return (a - 2 * M_PI_F * floor(a / (2 * M_PI_F)) - M_PI_F) * u.R / u.unit;
    }
    static float3 light(float2 p, constant Uniforms &u) {
      float2 q = p - u.cen;
      float d = (length(q) - u.R) / u.unit, s = along(q, u), as = sqrt(s * s + .0016) - .04;
      float near = exp(-as * 2.6), wide = exp(-as * .95);
      float back = u.trail * exp(-max(-s * u.dir, 0.) / .55) * (1 - smoothstep(-.02, .02, s * u.dir));
      float k = smoothstep(-.0035, .0045, d);
      float3 body = 0, sky = 0;
      // The film above the edge, and the thin warm light below it. Each pixel needs one of them, only the edge both.
      if (k > 0) {
        float up = max(d, 0.) / u.reach;
        float t = (.50 * exp(-pow(up / .058, .92)) * (.34 * wide + .66 * near + .55 * back) + .53 * exp(-pow(up / .34, 1.15)) * (.05 + .95 * wide)
          + .10 * exp(-length(float2(d, s * .8)) / .10) * u.star) * u.exposure;
        sky = road(t, u);
      }
      if (k < 1) {
        float dn = max(-d, 0.);
        float b = (.80 * exp(-pow(dn / .0105, .9)) * (.02 + .55 * wide + .43 * near + .4 * back) + .16 * exp(-dn / .060) * near * near
          + .12 * exp(-length(float2(d, s)) / .04) * u.star) * u.warm * min(u.exposure, 1.1);
        body = under(b, u);
      }
      return mix(body, sky, k);
    }
    static float hash(float2 p) {
      p = fract(p * float2(.1031, .1030));
      p += dot(p, p.yx + 33.33);
      return fract((p.x + p.y) * p.x * 1.7 + p.y);
    }
    fragment float4 lastLight(float4 at [[position]], constant Uniforms &u [[buffer(0)]], texture2d<float> grain [[texture(0)]]) {
      constexpr sampler tile(filter::linear, address::repeat);
      float2 px = at.xy / u.dpr;
      float4 n = grain.sample(tile, px / (256 * u.size)) * 2 - 1;
      float d0 = (length(px - u.cen) - u.R) / u.unit;
      float a = smoothstep(.004, .10, abs(d0)) * (d0 < 0 ? .12 : 1) * u.grain;  // the edge itself stays clean
      float3 c = light(px + n.xy * a * .036 * u.unit, u);
      float l = dot(c, float3(.25, .6, .15));
      c *= 1 + n.z * u.grain * (.10 + .22 * a);
      // Small bright flecks, in the middle tones only.
      c += rgb(u.c[3].xyz) * smoothstep(.62, .80, n.w) * a * smoothstep(.004, .05, l) * (1 - smoothstep(.25, .7, l)) * .30 * u.grain;
      // Far stars: few, still, never on the lit part.
      if (u.dots > 0 && d0 > 0) {
        float2 g = floor(px / 38);
        float e = hash(g + 4.1);
        if (e > .80) {
          float2 z = (g + .15 + .7 * float2(hash(g + .7), hash(g + 9.3))) * 38;
          float w = .55 + .7 * pow(hash(g + 2.2), 6.);
          c += mix(rgb(u.c[3].xyz), rgb(u.c[4].xyz), hash(g + 5)) * exp(-dot(px - z, px - z) / (w * w)) * u.dots * (e - .76) * 3.2 * (1 - smoothstep(0, .10, l));
        }
      }
      // The star: a round point whose flare runs along the edge. The light steps back round it, so it reads as a point.
      float2 q = px - u.cen, v = (q - u.R * float2(sin(u.A), -cos(u.A))) / u.unit;
      float r = length(v), s = along(q, u), big = step(1.5, u.core);
      float core = exp(-pow(r / (.0135 * u.core), mix(2.6, 7., big))), halo = .30 * exp(-max(r - .013 * (u.core - 1), 0.) / .022) * (d0 < 0 ? .45 : 1);
      float flare = exp(-abs(d0) / (.0014 + .004 * exp(-abs(s) / .04))) * exp(-abs(s) / .15) * .8;
      float ray = exp(-abs(s) / .0012) * exp(-abs(d0) / .020) * .45 * step(0, d0);
      c *= 1 - mix(.30, .40, big) * exp(-pow(r / (.036 * mix(1., u.core, .62)), mix(2., 4., big))) * u.star;
      float3 pearl = rgb(u.c[4].xyz), warm = rgb(u.c[5].xyz);
      c += (pearl * (core * 1.5 + ray) + mix(pearl, warm, d0 < 0 ? .6 : 0) * halo + mix(pearl, warm, .25) * flare) * u.star;
      c /= 1 + max(max(c.r, max(c.g, c.b)) - 1, 0.);
      c = mix(c * 12.92, 1.055 * pow(max(c, 0), 1 / 2.4) - .055, step(.0031308, c));
      // Half a step of noise, or the dark blues would band.
      return float4(c + (fract(52.9829189 * fract(dot(at.xy, float2(.06711056, .00583715)))) - .5) / 255, 1);
    }
    """
}
