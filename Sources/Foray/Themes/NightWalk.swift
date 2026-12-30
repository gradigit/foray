import AppKit

extension Theme {
  static let nightWalk = Theme(
    id: "night-walk", name: "Night Walk", line: "One lit window, and your own time of day",
    dark: Look(
      tint: NSColor(hex: 0x14192b, 0.975), ink: NSColor(hex: 0xf3f6ff), dim: NSColor(hex: 0xadb8d4), hair: NSColor(hex: 0xbed0ff, 0.13),
      key: NSColor(hex: 0xc8d7ff, 0.13), selection: [NSColor(hex: 0x5480ff, 0.30)], selectionEdge: .clear, accent: NSColor(hex: 0xffb347)),
    light: Look(
      tint: NSColor(hex: 0xfafbfe, 0.97), ink: NSColor(hex: 0x10162c), dim: NSColor(hex: 0x566079), hair: NSColor(hex: 0x101e50, 0.12),
      key: NSColor(hex: 0x101e50, 0.08), selection: [NSColor(hex: 0x2f66ee, 0.16)], selectionEdge: .clear, accent: NSColor(hex: 0xc46a00)),
    radius: 16, selectionRadius: 9, brandFont: "Hahmlet-Regular",
    edge: { bounds, dark in
      (dark ? NSColor(hex: 0xc8d7ff, 0.25) : NSColor(hex: 0x101e50, 0.22)).setStroke()
      let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 15.75, yRadius: 15.75)
      line.lineWidth = 0.5
      line.stroke()
    },
    mark: NightWalkIcon.mark, icon: NightWalkIcon.draw, scene: { try NightWalkScene($0) })
}

/// The mark: one lit window and the light it throws on the ground outside. Out, and back to the window.
/// It is drawn on a grid of cells that gets coarser as the icon gets smaller. The two smallest are set by hand.
enum NightWalkIcon {
  /// In a 32 unit square, from the top: two panes, then their light on the ground in two pieces.
  static func mark(_ rect: NSRect, _ color: NSColor) {
    let shapes: [[(CGFloat, CGFloat)]] = [
      [(8, 3), (17, 3), (17, 8.6), (8, 8.6)], [(8, 10.2), (17, 10.2), (17, 16), (8, 16)], [(9.3, 18.6), (18.7, 18.6), (20.7, 22.2), (10.6, 22.2)],
      [(11.2, 23.6), (21.5, 23.6), (24.5, 29), (13.2, 29)],
    ]
    let side = min(rect.width, rect.height) * 0.62, flipped = NSGraphicsContext.current?.isFlipped == true
    let path = NSBezierPath()
    for shape in shapes {
      for (i, (x, y)) in shape.enumerated() {
        let y = rect.midY + (flipped ? 1 : -1) * (y - 16) / 32 * side, at = NSPoint(x: rect.midX + (x - 16.2) / 32 * side, y: y)
        i == 0 ? path.move(to: at) : path.line(to: at)
      }
      path.close()
    }
    color.setFill()
    path.fill()
  }

  static func draw(_ rect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    // Cells are whole screen pixels, so the tile's side is a multiple of the cell.
    let scale = max(0.01, abs(context.convertToDeviceSpace(CGSize(width: 1, height: 1)).width)), pixels = rect.width * scale
    let tile = pixels * 824 / 1024
    let cell: CGFloat, cells: Int, side: CGFloat
    if pixels < 88 {
      let k = max(1, (min(pixels * 0.9, pixels * 26 / 32 + 4) / 13).rounded(.down))
      (cells, cell) = Int(k) % 2 == 0 ? (26, k / 2) : (13, k)
      side = CGFloat(cells) * cell
    } else {
      cell = tile < 150 ? 2 : max(2, (tile / 206).rounded())
      side = tile.rounded()
      cells = Int((side / cell).rounded(.up))
    }
    let left = ((pixels - side) / 2).rounded(.down) / scale, box = NSRect(x: rect.minX + left, y: rect.minY + left, width: side / scale, height: side / scale)
    let outline = NSBezierPath(roundedRect: box, xRadius: box.width * 0.2246, yRadius: box.width * 0.2246)
    guard let picture = picture(cells) else { return }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    if pixels >= 88 {
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      (shadow.shadowColor, shadow.shadowBlurRadius) = (NSColor(white: 0, alpha: 0.34), pixels * 0.022)
      shadow.shadowOffset = NSSize(width: 0, height: -pixels * 0.011)
      shadow.set()
      NSColor(hex: 0x050d34).setFill()
      outline.fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    // The grid starts at the tile's top left; a last part of a cell is cut off by the tile.
    let full = CGFloat(cells) * cell / scale, flipped = NSGraphicsContext.current?.isFlipped == true
    let image = NSImage(cgImage: picture, size: NSSize(width: cells, height: cells))
    image.draw(
      in: NSRect(x: box.minX, y: flipped ? box.minY : box.maxY - full, width: full, height: full), from: .zero, operation: .sourceOver, fraction: 1,
      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
    if pixels >= 88 {
      NSColor(hex: 0xbed4ff, 0.30).setStroke()
      outline.lineWidth = rect.width * 0.004
      outline.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
  }

  private typealias RGB = SIMD3<Double>
  private static func rgb(_ hex: UInt32) -> RGB { RGB(Double(hex >> 16), Double(hex >> 8 & 255), Double(hex & 255)) }
  private static let cool = [0x03071f, 0x050d34, 0x081a5c, 0x0c2684, 0x1238ae, 0x1b4dd2, 0x2f66ee].map(rgb)
  private static let warm = [0x3a1410, 0x7d300d, 0xbb5411, 0xec8526, 0xffb347, 0xffd888, 0xfff4d6].map(rgb)
  private static let bayer = [0.0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
  private static var made = [Int: CGImage]()

  private static func picture(_ n: Int) -> CGImage? {
    if let image = made[n] { return image }
    let colors = n == 13 ? tiny() : n == 26 ? little() : body(n)
    let bytes = colors.flatMap { c -> [UInt8] in [UInt8(c.x), UInt8(c.y), UInt8(c.z), 255] }
    guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    made[n] = CGImage(
      width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    return made[n]
  }
  private static func body(_ n: Int) -> [RGB] {
    func c(_ v: Double) -> Double { min(1, max(0, v)) }
    func pick(_ ramp: [RGB], _ v: Double) -> RGB { ramp[Int((c(v) * 6).rounded())] }
    let (x0, x1, y0, y1, bar, ground, end) = (0.275, 0.555, 0.140, 0.525, 0.365, 0.600, 0.865), rows = n >= 100
    return (0..<n * n).map { i in
      let x = (Double(i % n) + 0.5) / Double(n), y = (Double(i / n) + 0.5) / Double(n), b = (bayer[(i / n & 3) * 4 + (i % n & 3)] + 0.5) / 16 - 0.5
      if x >= x0, x < x1, y >= y0, y < y1 { return abs(y - bar) < 0.022 * 0.62 ? cool[1] : pick(warm, 0.80 + 0.24 * (y - y0) / (y1 - y0) + b * 0.12) }
      let horizon = ground + 0.035 * pow((x - 0.45) * 2, 2)
      if y < horizon { return pick(cool, 0.20 + 0.62 * y / horizon + 0.42 * exp(-hypot(max(x0 - x, 0, x - x1), max(y0 - y, 0, y - y1)) / 0.05) + b * 0.16) }
      let v = (y - horizon) / (1 - horizon), q = (((1 + v * 5).squareRoot() - 1) * 7.2 + (x - 0.4) * (x - 0.4) * 2.2).truncatingRemainder(dividingBy: 1)
      let row = rows ? (q < 0.62 ? 0.55 + 0.45 * sin(.pi * q / 0.62) : 0.05) : 0.55
      let k = (y - ground) / (end - ground), left = x0 + 0.215 * k - 0.075 * k * 0.2, right = x1 + 0.215 * k + 0.075 * k, soft = 0.016 + 0.03 * k
      var light = c((x - left) / soft + 0.5) * c((right - x) / soft + 0.5) * c((k + 0.02) * 30) * c((1 - k) * 9) * (1 - 0.50 * c(k)) * (rows ? 0.55 + 0.5 * row : 1)
      if abs(k - 0.46) < 0.035 { light *= 0.25 }
      return light > 0.12 + (b + 0.5) * 0.34 ? pick(warm, 0.22 + light * 0.70 + b * 0.13) : pick(cool, 0.05 + 0.26 * row * (1 - v * 0.5) + b * 0.16)
    }
  }
  /// Rectangles on a grid: x, y, width, height, colour.
  private static func grid(_ n: Int, _ boxes: [(Int, Int, Int, Int, UInt32)]) -> [RGB] {
    var out = [RGB](repeating: rgb(0x050d34), count: n * n)
    for (x, y, w, h, c) in boxes { for j in y..<min(n, y + h) { for i in x..<min(n, x + w) { out[j * n + i] = rgb(c) } } }
    return out
  }
  private static func little() -> [RGB] {
    grid(26, [
      (0, 0, 26, 5, 0x0b2580), (0, 5, 26, 5, 0x0f30a0), (0, 10, 26, 6, 0x1640c0), (7, 4, 8, 10, 0x1b4dd2), (8, 5, 6, 4, 0xffd888), (8, 10, 6, 4, 0xfff4d6),
      (8, 9, 6, 1, 0x081a5c), (9, 17, 7, 1, 0xffb347), (10, 18, 7, 1, 0xffb347), (11, 19, 8, 1, 0x7d300d), (11, 20, 8, 1, 0xec8526), (12, 21, 9, 1, 0xbb5411),
      (13, 22, 9, 1, 0xbb5411),
    ])
  }
  private static func tiny() -> [RGB] {
    grid(13, [
      (0, 0, 13, 3, 0x0c2888), (0, 3, 13, 5, 0x143cb8), (4, 2, 4, 5, 0xffe2a0), (4, 5, 4, 2, 0xfff4d6), (5, 9, 4, 1, 0xffb347), (6, 10, 5, 1, 0xec8526),
      (7, 11, 5, 1, 0xa04812),
    ])
  }
}
