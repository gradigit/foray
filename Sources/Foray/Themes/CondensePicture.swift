import AppKit
import CoreText

/// What the swarm forms: a picture sampled on the lattice. How much of a cell it covers is the size of that dot.
struct CondensePicture {
  struct Goal {
    var x, y, size, tone: Float
    var amber: Bool
    var column, row: Int
    var key: Int { row << 16 | column }
    /// When a download reaches this dot, 0..<1.
    var turn: Double { CondenseMark.hash(key, 9) }
  }
  var goals = [Goal]()
  /// The column the picture starts at. A picture that continues another one takes its dots along when it moves.
  var origin = 0
  var line = "", fontSize: CGFloat = 0
  var middle: CGPoint {
    let x = goals.map(\.x), y = goals.map(\.y)
    return CGPoint(x: Double((x.min() ?? 0) + (x.max() ?? 0)) / 2, y: Double((y.min() ?? 0) + (y.max() ?? 0)) / 2)
  }
  var bounds: CGRect {
    goals.reduce(CGRect.null) { $0.union(CGRect(x: Double($1.x), y: Double($1.y), width: 0, height: 0)) }
  }
  func continues(_ other: CondensePicture) -> Bool {
    fontSize == other.fontSize && !line.isEmpty && !other.line.isEmpty && (line.hasPrefix(other.line) || other.line.hasPrefix(line))
  }

  private static let ink = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), amber = NSColor(hex: 0xffb347).cgColor

  /// The F, and as many of "oray" as have joined it, in the middle of `size`.
  static func mark(_ size: CGSize, cell: CGFloat, height: CGFloat, center: CGFloat, letters: Int = 0) -> CondensePicture {
    // A dot of the F is a disc of lattice dots. Whole cells apart, so every disc looks the same.
    let pitch = max(3, (height / 4.9 / cell).rounded()) * cell, u = pitch / 36
    let word = text(String("oray".prefix(letters)), size: 176 * u), width = letters == 0 ? 140 * u : 170 * u + word.width
    let origin = ((size.width - width) / 2 / cell).rounded() * cell, top = ((size.height * center - 88 * u) / cell).rounded() * cell
    var out = sample(size, cell) { c in
      CondenseMark.dots { k, r, hot in
        c.setFillColor(hot ? amber : ink)
        let x = origin + (4 * u / cell).rounded() * cell + 3.5 * cell + CGFloat(k) * pitch, y = top + 3.5 * cell + CGFloat(r) * pitch
        c.fillEllipse(in: CGRect(x: x - 15 * u, y: y - 15 * u, width: 30 * u, height: 30 * u))
      }
      word.draw(c, CGPoint(x: origin + 170 * u, y: top + 176 * u))
    }
    (out.origin, out.line, out.fontSize) = (Int(origin / cell), "F" + "oray".prefix(letters), pitch)
    return out
  }

  /// `hot`: these characters are amber.
  static func word(_ string: String, _ size: CGSize, cell: CGFloat, height: CGFloat, baseline: CGFloat, width: CGFloat = 0.89, hot: Range<Int>? = nil) -> CondensePicture {
    // Hangul arrives in pieces from some places. Put together it is one shape.
    var line = String(string.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isNewline).joined(separator: " ").suffix(80))
    let room = size.width * width
    var word = text(line, size: height, hot: hot)
    if word.width > room {
      // Smaller until the dots stop reading as letters. Then only the end of the line shows, where you are typing.
      let fits = max(min(height, 15 * cell), height * room / word.width * 0.99)
      word = text(line, size: fits, hot: hot)
      while word.width > room, line.count > 1 { line.removeFirst(); word = text(line, size: fits) }
    }
    let origin = ((size.width - word.width) / 2 / cell).rounded() * cell, y = (size.height * baseline / cell).rounded() * cell
    var out = sample(size, cell) { word.draw($0, CGPoint(x: origin, y: y)) }
    (out.origin, out.line, out.fontSize) = (Int(origin / cell), line, word.size)
    return out
  }

  private struct Word {
    var line: CTLine, width, size: CGFloat
    func draw(_ c: CGContext, _ at: CGPoint) {
      c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
      c.textPosition = at
      CTLineDraw(line, c)
    }
  }
  private static func text(_ string: String, size: CGFloat, hot: Range<Int>? = nil) -> Word {
    let font = Theme.condense.heading(size)
    // A little stroke around the letters: the regular weight is thinner than two dots.
    let all: [NSAttributedString.Key: Any] = [.font: font, .kern: -0.04 * size, .strokeWidth: -3.2, .foregroundColor: NSColor.white, .strokeColor: NSColor.white]
    let styled = NSMutableAttributedString(string: string, attributes: all)
    if let hot, hot.upperBound <= styled.length {
      styled.addAttributes([.foregroundColor: NSColor(hex: 0xffb347), .strokeColor: NSColor(hex: 0xffb347)], range: NSRange(hot))
    }
    let line = CTLineCreateWithAttributedString(styled)
    return Word(line: line, width: CTLineGetTypographicBounds(line, nil, nil, nil) + 0.04 * size, size: size)
  }

  private static func sample(_ size: CGSize, _ cell: CGFloat, _ draw: (CGContext) -> Void) -> CondensePicture {
    let fine = 3, nx = Int((size.width / cell).rounded(.up)), ny = Int((size.height / cell).rounded(.up)), stride = nx * fine * 4
    var out = CondensePicture()
    guard
      let c = CGContext(
        data: nil, width: nx * fine, height: ny * fine, bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return out }
    c.translateBy(x: 0, y: CGFloat(ny * fine))
    c.scaleBy(x: CGFloat(fine) / cell, y: -CGFloat(fine) / cell)
    draw(c)
    guard let px = c.data?.assumingMemoryBound(to: UInt8.self) else { return out }
    let full = Float(255 * fine * fine), step = Float(cell)
    for y in 0..<ny {
      for x in 0..<nx {
        var red = 0, blue = 0, alpha = 0
        for j in 0..<fine {
          for i in 0..<fine {
            let k = (y * fine + j) * stride + (x * fine + i) * 4
            red += Int(px[k]); blue += Int(px[k + 2]); alpha += Int(px[k + 3])
          }
        }
        let cover = Float(alpha) / full
        guard cover > 0.2 else { continue }
        let hot = red - blue > alpha / 3
        let tone = (hot ? 0.8 : 1) * (0.72 + 0.28 * cover) + Float(CondenseMark.hash(x, y) - 0.5) * 0.1
        out.goals.append(
          Goal(x: (Float(x) + 0.5) * step, y: (Float(y) + 0.5) * step, size: step * 0.84 * min(1, cover * 1.15).squareRoot(), tone: min(1, tone), amber: hot, column: x, row: y))
      }
    }
    return out
  }
}
