import AppKit
import Metal

extension Theme {
  static let condense = Theme(
    id: "condense", name: "Condense", line: "Dots that gather into what you asked for",
    dark: Look(
      tint: NSColor(hex: 0x1b1f2d, 0.86), ink: NSColor(hex: 0xf3f6ff), dim: NSColor(hex: 0xc0c9e0), hair: NSColor(hex: 0xb4c8ff, 0.13),
      key: NSColor(hex: 0xc8d7ff, 0.13), selection: [NSColor(hex: 0x86abff, 0.20)], selectionEdge: .clear, accent: NSColor(hex: 0x6d96ff)),
    light: Look(
      tint: NSColor(hex: 0xfafbff, 0.88), ink: NSColor(hex: 0x10162b), dim: NSColor(hex: 0x4a546e), hair: NSColor(hex: 0x101e50, 0.12),
      key: NSColor(hex: 0x101e50, 0.08), selection: [NSColor(hex: 0x2450f0, 0.13)], selectionEdge: .clear, accent: NSColor(hex: 0x2450f0)),
    radius: 18, selectionRadius: 9, brandFont: "Orbit-Regular",
    edge: CondenseMark.edge, mark: CondenseMark.mark, icon: CondenseMark.icon,
    scene: { try CondenseScene($0) })
}

/// The F: four dots by five, one of them amber, the thing you asked for. Large, each dot is a block of four by four.
enum CondenseMark {
  static let rows = ["1111", "1000", "11A0", "1000", "1000"].map(Array.init)
  /// Calls back for every dot of the small F: column, row, amber.
  static func dots(_ each: (Int, Int, Bool) -> Void) {
    for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() where v != "0" { each(c, r, v == "A") } }
  }
  /// The same number for the same place, 0..<1.
  static func hash(_ a: Int, _ b: Int = 0) -> Double {
    var n = UInt32(truncatingIfNeeded: a) &* 374_761_393 &+ UInt32(truncatingIfNeeded: b) &* 668_265_263
    n = (n ^ n >> 13) &* 1_274_126_177
    return Double(n ^ n >> 16) / 4_294_967_296
  }

  static func edge(_ bounds: NSRect, _ dark: Bool) {
    (dark ? NSColor(hex: 0xbed0ff, 0.16) : NSColor(hex: 0x101e50, 0.14)).setStroke()
    let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 17.5, yRadius: 17.5)
    line.stroke()
  }

  static func mark(_ rect: NSRect, _ color: NSColor) {
    topDown(rect) { c in
      c.setFillColor(color.cgColor)
      let u = rect.width / 30
      dots { k, r, _ in c.fillEllipse(in: CGRect(x: (8.5 + 3.5 * CGFloat(k)) * u, y: (6.5 + 3.5 * CGFloat(r)) * u, width: 3 * u, height: 3 * u)) }
    }
  }

  static func icon(_ rect: NSRect) {
    let size = rect.width
    topDown(rect) { c in
      if size > 64 { return large(c, size) }
      // Small sizes have drawings of their own, on whole pixels: a margin, then the pitch and size of a dot.
      let (side, margin, pitch, dot): (CGFloat, CGFloat, CGFloat, CGFloat) = size < 24 ? (16, 0, 3, 2) : size <= 48 ? (32, 1, 5, 4) : (64, 6, 8, 7)
      c.scaleBy(x: size / side, y: size / side)
      c.addPath(squircle(CGRect(x: margin, y: margin, width: side - 2 * margin, height: side - 2 * margin)))
      c.setFillColor(NSColor(hex: 0x1a3bd2).cgColor)
      c.fillPath()
      let x = ((side - 3 * pitch - dot) / 2).rounded() + (side == 16 ? 0 : 1), y = ((side - 4 * pitch - dot) / 2).rounded()
      dots { k, r, amber in
        c.setFillColor((amber ? NSColor(hex: 0xffc163) : .white).cgColor)
        let at = CGRect(x: x + CGFloat(k) * pitch, y: y + CGFloat(r) * pitch, width: dot, height: dot)
        side == 16 ? c.fill(at) : c.fillEllipse(in: at)
      }
    }
  }

  private static func large(_ c: CGContext, _ size: CGFloat) {
    let margin = size * 100 / 1024, t = size * 824 / 1024, p = t / 26
    func dot(_ k: Int, _ r: Int, _ radius: CGFloat, _ color: UInt32) {
      c.setFillColor(NSColor(hex: color).cgColor)
      c.fillEllipse(in: CGRect(x: margin + (CGFloat(k) + 0.5) * p - radius, y: margin + (CGFloat(r) + 0.5) * p - radius, width: 2 * radius, height: 2 * radius))
    }
    c.saveGState()
    c.addPath(squircle(CGRect(x: margin, y: margin, width: t, height: t)))
    c.clip()
    c.setFillColor(NSColor(hex: 0x1a3bd2).cgColor)
    c.fill(CGRect(x: margin, y: margin, width: t, height: t))
    for r in 0..<26 {
      for k in 0..<26 {
        let a = Double(k) * 0.588 - Double(r) * 0.809, b = Double(k) * 0.809 + Double(r) * 0.588
        let s = 0.5 + 0.32 * sin(b * 0.75 + 1.8 * sin(a * 0.13)) + 0.18 * sin(b * 2.1 + a * 0.21)
        let v = min(1, max(0, s * 0.62 + Double(r) / 26 * 0.42 + (hash(k, r) - 0.5) * 0.22 - 0.12))
        dot(k, r, p * (0.2 + 0.2 * v), v > 0.66 ? 0x3d66f2 : v > 0.4 ? 0x2a4fe2 : 0x1533b8)
      }
    }
    c.restoreGState()
    for r in 0..<20 {
      for k in 0..<16 where rows[r >> 2][k >> 2] != "0" {
        let amber = rows[r >> 2][k >> 2] == "A", arm = k >= 4, top = r < 4
        let u = arm ? Double(k - 3) / Double((top ? 16 : 12) - 3) : 0
        if !amber, arm, top, hash(k, r + 31) < (u - 0.55) * 1.15 { continue }
        dot(k + 6, r + 3, p * 0.45 * (arm && !amber ? 1 - 0.34 * u * (top ? 1 : 0.5) : 1), amber ? 0xffb94f : 0xffffff)
      }
    }
    // Still on their way in, along the arm.
    for (k, r, s) in [(22, 3, 0.6), (22, 5, 0.66), (23, 4, 0.5), (23, 6, 0.42), (24, 3, 0.3), (24, 5, 0.36)] { dot(k, r, p * 0.45 * s, 0xffffff) }
  }

  private static func squircle(_ r: CGRect) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: (0..<240).map { i in
      let a = Double(i) / 240 * 2 * .pi, x = cos(a), y = sin(a)
      return CGPoint(x: r.midX + r.width / 2 * copysign(pow(abs(x), 0.4), x), y: r.midY + r.height / 2 * copysign(pow(abs(y), 0.4), y))
    })
    path.closeSubpath()
    return path
  }

  /// Origin at the top left of `rect`, y down, whatever the view does.
  private static func topDown(_ rect: NSRect, _ draw: (CGContext) -> Void) {
    guard let now = NSGraphicsContext.current else { return }
    let c = now.cgContext
    c.saveGState()
    c.translateBy(x: rect.minX, y: now.isFlipped ? rect.minY : rect.maxY)
    if !now.isFlipped { c.scaleBy(x: 1, y: -1) }
    draw(c)
    c.restoreGState()
  }
}
