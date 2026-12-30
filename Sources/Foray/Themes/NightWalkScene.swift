import AppKit
import Metal

/// The land by night: a lit house, a lake, and a small light that goes out along the path and comes home.
/// The picture is made small, one pixel of it for each cell of the land, and then enlarged by a whole number of
/// screen pixels, so it is crisp on every display. The small picture is only redrawn when something in it changed.
final class NightWalkScene: ThemeScene {
  /// As the shader reads it.
  private struct Uniforms: Equatable {
    var size = SIMD2<Float>(), sun = SIMD2<Float>(), moon = SIMD2<Float>(), toward = SIMD2<Float>()
    var camera: Float = 0, top: Float = 0, grass: Float = 0, time: Float = 0
    var ambient: Float = 0, windows: Float = 0, sunlight: Float = 0, moonlight: Float = 0
    var stars: Float = 0, carrying: Float = 0, minute: Float = 0, spare: Float = 0
    // x, y, reach, strength. The first is the light that walks, then houses and posts from left to right.
    var l0 = SIMD4<Float>(), l1 = SIMD4<Float>(), l2 = SIMD4<Float>(), l3 = SIMD4<Float>(), l4 = SIMD4<Float>(), l5 = SIMD4<Float>(), l6 = SIMD4<Float>()
  }
  private static let lamps: [SIMD3<Float>] = [[513, 258, 86], [938, 240, 70], [1448, 258, 74], [1692, 258, 74], [2062, 258, 80], [2811, 258, 86]]
  /// The stops of the first run: where the light stands, how far across the picture that is, and the hour. It gets
  /// lighter as you go. This is the one time the land ignores the clock.
  private static let stops: [(far: Double, x: Double, across: Double, hour: Double)] = [
    (508, 0.416, 22.4), (962, 0.454, 26.6), (1440, 0.30, 28.8), (1690, 0.70, 29.4), (2050, 0.40, 30), (2806, 0.492, 30.75),
  ].map { (Land.far(at: $0.0), $0.0, $0.1, $0.2) }
  private static let home = Land.far(at: 520)

  private let device: MTLDevice, land, enlarge: MTLRenderPipelineState
  private let painting = DispatchGroup()
  private var layers = [MTLTexture]()
  private var sky = NightWalkSky(hour: 22), skyMinute = -1
  private var small: MTLTexture?, shown: Uniforms?

  init(_ device: MTLDevice) throws {
    self.device = device
    let library = try device.makeLibrary(source: Self.shader, options: nil)
    func pipeline(_ fragment: String) throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: "whole")
      d.fragmentFunction = library.makeFunction(name: fragment)
      d.colorAttachments[0].pixelFormat = .bgra8Unorm
      return try device.makeRenderPipelineState(descriptor: d)
    }
    (land, enlarge) = (try pipeline("land"), try pipeline("enlarge"))
    DispatchQueue.global(qos: .userInitiated).async(group: painting) { [self] in
      layers = Land.paint().compactMap { layer in
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: layer.width, height: layer.height, mipmapped: false)
        let texture = device.makeTexture(descriptor: d)
        texture?.replace(region: MTLRegionMake2D(0, 0, layer.width, layer.height), mipmapLevel: 0, withBytes: layer.cells, bytesPerRow: layer.width * 4)
        return texture
      }
    }
  }

  // MARK: What is happening

  /// What a place remembers between frames: how far the light has been called away, and when something last happened.
  private struct Walk { var away = 0.0, speed = 0.0, time = 0.0, clock = 0.0, cause = 0.0, carrying = false, last = SceneState() }
  private var walks = [SceneState.Place: Walk]()

  /// Where everything stands before the light is called anywhere.
  private struct Stage {
    var far = 0.0, camera = 0.0, hour = 0.0, light = 1.0, lamps = [1.0, 1, 1, 1, 1, 1], always = false, carrying = false
  }
  private func stage(_ s: SceneState, _ width: Double) -> Stage {
    var out = Stage()
    let p = s.progress, e = s.event
    switch s.place {
    case .preview:
      (out.far, out.camera, out.hour) = (Self.home, 520 - 0.5 * width, s.hour)
    case .firstRun:
      let at = p * 5, i = min(4, Int(at)), f = at - Double(i), a = Self.stops[i], b = Self.stops[i + 1]
      out.far = mix(a.far, b.far, f)
      out.camera = mix(a.x - a.across * width, b.x - b.across * width, f)
      out.hour = mix(a.hour, b.hour, f).truncatingRemainder(dividingBy: 24)
      out.light = cl(p / 0.04)
      out.always = true
      // A lamp lights when its step is done: something was found there, or the light has gone on.
      out.lamps = (0..<6).map { k in
        let here = Double(k) / 5, found = e.map { abs(p - here) < 0.04 ? cl($0 / 0.25) : 0 } ?? 0
        return max(found, k == 3 || k == 5 ? cl((p - here + 0.03) / 0.03) : cl((p - here - 0.02) / 0.06))
      }
    case .update:
      // Out for half of the download and back for the other half, so its place is the real progress.
      out.camera = Self.home(x: width)
      let turn = Land.far(at: min(905, out.camera + 0.86 * width)), near = smooth(0.985, 1, p)
      out.far = mix(Self.home, turn, 1 - abs(1 - 2 * p))
      out.hour = s.hour
      out.light = min(cl(p / 0.02), 1 - near)
      out.always = true
      out.carrying = p > 0.5 && near < 1
      out.lamps = [mix(1, 0.5, cl(p / 0.03) * (1 - near)) + 0.25 * near + (e.map { p >= 1 ? 0.5 * exp(-3 * $0) : 0 } ?? 0), 0, 0, 0, 0, 0]
    }
    out.camera = max(0, min(Double(Land.width) - width, out.camera))
    return out
  }
  private static func home(x width: Double) -> Double { 520 - 0.2 * width }

  /// Moves the light towards the pointer, or out to a found thing and back. Critically damped: it never overshoots.
  private func step(_ s: SceneState, _ stage: Stage, cell: Double, width: Double) -> Walk {
    guard s.time > 0 else { return Walk(clock: 2) }  // Reduce Motion, or a picture: everything where it belongs
    var w = walks[s.place] ?? Walk(time: s.time, clock: s.time, cause: s.time, last: s)
    if s.time < w.time { w = Walk(time: s.time, clock: s.time, cause: s.time, last: s) }
    let dt = min(0.05, s.time - w.time)
    w.time = s.time
    w.clock += dt  // Its own clock, so clouds go on from where they were after the view has slept.
    let began = s.event.map { new in w.last.event.map { new < $0 } ?? true } ?? false
    if began || s.pointer != w.last.pointer || s.progress != w.last.progress { w.cause = s.time }
    w.last = s

    var goal = 0.0
    if s.place != .update, stage.light > 0 {
      let out = s.place == .preview ? 1.4 : 0.8
      if let e = s.event, e < out {
        goal = s.place == .preview ? Land.far(at: stage.camera + 0.9 * width) - stage.far : -55
        w.carrying = false
      } else if let e = s.event, e < out + 4, abs(w.away) > 6, e - dt <= out || w.carrying {
        w.carrying = true
      } else {
        w.carrying = false
        if let x = s.pointer.map({ Double($0.x * s.scale) / cell + stage.camera }) {
          let far = Land.far(at: cl(x, stage.camera, stage.camera + width))
          goal = s.place == .preview ? max(0, far - stage.far) : cl(far - stage.far, -140, 140)
        }
      }
    }
    let pull = 4.0, x = w.away - goal, j = w.speed + pull * x, fade = exp(-pull * dt)
    w.away = goal + (x + j * dt) * fade
    w.speed = (w.speed - pull * j * dt) * fade
    if abs(w.away - goal) < 0.3 && abs(w.speed) < 2 { (w.away, w.speed) = (goal, 0) }
    walks[s.place] = w
    return w
  }

  /// The water and the clouds go on for half a minute after the last thing that happened, then the land rests.
  func moves(_ s: SceneState) -> Bool {
    guard s.time > 0, let w = walks[s.place] else { return false }
    return w.speed != 0 || s.time - w.cause < 30
  }

  // MARK: Drawing

  func draw(_ s: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
    painting.wait()  // Only ever for the first frame.
    guard layers.count == 5 else { return }
    // About as much of the land as the mockup's window shows, in cells of at most two points.
    let cell = max(1, min(Int(2 * s.scale), Int((Double(target.height) / 215).rounded())))
    let width = (target.width + cell - 1) / cell, height = (target.height + cell - 1) / cell
    var stage = stage(s, Double(width))
    stage.hour = (stage.hour * 60).rounded(.down) / 60
    let walk = step(s, stage, cell: Double(cell), width: Double(width))

    var u = Uniforms()
    let top = max(0, (263 - 0.73 * Double(height)).rounded())
    let lights = NightWalkSky.lights(stage.hour, width: Double(width), top: top, right: s.place == .preview ? 0.95 : 0.90)
    if skyMinute != Int(stage.hour * 60) { sky = NightWalkSky(hour: stage.hour); skyMinute = Int(stage.hour * 60) }
    u.size = [Float(width), Float(height)]
    (u.sun, u.moon, u.toward) = (lights.sun, lights.moon, lights.toward)
    (u.camera, u.top) = (Float(stage.camera.rounded()), Float(top))
    u.grass = Float(max(-6, 397 - (top + Double(height))))
    u.time = Float((walk.clock * 10).rounded(.down) / 10)  // Water, stars and clouds change ten times a second.
    (u.ambient, u.windows, u.sunlight, u.moonlight) = (Float(sky.ambient), Float(lights.windows), Float(lights.sunlight), Float(lights.moonlight))
    (u.stars, u.minute) = (Float(lights.stars), Float(skyMinute))
    u.carrying = stage.carrying || walk.carrying ? 1 : 0
    let lamps = zip(Self.lamps, stage.lamps).map { SIMD4($0, Float($1 * (stage.always ? 1 : lights.lamps))) }
    (u.l1, u.l2, u.l3, u.l4, u.l5, u.l6) = (lamps[0], lamps[1], lamps[2], lamps[3], lamps[4], lamps[5])
    if stage.light > 0.03 {
      // By day it is only a spark, except in an update, where it is the progress.
      let at = Land.point(stage.far + walk.away), strength = stage.light * mix(s.place == .update ? 0.6 : 0.16, 1, lights.lamps)
      u.l0 = [Float(at.x.rounded(.down)), Float(at.y.rounded(.down) - 4), 62, Float(strength)]
    }

    if small?.width != width || small?.height != height {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
      d.usage = [.renderTarget, .shaderRead]
      d.storageMode = .private
      (small, shown) = (device.makeTexture(descriptor: d), nil)
    }
    guard let small else { return }
    if shown != u {
      pass(land, into: small, commands) { encoder in
        encoder.setFragmentTextures(layers, range: 0..<5)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(sky.palette, length: MemoryLayout<SIMD4<Float>>.stride * sky.palette.count, index: 1)
      }
      shown = u
    }
    pass(enlarge, into: target, commands) { encoder in
      var size = UInt32(cell)
      encoder.setFragmentTexture(small, index: 0)
      encoder.setFragmentBytes(&size, length: 4, index: 0)
    }
  }
  private func pass(_ pipeline: MTLRenderPipelineState, into target: MTLTexture, _ commands: MTLCommandBuffer, _ set: (MTLRenderCommandEncoder) -> Void) {
    let d = MTLRenderPassDescriptor()
    d.colorAttachments[0].texture = target
    d.colorAttachments[0].loadAction = .dontCare
    d.colorAttachments[0].storeAction = .store
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: d) else { return }
    encoder.setRenderPipelineState(pipeline)
    set(encoder)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }
}

@inline(__always) private func cl(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { v < a ? a : v > b ? b : v }
@inline(__always) private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = cl((x - a) / (b - a)); return t * t * (3 - 2 * t) }

extension NightWalkScene {
  /// The mockup's shader. A point is a row of the palette and a place along it; nothing is a colour until the last line.
  private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms {
      float2 size, sun, moon, toward;
      float camera, top, grass, time, ambient, windows, sunlight, moonlight, stars, carrying, minute, spare;
      float4 light[7];
    };
    typedef texture2d<float> Layer;
    constant float SHORE = 212;
    constant int COOLSKY = 0, CLOUD = 1, FAR = 2, MID = 3, LAND = 4, BUILT = 5, WARM = 6, LIGHTS = 7;

    vertex float4 whole(uint i [[vertex_id]]) { return float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1); }

    fragment float4 enlarge(float4 at [[position]], Layer small [[texture(0)]], constant uint &cell [[buffer(0)]]) {
      return small.read(uint2(at.xy) / cell);
    }

    static float h1(float2 p) { p = fract(p * float2(.1031, .1130)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x * 7.13); }
    static float bayer(int2 q) {
      const int b[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};
      q &= 3;
      return (b[q.y * 4 + q.x] + .5) / 16;
    }
    static float4 cell(Layer s, int x, int y) {
      return x < 0 || y < 0 || x >= int(s.get_width()) || y >= int(s.get_height()) ? float4(0) : s.read(uint2(x, y));
    }
    static float4 around(Layer s, int x, int y) {
      int w = s.get_width();
      return y < 0 || y >= int(s.get_height()) ? float4(0) : s.read(uint2(((x % w) + w) % w, y));
    }
    static int stuff(float4 t) { return int(t.r * 255 + .5) / 16; }
    static float lit(float4 t, constant Uniforms &u) {
      return u.ambient + (1.05 - u.ambient) * max(0., (t.b * 2 - 1) * u.toward.x * .95 + t.a * u.toward.y);
    }

    // Everything behind the water's edge.
    static float2 back(float2 p, bool mirrored, constant Uniforms &u, Layer mid, Layer far, Layer clouds) {
      int x = int(p.x), y = int(p.y);
      float4 m = cell(mid, x + int(u.camera * .42), y);
      int k = stuff(m);
      if (k == 12) return m.g < u.windows ? float2(WARM, .78 + .2 * m.g) : float2(MID, .55);
      if (k > 0) return float2(MID, m.g * lit(m, u) * 1.35 + .02);
      float4 f = cell(far, x + int(u.camera * .16) + 20, y);
      if (stuff(f) > 0) return float2(FAR, f.g * .75 + .42 * lit(f, u) * (1 - f.g * .6) - .08);
      float t = pow(clamp(p.y / SHORE, 0., 1.), 1.25) * .93;
      float sd = length((p - u.sun) * float2(1, 1.25));
      float2 dm = p - u.moon;
      float md = length(dm);
      t += u.sunlight * (.34 * exp(-sd / 46) + .16 * exp(-sd / 130)) + u.moonlight * (.30 * exp(-md / 16) + .20 * exp(-md / 64));
      float4 c = around(clouds, int(p.x + floor(u.camera * .07) + floor(u.time * .6)), y + 6);
      if (stuff(c) > 0) {
        float glow = u.sunlight * exp(-sd / 90) * .45 + u.moonlight * exp(-md / 60) * .4;
        return float2(CLOUD, clamp(c.g * lit(c, u) * .82 + glow * (.4 + .6 * c.a) + .05, 0., 1.));
      }
      if (u.moonlight > .02 && md < 8.6 && length(dm - float2(3.6, -2.4)) > 7.4) return float2(LIGHTS, u.moonlight > .5 ? 1. / 12 : 2. / 12);
      if (u.sunlight > .02 && sd < 11.5) return float2(LIGHTS, (sd < 9.5 ? 1. : 6.) / 12);
      if (u.stars > .01 && !mirrored) {
        float2 q = p + float2(u.camera * .03, 0), g = floor(q / 17);
        float h = h1(g + 3.5);
        if (h < .42 * u.stars) {
          float2 e = abs(floor(q) - g * 17 - floor(float2(h1(g * 1.7 + 9), h1(g * 2.3 + 31)) * 13) - 2);
          float twinkle = h1(g * 3.1 + floor(u.time * 1.3 + h * 40)), b = h / .42;
          if (e.x + e.y < .5) return float2(LIGHTS, (b < .16 ? 0. : twinkle < .12 ? 3. : b < .5 ? 2. : 3.) / 12);
          if (b < .09 && e.x + e.y < 1.5 && twinkle > .2) return float2(LIGHTS, 3. / 12);
        }
        // One river of fine stars.
        float band = abs(q.y - (150 - q.x * .21)) - 14;
        if (p.y <= 170 && h1(floor(q) + 77) < .022 * u.stars * exp(-max(0., band) / 16)) return float2(COOLSKY, t + .34);
      }
      return float2(COOLSKY, t);
    }

    fragment float4 land(float4 at [[position]], constant Uniforms &u [[buffer(0)]], constant float4 *palette [[buffer(1)]],
                         Layer near [[texture(0)]], Layer mid [[texture(1)]], Layer far [[texture(2)]], Layer clouds [[texture(3)]], Layer fore [[texture(4)]]) {
      float2 p = floor(at.xy) + float2(0, u.top), w = p + float2(u.camera, 0);
      int2 ip = int2(p);
      int camera = int(u.camera);
      // The dither moves with the land, and stands still in the sky.
      float moving = bayer(int2(ip.x + camera, ip.y)), still = bayer(ip), by = moving;
      if (stuff(around(fore, int(p.x + floor(u.camera * 1.3)), min(419, ip.y + int(u.grass)))) > 0) return palette[LAND * 12];
      float4 n = cell(near, ip.x + camera, ip.y);
      int k = stuff(n);
      if (k == 5 || k == 8) {  // windows and lamp heads
        float power = u.light[int(n.g * 15 + .5)].w;
        float2 r = power > .04 ? float2(WARM, (k == 8 ? .98 : .62 + .36 * n.a) * mix(.6, 1., min(1., power))) : float2(BUILT, k == 8 ? .6 : .30 + .25 * n.a);
        return palette[int(r.x) * 12 + int(clamp(r.y * 11 + (still - .5) * .5 + .5, 0., 11.))];
      }
      float2 r;
      float spread = .9, face = 1;
      bool ground = false;
      if (k > 0) {
        ground = true;
        float l = lit(n, u);
        if (k == 1) { r = float2(LAND, n.g * l * .92 + .06 * n.a); face = .35 + .95 * n.g * n.a; }
        else if (k == 2) { r = float2(LAND, n.g * (l * .72 + .24)); face = n.g; }
        else if (k == 3 || k == 9) { r = float2(BUILT, n.g * (l * .8 + .08)); face = .8 * n.g; }
        else if (k == 4) { r = float2(BUILT, n.g * l * .72 + .02); face = .18; }
        else if (k == 6) { r = float2(LAND, n.g * l * .74); face = .55 * n.a + .12; }
        else { r = float2(LAND, .04); face = .25; }
      } else if (p.y < SHORE) {
        r = back(p, false, u, mid, far, clouds);
        spread = r.x < .5 ? 1.15 : .8;
        by = still;
      } else {  // Water: the same picture upside down, broken into rows.
        float d = p.y - SHORE, row = floor(d * .5 + .5), s = floor(u.time * 3);
        float j = (h1(float2(row, s * .5 + floor(row * .37))) - .5) * (1 + d * .10);
        float amp = h1(float2(floor((p.x + u.camera * .55 + j * 3) / (5 + d * .16)), row * 3 + floor(u.time * 2.2 + row * .7)));
        float2 q = float2(floor(p.x + j), min(SHORE - 1, SHORE - 1 - floor(d * .82 + (amp - .5) * 2)));
        r = back(q, true, u, mid, far, clouds);
        for (int i = 1; i < 5 && r.x != WARM; i++) {
          float2 z = back(float2(q.x, q.y + i * 2), true, u, mid, far, clouds);
          if (z.x == WARM && amp > .32) r = float2(WARM, z.y - .12 * i);
        }
        if (r.x == LIGHTS) r = float2(r.y < .02 ? COOLSKY : CLOUD, .98);
        if (r.x != WARM) r.y = r.y * .80 - .03 + (amp > .80 ? .13 : amp < .2 ? -.07 : 0.);
        float mx = abs(p.x + j - u.moon.x), sx = abs(p.x + j - u.sun.x);
        if (u.moonlight > .05 && mx < 5 + d * .32 && amp > .42 + mx / (5 + d * .32) * .42) r = float2(LAND, .80 + .2 * u.moonlight * (amp - .3));
        if (u.sunlight > .05 && sx < 6 + d * .4 && amp > .36 + sx / (6 + d * .4) * .5) r = float2(CLOUD, .92 + .08 * u.sunlight);
        face = .10 + .5 * step(.6, amp);
        ground = true;
        spread = .8;
      }
      // Lamps: warm ink takes the place of cool ink cell by cell. The two never blend.
      float glow = 0, air = 0;
      for (int i = 0; i < 7; i++) {
        float4 l = u.light[i];
        if (l.w < .01) continue;
        float2 d = w - l.xy;
        float e = length(d * float2(1, d.y < 0 ? 1.35 : 1.9)), q = max(0., 1 - e / l.z);
        if (ground) glow += l.w * (.62 * q * q + .5 * exp(-e / (l.z * .16))) * (d.y < -l.z * .3 ? .35 : 1.);
        else air += l.w * .55 * exp(-length(d) / (l.z * .10));
        air += l.w * .5 * exp(-length(d) / 4);
      }
      glow = glow * face * 1.55 + air * .62;
      if (r.x != WARM && glow > .05 + by * .24) { r = float2(WARM, .10 + glow * .92 + (r.y - .3) * .12); spread = 1; }
      int at12 = r.x == LIGHTS ? int(r.y * 12 + .5) : int(clamp(floor(clamp(r.y, 0., 1.) * 11 + (by - .5) * spread + .5), 0., 11.));
      float4 c = palette[int(r.x) * 12 + at12];
      // The light itself, and what it carries home.
      float4 light = u.light[0];
      if (light.w > .05) {
        float2 d = abs(w - floor(light.xy)), e = abs(w - floor(light.xy + float2(-4, -1)));
        if (max(d.x, d.y) < 1.5) c = palette[LIGHTS * 12 + 1];
        else if (d.x + d.y < 2.5) c = palette[LIGHTS * 12 + 6];
        if (u.carrying > .5 && e.x + e.y < 1.5) c = palette[LIGHTS * 12 + 4];
      }
      return c;
    }
    """
}
