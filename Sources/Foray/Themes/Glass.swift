import AppKit
import SwiftUI

extension Theme {
  static let glass = Theme(
    id: "glass", name: "Glass", line: "One line of light, out and back",
    dark: Look(
      tint: NSColor(hex: 0x060b1e, 0.78), ink: NSColor(hex: 0xf3f6ff), dim: NSColor(hex: 0xd6e2ff, 0.80), hair: NSColor(hex: 0xffffff, 0.10),
      key: NSColor(hex: 0xffffff, 0.12),
      selection: [NSColor(hex: 0x7698ff, 0.50), NSColor(hex: 0x264eff, 0.62), NSColor(hex: 0x1c3eec, 0.66), NSColor(hex: 0x3a62ff, 0.66), NSColor(hex: 0x8cacff, 0.62)],
      selectionEdge: NSColor(hex: 0xbed2ff, 0.42), accent: NSColor(hex: 0xffb454), selectedDim: NSColor(hex: 0xeef4ff, 0.92),
      selectionStops: [0, 0.16, 0.60, 0.92, 1], selectionGlow: NSColor(hex: 0x1e46ff, 0.8)),
    light: Look(
      tint: NSColor(hex: 0xeef3fd, 0.86), ink: NSColor(hex: 0x0a1430), dim: NSColor(hex: 0x435379), hair: NSColor(hex: 0x14285a, 0.11),
      key: NSColor(hex: 0xffffff, 0.85),
      selection: [NSColor(hex: 0x4d76ff), NSColor(hex: 0x2650fb), NSColor(hex: 0x1f47ee), NSColor(hex: 0x3b66ff)],
      selectionEdge: NSColor(hex: 0xffffff, 0.35), accent: NSColor(hex: 0x2450ff), selectedInk: .white, selectedDim: NSColor(hex: 0xe8efff),
      selectionStops: [0, 0.18, 0.70, 1], selectionGlow: NSColor(hex: 0x1e46ff, 0.55)),
    radius: 28, selectionRadius: 18.5, brandFont: "ForayGlassDisplay-Regular",
    edge: GlassEdge.draw, mark: GlassMark.draw, icon: GlassIcon.draw, scene: { try GlassScene($0) })
}

/// Light on the glass, still: a sheen along the top, a darker foot, grain, and a machined rim.
enum GlassEdge {
  static func draw(_ bounds: NSRect, _ dark: Bool) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    let w = bounds.width, h = bounds.height, top = bounds.maxY
    c.saveGState()
    // The launcher redraws this when the number of results changes, so the slow gradients are pictures made once.
    c.interpolationQuality = .none
    NSColor(hex: dark ? 0xe6edff : 0xffffff).setFill()
    if let sheen = dark ? sheenDark : sheenLight { c.draw(sheen, in: CGRect(x: 0, y: top - lampReach, width: w, height: lampReach)) }
    NSColor(hex: dark ? 0x96b4ff : 0x143282, 0.045).setFill()
    NSRect(x: 0, y: 0, width: w, height: 40).fill(using: .sourceOver)
    if let grain {
      for x in stride(from: 0, to: w, by: 768) {
        for y in stride(from: 0, to: h, by: 128) { c.draw(grain, in: CGRect(x: x, y: y, width: 768, height: 128)) }
      }
    }
    c.restoreGState()
    // The rim is one point wide, along the same curve as the layer that clips it. Drawn piece by piece: a clip
    // round the whole panel costs more than everything above.
    let a = 168 * CGFloat.pi / 180, reach = (w * abs(sin(a)) + h * abs(cos(a))) / 2, d = CGPoint(x: sin(a) * reach, y: cos(a) * reach)
    let ring = CGMutablePath(), bend: CGFloat = 44  // where the corner's curve has become straight
    ring.addPath(round(bounds, 28))
    ring.addPath(round(bounds.insetBy(dx: 1, dy: 1), 27))
    let corners = [0, w - bend].flatMap { x in [0, h - bend].map { CGRect(x: x, y: $0, width: bend, height: bend) } }
    let sides = [
      CGRect(x: bend, y: h - 1, width: w - 2 * bend, height: 1), CGRect(x: bend, y: 0, width: w - 2 * bend, height: 1),
      CGRect(x: 0, y: bend, width: 1, height: h - 2 * bend), CGRect(x: w - 1, y: bend, width: 1, height: h - 2 * bend),
    ]
    for part in corners + sides {
      c.saveGState()
      c.clip(to: part)
      if part.width == bend { c.addPath(ring); c.clip(using: .evenOdd) }
      c.drawLinearGradient(
        dark ? rimDark : rimLight, start: CGPoint(x: bounds.midX - d.x, y: bounds.midY - d.y), end: CGPoint(x: bounds.midX + d.x, y: bounds.midY + d.y), options: [])
      c.restoreGState()
    }
  }
  private static func round(_ r: NSRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath
  }
  private static func gradient(_ stops: [(NSColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.0.cgColor) as CFArray, locations: stops.map(\.1))!
  }
  private static func white(_ a: CGFloat) -> NSColor { NSColor(hex: 0xffffff, a) }
  /// A lamp above the panel, 294 points round, and the sheen under the top edge: one byte a pixel, filled with one colour.
  private static let lampReach: CGFloat = 234
  private static let sheenDark = sheen(lamp: 0.05, [0.075, 0.012, 0], [0, 42, 90])
  private static let sheenLight = sheen(lamp: 0.3, [0.75, 0.1, 0], [0, 60, 60.5])
  private static func sheen(lamp: Double, _ light: [Double], _ depth: [Double]) -> CGImage? {
    let w = 1500, h = Int(lampReach) * 2
    var px = [UInt8](repeating: 255, count: w * h)
    for y in 0..<h {
      let down = Double(y) / 2
      var strip = 0.0
      for i in 0..<2 where down >= depth[i] && down < depth[i + 1] {
        strip = light[i] + (light[i + 1] - light[i]) * (down - depth[i]) / (depth[i + 1] - depth[i])
      }
      for x in 0..<w {
        let dx = Double(x) / 2 - 225, glow = lamp * max(0, 1 - (dx * dx + (down + 60) * (down + 60)).squareRoot() / 294)
        px[y * w + x] = 255 - UInt8((1 - (1 - glow) * (1 - strip)) * 255 + 0.5)  // a mask paints where it is 0
      }
    }
    return CGDataProvider(data: Data(px) as CFData).flatMap {
      CGImage(maskWidth: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, provider: $0, decode: nil, shouldInterpolate: false)
    }
  }
  private static let rimDark = gradient([(white(0.52), 0), (NSColor(hex: 0xbed2ff, 0.13), 0.26), (NSColor(hex: 0x96b4ff, 0.05), 0.62), (NSColor(hex: 0xc8daff, 0.26), 1)])
  private static let rimLight = gradient([(white(1), 0), (white(0.55), 0.4), (white(0.9), 1)])
  /// Black and white specks, a pixel each on a Retina display. The same ones every time.
  private static let grain: CGImage? = {
    let w = 1536, h = 256
    var seed = 7
    func random() -> Double { seed = seed * 16807 % 2_147_483_647; return Double(seed) / 2_147_483_647 }
    var px = [UInt32](repeating: 0, count: w * h)
    for i in px.indices {
      let v = random() + random() - 1, a = UInt32(abs(v) * 0.042 * 255)
      px[i] = v > 0 ? a * 0x0101_0101 : a << 24
    }
    return CGContext(
      data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
  }()
}

/// The stroke as numbers: a straight way out, once round a circle, a straight way home. In icon units, -1...1, y up.
enum GlassMark {
  static let center = CGPoint(x: 0.24, y: 0.12)
  /// `n` points at equal steps along the way.
  static func points(_ n: Int, from: Double = 0, to: Double = 1) -> [CGPoint] {
    let r = 0.41, c = center, a = CGPoint(x: -1.2, y: -0.56), b = CGPoint(x: -1.2, y: -0.70)
    func touch(_ p: CGPoint, _ side: Double) -> Double {
      atan2(p.y - c.y, p.x - c.x) + side * acos(r / hypot(p.x - c.x, p.y - c.y))
    }
    func on(_ angle: Double) -> CGPoint { CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle)) }
    func mix(_ p: CGPoint, _ q: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t) }
    let start = touch(a, -1)
    var end = touch(b, 1)
    while end > start { end -= 2 * .pi }
    let p = on(start), q = on(end)
    let out = hypot(p.x - a.x, p.y - a.y), turn = (start - end) * r, home = hypot(q.x - b.x, q.y - b.y)
    return (0..<n).map { i in
      let d = (from + (to - from) * Double(i) / Double(n - 1)) * (out + turn + home)
      if d < out { return mix(a, p, d / out) }
      if d < out + turn { return on(start - (d - out) / r) }
      return mix(q, b, min(1, (d - out - turn) / home))
    }
  }
  /// One colour. Small, as in the launcher's corner, it is the line alone; larger it has its bead.
  static func draw(_ rect: NSRect, _ color: NSColor) {
    let k = rect.width / 30 * 14 / 18 * 12  // the line stands 14 points high in the launcher's 30
    // The ink runs from 1.4 to 19.4 and 1 to 22 on the drawing's grid of 24.
    func at(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.midX + (p.x + 1 - 11.5 / 12) * k, y: rect.midY + (p.y - 1 + 10.4 / 12) * k) }
    let path = NSBezierPath()
    for (i, p) in points(61, from: 0.10, to: 0.90).enumerated() { i == 0 ? path.move(to: at(p)) : path.line(to: at(p)) }
    path.lineWidth = (rect.width < 40 ? 2.5 : 2.3) / 12 * k
    (path.lineCapStyle, path.lineJoinStyle) = (.round, .round)
    color.set()
    path.stroke()
    guard rect.width >= 40 else { return }
    let o = at(center), r = 1.55 / 12 * k
    NSBezierPath(ovalIn: NSRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)).fill()
  }
}
