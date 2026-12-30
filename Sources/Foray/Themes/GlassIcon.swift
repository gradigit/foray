import AppKit
import Metal
import simd

/// The icon: the stroke as a glass tube of light fibres round an amber bead, in a dark glass tile. Drawn once a size
/// by the graphics card, then kept.
enum GlassIcon {
  private struct Tile {
    var light = SIMD2<Float>(-0.5, 0.7)
    var side: Float, width: Float, fine: Float, tile: Float, edge: Float, bead: Float
  }
  private static let steps = 144
  private static var kept = [String: CGImage]()

  static func draw(_ rect: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext, rect.width > 0 else { return }
    let px = min(1024, max(1, Int(abs(c.convertToDeviceSpace(rect).width).rounded())))
    guard let image = image(px, points: rect.width) else { return plain(rect) }
    c.saveGState()
    c.interpolationQuality = .high
    c.draw(image, in: rect)
    c.restoreGState()
  }

  /// `px` pixels wide, drawn for `points`: a small icon has a thicker line, a bigger bead and no fibres.
  static func image(_ px: Int, points: CGFloat) -> CGImage? {
    let kind = points < 20 ? 0 : points < 40 ? 1 : points <= 150 ? 2 : 3, key = "\(px) \(kind)"
    if let image = kept[key] { return image }
    let over = px <= 260 ? 4 : px <= 512 ? 2 : 1, side = px * over
    var t = Tile(
      side: Float(side), width: 0.12 * [1.42, 1.2, 1, 1][kind], fine: [0, 0, 0.7, 1][kind], tile: kind < 2 ? 1.0001 : 1.02,
      edge: 1.3 / Float(side), bead: 0.125 * [1.35, 1.15, 1, 1][kind])
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
    d.usage = .renderTarget
    d.storageMode = .shared
    guard let device = SceneView.device, let state, let queue = device.makeCommandQueue(), let texture = device.makeTexture(descriptor: d),
      let commands = queue.makeCommandBuffer()
    else { return nil }
    let way = GlassMark.points(steps).enumerated().map { SIMD4(Float($1.x), Float($1.y), 0, Float($0) / Float(steps - 1)) }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
    e.setRenderPipelineState(state)
    e.setFragmentBytes(&t, length: MemoryLayout<Tile>.stride, index: 0)
    e.setFragmentBytes(way, length: MemoryLayout<SIMD4<Float>>.stride * steps, index: 1)
    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    e.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    guard commands.status == .completed else { return nil }
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard
      let full = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info)?.makeImage(),
      let small = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
    else { return nil }
    small.interpolationQuality = .high
    small.draw(full, in: CGRect(x: 0, y: 0, width: px, height: px))
    kept[key] = small.makeImage()
    return kept[key]
  }

  /// Without a graphics card: the same shapes, flat.
  private static func plain(_ rect: NSRect) {
    let tile = rect.insetBy(dx: rect.width * 0.1, dy: rect.width * 0.1)
    NSColor(hex: 0x14235c).setFill()
    NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.24, yRadius: tile.width * 0.24).fill()
    GlassMark.draw(tile, NSColor(hex: 0xcfe0ff))
  }

  private static let state: MTLRenderPipelineState? = {
    guard let device = SceneView.device, let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = library.makeFunction(name: "corner")
    d.fragmentFunction = library.makeFunction(name: "icon")
    d.colorAttachments[0].pixelFormat = .bgra8Unorm
    return try? device.makeRenderPipelineState(descriptor: d)
  }()

  private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    constant int N = \(steps);
    constant float2 beadAt = float2(\(GlassMark.center.x), \(GlassMark.center.y));
    struct Tile { float2 light; float side, width, fine, tile, edge, bead; };
    vertex float4 corner(uint v [[vertex_id]]) { return float4(float2((v << 1) & 2, v & 2) * 2. - 1., 0., 1.); }
    float h1(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float sq(float2 p, float b, float r) {
      float2 q = abs(p) - b + r, m = max(q, 0.);
      return pow(pow(m.x, 2.6) + pow(m.y, 2.6), 1. / 2.6) + min(max(q.x, q.y), 0.) - r;
    }
    // The nearest point of the stroke: x signed distance across, y share of the way, z distance.
    float3 stroke(constant float4 *way, float2 p) {
      float3 a = float3(9., 0., 9.);
      for (int i = 0; i < N - 1; i++) {
        float2 s = way[i].xy, d = way[i + 1].xy - s;
        float t = clamp(dot(p - s, d) / dot(d, d), 0., 1.);
        float2 q = p - s - d * t;
        float l = length(q);
        if (l < a.z) a = float3(l * sign(d.x * q.y - d.y * q.x), mix(way[i].w, way[i + 1].w, t), l);
      }
      return a;
    }
    float3 env(float3 r, float2 l) {  // a softbox above, a strip at the side, a lamp
      float3 c = float3(.75, .86, 1.) * smoothstep(.55, .95, r.y + .18 * r.x) * 1.15;
      c += float3(.25, .42, 1.) * smoothstep(.55, 1., -r.y - .2 * r.x) * .55;
      float d = max(dot(r, normalize(float3(l, .75))), 0.);
      return c + float3(.95, .98, 1.) * pow(d, 46.) * 2.2 + float3(.35, .5, 1.) * pow(d, 7.) * .35;
    }
    float3 lightAt(float u) {
      float3 c = mix(float3(.05, .16, .95), float3(.22, .45, 1.), smoothstep(0., .42, u));
      c = mix(c, float3(.80, .90, 1.), smoothstep(.36, .62, u));
      return mix(c, float3(.93, .97, 1.), smoothstep(.7, 1., u));
    }
    float3 glow(constant float4 *way, float2 p, float w) {
      float3 g = 0.;
      for (int i = 0; i < N - 1; i++) {
        float2 s = way[i].xy, d = way[i + 1].xy - s;
        float l = length(d), t = clamp(dot(p - s, d) / (l * l), 0., 1.), far = max(length(p - s - d * t) - w * .8, 0.), u = mix(way[i].w, way[i + 1].w, t);
        g += lightAt(u) * float3(.30, .50, 1.) * (exp(-far * 7.) * 1.5 + exp(-far * 2.3) * .26) * l * mix(.25, 1.15, smoothstep(.05, .6, u));
      }
      return g;
    }
    fragment float4 icon(float4 at [[position]], constant Tile &k [[buffer(0)]], constant float4 *way [[buffer(1)]]) {
      float2 p = (at.xy / k.side * 2. - 1.) * float2(1., -1.) * k.tile;
      float d = sq(p, .82, .40), tile = smoothstep(k.edge, -k.edge, d);
      if (tile <= 0.) return 0.;
      float3 s = stroke(way, p);
      float2 e = float2(.004, 0.), g = float2(stroke(way, p + e.xy).z, stroke(way, p + e.yx).z) - s.z;
      g = length(g) > .00004 ? normalize(g) : 0.;
      float r = length(p - float2(.1, .5));
      float3 c = mix(float3(.018, .030, .085), float3(.004, .006, .015), smoothstep(-.75, .95, -p.y + .25 * p.x)) + float3(.012, .03, .13) * exp(-r * r * 1.8);
      c += glow(way, p, k.width) * .30;  // what the stroke throws on the glass
      c *= 1. - .55 * smoothstep(k.width * 1.35, k.width * .5, stroke(way, p + float2(-.018, .045)).z) * k.fine;
      c += float3(1., .55, .16) * exp(-max(length(p - beadAt) - k.bead, 0.) * 8.) * .34;
      if (s.z < k.width + k.edge * 2.) {
        float x = clamp(s.x / k.width, -1., 1.), up = sqrt(max(1. - x * x, 0.)), fr = .06 + .94 * pow(1. - up, 3.2);
        float3 n = normalize(float3(g * abs(x), up + .02)), L = lightAt(s.y);
        float ang = asin(x), tw = s.y * 26.;  // fibres wind round inside
        float f = pow(.5 + .5 * sin(ang * 9. + tw), 6.) * .7 + pow(.5 + .5 * sin(ang * 17. - tw * .7 + 1.7), 8.) * .55 + pow(.5 + .5 * sin(ang * 31. + tw * 1.6 + .4), 6.) * .35;
        f = mix(.45, f, k.fine);
        float core = exp(-x * x * 3.2), bright = mix(.42, 1.25, smoothstep(.05, .62, s.y));
        float3 t = c * .30 + L * (core * mix(1.1, .62, k.fine) + f * core * 1.15) * bright + float3(.08, .22, 1.) * (1. - core) * .55 * bright;
        t += mix(L, float3(.2, .42, 1.), .6) * fr * .35 * bright;
        t += env(reflect(float3(0., 0., -1.), n), k.light) * (.10 + fr * .42) * mix(.75, 1., k.fine);
        t *= mix(1., .55 + .45 * smoothstep(1., .75, abs(x)), k.fine);
        c = mix(c, t, smoothstep(k.edge, -k.edge, s.z - k.width));
      }
      float2 q = (p - beadAt) / k.bead;
      float m = length(q);
      float3 n = float3(q, sqrt(max(1. - m * m, 0.)));
      float3 amber = mix(float3(1., .36, .03), float3(1., .70, .26), n.z * n.z) * (.55 + .75 * n.z) + env(reflect(float3(0., 0., -1.), n), k.light) * .5;
      c = mix(c, amber, smoothstep(k.edge, -k.edge, (m - 1.) * k.bead));
      // A machined rim, bright toward the lamp.
      float2 dn = normalize(float2(sq(p + e.xy, .82, .4), sq(p + e.yx, .82, .4)) - d + 1e-6);
      float rim = smoothstep(k.edge * 2.2 + .006, 0., abs(d + .006 + k.edge)), bevel = smoothstep(-.075, 0., d);
      float lit = .10 + .75 * pow(max(dot(dn, normalize(float2(-.35, 1.))), 0.), 2.2) + .30 * pow(max(dot(dn, normalize(float2(.4, -1.))), 0.), 3.)
        + .6 * pow(max(dot(dn, normalize(k.light)), 0.), 6.) * min(length(k.light), 1.);
      c += float3(.62, .76, 1.) * rim * lit * .85 + float3(.25, .38, .8) * bevel * bevel * lit * .22;
      c = pow(1. - exp(-c * 1.55), .94);
      c += (h1(at.xy) - .5) * (.030 * k.fine + .004) * (.4 + c);
      return float4(saturate(c) * tile, tile);
    }
    """
}
