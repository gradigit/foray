import AppKit
import SwiftUI

extension Theme {
  static let lastLight = Theme(
    id: "last-light", name: "Last Light", line: "One lit edge, and a star that comes back",
    dark: Look(
      tint: NSColor(hex: 0x090c15, 0.93), ink: NSColor(hex: 0xeef1f8), dim: NSColor(hex: 0xaab4c9), hair: NSColor(hex: 0xa0bcff, 0.13),
      key: NSColor(hex: 0xaac3ff, 0.13), selection: [NSColor(hex: 0x6892ff, 0.18)], selectionEdge: .clear, accent: NSColor(hex: 0x8db6f4)),
    light: Look(
      tint: NSColor(hex: 0xfafbfe, 0.94), ink: NSColor(hex: 0x0f152a), dim: NSColor(hex: 0x454f66), hair: NSColor(hex: 0x142864, 0.13),
      key: NSColor(hex: 0x142d78, 0.08), selection: [NSColor(hex: 0x2459dc, 0.12)], selectionEdge: .clear, accent: NSColor(hex: 0x1c4bc9)),
    radius: 20, selectionRadius: 9, brandFont: "GowunBatang-Regular",
    edge: { LastLight.edge($0, dark: $1, hour: SceneView.hour()) }, mark: LastLight.mark, icon: LastLight.icon, scene: LastLightScene.init)
}

/// The light at an hour: six colours from the void to the brightest, and how much of it there is.
struct LastLight {
  /// In Oklab: void, deep, body, ice, pearl, warm. Oklab keeps the way from blue to white free of purple and grey.
  var colors: [SIMD3<Float>]
  var amount, reach, stars: Float

  private static let night = make([0x04060d, 0x0a1a4e, 0x2350b8, 0x86aeea, 0xf1f1ea, 0x8d4a28], 0.8, 0.8, 1)
  private static let dawn = make([0x060811, 0x14307a, 0x3f7ae0, 0xb4d2f6, 0xfff2da, 0xe08434], 1, 1.05, 0.35)
  private static let day = make([0x060b18, 0x12469e, 0x3b8cec, 0xb9defb, 0xffffff, 0xd3924e], 1.08, 1.35, 0)
  private static let blue = make([0x04060e, 0x0d2272, 0x2459dc, 0x8db6f4, 0xfff4e2, 0xc4582a], 1, 1, 0.7)
  private static let day24: [(Double, LastLight)] = [
    (0, night), (4.6, night), (6.4, dawn), (8.4, day), (16.4, day), (18.9, blue), (20.2, blue), (22.4, night), (24, night),
  ]

  static func at(_ hour: Double) -> LastLight {
    let h = hour - 24 * (hour / 24).rounded(.down)
    let i = max(1, day24.firstIndex { $0.0 > h } ?? day24.count - 1), (from, a) = day24[i - 1], (to, b) = day24[i]
    let x = Float((h - from) / (to - from)), f = x * x * (3 - 2 * x)
    func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * f }
    return LastLight(
      colors: zip(a.colors, b.colors).map { $0 + ($1 - $0) * f }, amount: mix(a.amount, b.amount), reach: mix(a.reach, b.reach),
      stars: mix(a.stars, b.stars))
  }

  private static func make(_ hex: [UInt32], _ amount: Float, _ reach: Float, _ stars: Float) -> LastLight {
    LastLight(colors: hex.map(lab), amount: amount, reach: reach, stars: stars)
  }
  private static func lab(_ hex: UInt32) -> SIMD3<Float> {
    func lin(_ shift: UInt32) -> Float {
      let c = Float(hex >> shift & 255) / 255
      return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    let r = lin(16), g = lin(8), b = lin(0)
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    return SIMD3(
      0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s)
  }
  private func color(_ i: Int, _ alpha: CGFloat = 1) -> NSColor {
    let c = colors[i]
    let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3), m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3)
    let s = pow(c.x - 0.0894841775 * c.y - 1.291485548 * c.z, 3)
    func shown(_ v: Float) -> CGFloat {
      let v = max(0, min(1, v))
      return CGFloat(v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055)
    }
    return NSColor(
      srgbRed: shown(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), green: shown(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
      blue: shown(-0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s), alpha: alpha)
  }

  // MARK: The launcher

  private static var strip: (key: [Double], image: CGImage)?

  /// A hairline of light along the top. Its brightest point moves from left to right through the day.
  /// The panel draws this again whenever its height changes, so the light is kept as a picture for ten minutes.
  static func edge(_ bounds: NSRect, dark: Bool, hour: Double) {
    guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 32 else { return }
    let scale = max(1, abs(ctx.userSpaceToDeviceSpaceTransform.a)), top = NSRect(x: bounds.minX, y: bounds.maxY - 54, width: bounds.width, height: 54)
    let hour = (hour * 6).rounded(.down) / 6, key = [bounds.width, scale, hour, dark ? 1 : 0]
    if strip?.key != key { strip = daylight(top.size, scale, dark, hour).map { (key, $0) } }
    ctx.saveGState()
    if let image = strip?.image { ctx.draw(image, in: top) }
    ctx.addPath(RoundedRectangle(cornerRadius: Theme.lastLight.radius, style: .continuous).path(in: bounds).cgPath)
    ctx.setStrokeColor((dark ? NSColor(hex: 0xaac3ff, 0.24) : NSColor(hex: 0x142864, 0.20)).cgColor)
    ctx.setLineWidth(1)  // The outer half is cut off by the panel's own shape.
    ctx.strokePath()
    ctx.restoreGState()
  }
  private static func daylight(_ size: CGSize, _ scale: CGFloat, _ dark: Bool, _ hour: Double) -> CGImage? {
    guard let ctx = canvas(Int(size.width * scale), Int(size.height * scale)) else { return nil }
    let light = at(hour), sun = 0.24 + hour / 24 * 0.52
    // On white the pale colours would vanish, so each is one step deeper there.
    let (ice, pearl) = dark ? (3, 4) : (2, 3)
    func gradient(_ stops: [(NSColor, Double)]) -> CGGradient {
      CGGradient(colorsSpace: ctx.colorSpace, colors: stops.map(\.0.cgColor) as CFArray, locations: stops.map { min(1, max(0, $0.1)) })!
    }
    ctx.scaleBy(x: scale, y: scale)
    ctx.saveGState()
    ctx.translateBy(x: size.width * sun, y: size.height)
    ctx.scaleBy(x: 300, y: dark ? 54 : 50)
    let glow = light.color(ice, dark ? 0.16 : 0.10)
    ctx.drawRadialGradient(gradient([(glow, 0), (glow.withAlphaComponent(0), 1)]), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    ctx.restoreGState()
    ctx.clip(to: CGRect(x: 16, y: size.height - 1, width: size.width - 32, height: 1))
    ctx.drawLinearGradient(
      gradient([
        (light.color(ice, 0), 0), (light.color(ice, 0.55), sun - 0.34), (light.color(ice), sun - 0.08), (light.color(pearl), sun),
        (light.color(5), sun + 0.07), (light.color(5, 0), sun + 0.26),
      ]), start: CGPoint(x: 16, y: 0), end: CGPoint(x: size.width - 16, y: 0), options: [])
    return ctx.makeImage()
  }

  /// The dark body, and the star clear of its edge.
  static func mark(_ rect: NSRect, _ color: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil) }
    let x = 44 + 39 * sin(0.8), y = 44 + 39 * cos(0.8), side = rect.width * 16 / 30 / 100
    ctx.saveGState()
    ctx.translateBy(x: rect.midX - 50 * side, y: rect.midY - 50 * side)
    ctx.scaleBy(x: side, y: side)
    ctx.addPath(disc(44, 44, 39).subtracting(disc(x, y, 22)))
    ctx.addPath(disc(x, y, 13.5))
    ctx.setFillColor(color.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
  }

  // MARK: The icon

  private static var icons = [String: CGImage]()

  /// Big icons are drawn by the scene's own light. At 32 points and below they are redrawn by hand with fewer, bolder parts.
  static func icon(_ rect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext, rect.width >= 1 else { return }
    let scale = max(1, abs(ctx.userSpaceToDeviceSpaceTransform.a)), side = Int((rect.width * scale).rounded()), key = "\(side)@\(scale)"
    guard let image = icons[key] ?? (rect.width > 40 ? lit(side, scale) : nil) ?? small(side, tiny: rect.width <= 16) else { return }
    if side <= 256 { icons[key] = image }
    NSImage(cgImage: image, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
  private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
    CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }
  private static func squircle(_ box: CGRect) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: (0..<192).map { i in
      let t = Double(i) / 192 * 2 * .pi, a = cos(t), b = sin(t)
      return CGPoint(x: box.midX + box.width / 2 * copysign(pow(abs(a), 0.4), a), y: box.midY + box.height / 2 * copysign(pow(abs(b), 0.4), b))
    })
    path.closeSubpath()
    return path
  }

  private static func lit(_ side: Int, _ scale: CGFloat) -> CGImage? {
    let s = CGFloat(side), points = s / scale, px = Int((s * 824 / 1024).rounded()), b = Float(px) / Float(scale)
    var view = LastLightScene.View(center: SIMD2(0.27 * b, 1.06 * b), radius: 0.74 * b, angle: 0.60, unit: 1.02 * b)
    view.core = points > 200 ? 2.3 : points > 90 ? 2.9 : 3.9
    view.grain = points > 200 ? 0.95 : 0.55
    view.dots = points > 200 ? 0.5 : 0
    (view.amount, view.size, view.warm) = (1.06, 0.62, 1.15)
    guard let ctx = canvas(side, side), let scene = SceneView.scene(.lastLight) as? LastLightScene,
      let picture = scene.picture(view, .at(19.4), side: px, scale: Float(scale))
    else { return nil }
    let o = ((s - CGFloat(px)) / 2).rounded(.down), box = CGRect(x: o, y: o, width: CGFloat(px), height: CGFloat(px)), shape = squircle(box)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.011), blur: s * 0.022, color: CGColor(gray: 0, alpha: 0.42))
    ctx.setFillColor(NSColor(hex: 0x04060e).cgColor)
    ctx.addPath(shape)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.draw(picture, in: box)
    // A rim, brighter at the top.
    ctx.addPath(shape)
    ctx.setLineWidth(max(s * 0.0045, 1.6 * scale * min(1, points / 128)))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rim = [NSColor(hex: 0xbed6ff, 0.42), NSColor(hex: 0x96b4ff, 0.10), NSColor(hex: 0x96b4ff, 0.07)].map(\.cgColor)
    ctx.drawLinearGradient(
      CGGradient(colorsSpace: ctx.colorSpace, colors: rim as CFArray, locations: [0, 0.35, 1])!,
      start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
    return ctx.makeImage()
  }

  private static func small(_ side: Int, tiny: Bool) -> CGImage? {
    guard let ctx = canvas(side, side) else { return nil }
    // On a 16 unit grid with y down, as it was designed.
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: CGFloat(side) / 16, y: -CGFloat(side) / 16)
    let box = tiny ? CGRect(x: 0.75, y: 0.75, width: 14.5, height: 14.5) : CGRect(x: 1.1, y: 1, width: 13.8, height: 13.8)
    let star = tiny ? CGPoint(x: 10.55, y: 8.2) : CGPoint(x: 10.4, y: 8.06), body = CGPoint(x: tiny ? 4.1 : 4.2, y: 15.9)
    func disc(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
    func light(_ colors: [NSColor], _ stops: [CGFloat], _ radius: CGFloat) {
      let g = CGGradient(colorsSpace: ctx.colorSpace, colors: colors.map(\.cgColor) as CFArray, locations: stops)!
      ctx.drawRadialGradient(g, startCenter: star, startRadius: 0, endCenter: star, endRadius: radius, options: .drawsAfterEndLocation)
    }
    ctx.saveGState()
    ctx.addPath(squircle(box))
    ctx.clip()
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)  // or the sky would shine through the body's rim
    light([0xa9c8fb, 0x4f85f0, 0x1f4fd0, 0x0c2070].map { NSColor(hex: $0) }, [0, 0.18, 0.5, 1], 9.5)
    ctx.setFillColor(NSColor(hex: 0x04060e).cgColor)
    ctx.fillEllipse(in: disc(body, tiny ? 10.1 : 10))
    ctx.addEllipse(in: disc(body, tiny ? 10.1 : 10))
    ctx.setLineWidth(tiny ? 1.15 : 0.62)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    light([NSColor(hex: 0xfff4e2), NSColor(hex: 0x9dc0fa), NSColor(hex: 0x3d72ea, 0.5)], [0, 0.45, 1], 8)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    ctx.setFillColor(NSColor(hex: 0xfff8ec).cgColor)
    ctx.fillEllipse(in: disc(star, tiny ? 1.62 : 1.22))
    return ctx.makeImage()
  }
}
