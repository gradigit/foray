import Foundation

/// The land of Night Walk, painted once on the CPU. A cell holds what it is (`LandStuff`), its tone and the way it faces,
/// never a colour: the shader picks the colour for the hour. One cell is one of the picture's own pixels.
/// Every number is the mockup's (world.js), down to its random numbers, so the land is the same one.
enum LandStuff: UInt8 { case none, land, path, wall, roof, window, tree, dark, lamp, stone, far, mid, townWindow, cloud }

final class LandLayer {
  let width, height: Int, wraps: Bool
  let cells: UnsafeMutablePointer<UInt8>  // four to a cell: stuff * 16, tone, facing left to right, facing up
  init(_ width: Int, _ height: Int, wraps: Bool = false) {
    (self.width, self.height, self.wraps) = (width, height, wraps)
    cells = .allocate(capacity: width * height * 4)
    cells.initialize(repeating: 0, count: width * height * 4)
  }
  deinit { cells.deallocate() }
  @inline(__always) func set(_ x: Double, _ y: Double, _ m: LandStuff, _ tone: Double = 0.5, _ side: Double = 0, _ up: Double = 0.5) {
    var x = x
    if wraps { x = x.truncatingRemainder(dividingBy: Double(width)); if x < 0 { x += Double(width) } }
    guard x > -1, y > -1, x < Double(width), y < Double(height) else { return }
    let c = cells + (Int(y) * width + Int(x)) * 4
    c[0] = m.rawValue * 16
    c[1] = UInt8(cl(tone) * 255)
    c[2] = UInt8(cl(side * 0.5 + 0.5) * 255)
    c[3] = UInt8(cl(up) * 255)
  }
  @inline(__always) func empty(_ x: Double, _ y: Double) -> Bool {
    guard x > -1, y > -1, x < Double(width), y < Double(height) else { return true }
    return cells[(Int(y) * width + Int(x)) * 4] == 0
  }
}

@inline(__always) private func cl(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { v < a ? a : v > b ? b : v }
@inline(__always) private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = cl((x - a) / (b - a)); return t * t * (3 - 2 * t) }

// Noise. Integers wrap as they do in JavaScript.
@inline(__always) private func hash(_ v: Int64) -> Double {
  var n = UInt32(truncatingIfNeeded: v)
  n = (n ^ (n >> 15)) &* 0x2c1b_3c6d
  n = (n ^ (n >> 12)) &* 0x297a_2d39
  return Double(n ^ (n >> 15)) / 4_294_967_296
}
@inline(__always) private func h1(_ n: Double) -> Double { let s = sin(n * 127.1 + 11.7) * 43758.5453; return s - s.rounded(.down) }
@inline(__always) private func h2(_ x: Double, _ y: Double) -> Double { hash((Int64(x * 8) &* 73_856_093) ^ (Int64(y * 8) &* 19_349_663)) }
@inline(__always) private func n1(_ x: Double) -> Double {
  let i = x.rounded(.down), f = x - i, k = Int64(i) * 7919
  return mix(hash(k + 3), hash(k + 7922), f * f * (3 - 2 * f))
}
@inline(__always) private func n2(_ x: Double, _ y: Double) -> Double {
  let i = x.rounded(.down), j = y.rounded(.down)
  var u = x - i, v = y - j
  u = u * u * (3 - 2 * u)
  v = v * v * (3 - 2 * v)
  return mix(mix(h2(i, j), h2(i + 1, j), u), mix(h2(i, j + 1), h2(i + 1, j + 1), u), v)
}
private struct Dice {
  var seed: UInt32
  mutating func roll() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed) / 4_294_967_296 }
}
@inline(__always) private func steps(_ from: Double, _ to: Double, through: Bool = false, _ body: (Double) -> Void) {
  var v = from
  while through ? v <= to : v < to { body(v); v += 1 }
}
@inline(__always) private func whole(_ v: Double) -> Double { (v + 0.5).rounded(.down) }

enum Land {
  static let height = 420, shore = 212
  static let width = 3300
  private static let H = 420.0, shoreY = 212.0

  /// The five layers, nearest last but one: near, mid, far, clouds, fore.
  static func paint() -> [LandLayer] {
    let painters = [near, mid, far, clouds, fore]
    var out = [LandLayer?](repeating: nil, count: painters.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: painters.count) { i in
      let layer = painters[i]()
      lock.withLock { out[i] = layer }
    }
    return out.map { $0! }
  }

  // MARK: The path, which the light walks

  private static let bends: [(Double, Double)] = [
    (503, 262), (492, 270), (508, 281), (566, 290), (640, 293), (720, 302), (800, 304), (862, 296), (905, 276), (942, 254), (985, 240), (1040, 242),
    (1092, 258), (1150, 272), (1230, 278), (1320, 280), (1400, 277), (1452, 277), (1500, 271), (1560, 266), (1620, 267), (1680, 273), (1735, 278),
    (1800, 284), (1880, 284), (1950, 276), (2010, 267), (2064, 262), (2120, 264), (2200, 276), (2290, 288), (2390, 292), (2490, 300), (2580, 304),
    (2670, 298), (2730, 284), (2768, 272), (2806, 262),
  ]
  /// Points on it, each with how far it is from the door.
  private static let path: [(x: Double, y: Double, far: Double)] = {
    func c(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
      0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t)
    }
    var out = [(x: Double, y: Double, far: Double)]()
    for i in 0..<bends.count - 1 {
      func at(_ k: Int) -> (Double, Double) { bends[max(0, min(bends.count - 1, k))] }
      let (a, b, d, e) = (at(i - 1), at(i), at(i + 1), at(i + 2))
      var t = 0.0
      while t < 1 {
        let x = c(a.0, b.0, d.0, e.0, t), y = c(a.1, b.1, d.1, e.1, t)
        out.append((x, y, out.last.map { $0.far + hypot(x - $0.x, y - $0.y) } ?? 0))
        t += 0.02
      }
    }
    return out
  }()
  static let pathLength = path.last!.far
  static func point(_ far: Double) -> (x: Double, y: Double) {
    let far = cl(far, 0, pathLength)
    var a = 0, b = path.count - 1
    while b - a > 1 { let m = (a + b) / 2; if path[m].far > far { b = m } else { a = m } }
    let p = path[a], q = path[b], f = (far - p.far) / max(1e-6, q.far - p.far)
    return (mix(p.x, q.x, f), mix(p.y, q.y, f))
  }
  /// How far along the path is above or below `x`.
  static func far(at x: Double) -> Double { path.min { abs($0.x - x) + ($0.far < 30 ? 0.01 : 0) < abs($1.x - x) + ($1.far < 30 ? 0.01 : 0) }!.far }

  // MARK: Things

  /// A rounded clump of leaves or vapour: flat planes, ragged edge.
  private static func puff(_ L: LandLayer, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ m: LandStuff, _ tone: Double, _ rag: Double = 0.12) {
    steps(-ry - 1, ry + 1, through: true) { y in
      steps(-rx - 1, rx + 1, through: true) { x in
        let u = x / rx, v = y / ry, r = u * u + v * v + (n2((cx + x) * 0.45 + 9, (cy + y) * 0.45) - 0.5) * rag * 4
        if r > 1 { return }
        let k = ((-v * 0.8 + 0.5 + (n2((cx + x) * 0.3, (cy + y) * 0.3 + 40) - 0.5) * 0.5) * 5).rounded(.down) / 5
        L.set(cx + x, cy + y, m, tone, cl(u * 0.95, -1, 1), cl(k))
      }
    }
  }
  private static func tree(_ L: LandLayer, _ x: Double, _ y: Double, _ s: Double) {
    steps(0, 9 * s) { i in
      let w = max(1, 1.6 * s - i * 0.05 * s)
      steps(-w / 2, w / 2) { k in L.set(x + k + sin(i * 0.2) * s * 0.5, y - i, .tree, 0.35, k > 0 ? 0.7 : -0.7, 0.1) }
    }
    let clumps: [(Double, Double, Double, Double)] = [
      (-7, -13, 7, 5), (7, -12, 7, 5), (0, -12, 9, 5), (-4, -18, 7, 5), (5, -19, 7, 6), (0, -23, 6, 4), (-9, -10, 4, 3), (11, -9, 4, 3),
    ]
    for (a, b, rx, ry) in clumps { puff(L, x + a * s, y + b * s, rx * s, ry * s, .tree, 0.75) }
  }
  private static func poplar(_ L: LandLayer, _ x: Double, _ y: Double, _ h: Double) {
    steps(0, h) { i in
      let w = (h * 0.13) * sin(.pi * pow(1 - i / h, 0.62) * 0.94 + 0.12) + 0.4 + (h1(x * 3 + i) - 0.5) * 1.1
      steps(-w, w, through: true) { k in L.set(x + k, y - i, .tree, 0.7, k / w, 0.35 + 0.3 * h2(x + k, (i / 2).rounded(.down))) }
    }
  }
  /// A house seen three quarters: the gable with the window, the long roof behind it. `lamp` lights its windows.
  private static func house(_ L: LandLayer, _ x: Double, _ y: Double, _ k: Double, _ lamp: Double, _ flip: Double) {
    let g = whole(26 * k), l = whole(42 * k), w = 15 * k, a = 15 * k, half = 26 * k / 2, mid = (26 * k - 1) / 2
    func put(_ px: Double, _ py: Double, _ m: LandStuff, _ tone: Double, _ side: Double, _ up: Double) { L.set(x + (flip > 0 ? px : -px), y + py, m, tone, side, up) }
    func grain(_ i: Double, _ j: Double, _ a: Double = 2, _ b: Double = 2) -> Double { h2((i / a).rounded(.down), (j / b).rounded(.down)) - 0.5 }
    steps(0, l) { i in steps(0, whole(w)) { j in put(g + i, -j, .wall, j < 2 ? 0.3 : 0.62 + grain(i, j) * 0.1, 0.55 * flip, 0.12) } }
    steps(-1, l + 3) { i in
      steps(0, whole(a), through: true) { j in
        let u = j / a, seam = Int(j) % 3 == 0 ? 0.42 : 0.8
        put(whole(half) + i + whole((1 - u) * half), -whole(w) - j + 2, .roof, j < 2 ? 0.25 : seam + (h2((i / 4).rounded(.towardZero), (j / 3).rounded(.towardZero)) - 0.5) * 0.22, 0.3 * flip, 0.75)
      }
    }
    steps(0, g) { i in
      steps(0, w + a * (1 - abs(i - mid) / half)) { j in put(i, -j, .wall, j < 2 ? 0.3 : 0.95 + grain(i, j) * 0.08, -0.75 * flip, 0.1) }
    }
    steps(-2, g + 2) { i in
      let u = abs(i - mid) / half, top = whole(w + a * (1 - u))
      steps(0, 2) { j in put(i, -top - j + (u > 1 ? 1 : 0), .roof, j > 0 ? 1 : 0.3, -0.5 * flip, j > 0 ? 1 : 0.2) }
    }
    let ww = whole(7 * k), wh = whole(9 * k), wx = whole(half - ww / 2), wy = whole(6 * k)
    steps(-1, ww, through: true) { i in
      steps(-1, wh, through: true) { j in
        let edge = i < 0 || j < 0 || i >= ww || j >= wh
        put(wx + i, -wy - j, edge ? .wall : .window, edge ? 0.2 : lamp / 15, 0, j == whole(wh * 0.42) ? 0.35 : 1)
      }
    }
    steps(0, whole(5 * k)) { i in
      steps(0, whole(5 * k)) { j in put(g + whole(8 * k) + i, -whole(6 * k) - j, .window, lamp / 15, 0, i == whole(2 * k) ? 0.3 : 0.62) }
    }
    steps(0, whole(6 * k)) { i in steps(0, whole(10 * k)) { j in put(g + whole(24 * k) + i, -j, .wall, 0.12, 0, 0.1) } }
    let ch = whole(9 * k)
    steps(0, whole(5 * k)) { i in
      steps(0, ch) { j in put(g + whole(20 * k) + i, -whole(w + a * 0.72) - j, .stone, j > ch - 3 ? 0.95 : 0.6, i < 2 ? -0.7 * flip : 0.4 * flip, j > ch - 2 ? 1 : 0.2) }
    }
  }
  private static func post(_ L: LandLayer, _ x: Double, _ y: Double, _ lamp: Double, _ h: Double) {
    steps(0, h) { L.set(x, y - $0, .dark) }
    steps(-2, 2, through: true) { i in
      L.set(x + i, y - h - 5, .dark)
      if abs(i) < 2 { L.set(x + i, y - h - 6, .dark) }
      L.set(x + i, y - h, .dark)
    }
    steps(-1, 1, through: true) { i in steps(1, 5) { j in L.set(x + i, y - h - j, .lamp, lamp / 15) } }
    for (a, b) in [(-2.0, 1.0), (2, 1), (-2, 4), (2, 4)] { L.set(x + a, y - h - b, .dark) }
  }

  // MARK: The layers

  /// The near hills, tea in rows, each placed by hand, back to front.
  private struct Hill { var x, top, left, right, drop, power, rows, tilt, curve: Double }
  private static let hills: [Hill] = [
    [150, 258, 330, 300, 90, 2.2, 1.0, -1.2, 2.2], [505, 247, 210, 330, 120, 2.7, 1.15, 1.6, 2.6], [-60, 300, 300, 330, 120, 2.1, 1.5, 2.2, 1.5],
    [985, 205, 230, 215, 150, 2.1, 1.05, 1.4, 3.6], [1235, 246, 190, 170, 150, 2.3, 1.1, -1.8, 2.2], [742, 304, 250, 300, 110, 2.2, 1.55, -2.4, 1.8],
    [1110, 300, 240, 260, 130, 2.2, 1.6, 2.6, 1.6], [1385, 262, 170, 175, 190, 2.6, 1.2, 2.0, 2.4], [1775, 258, 212, 230, 190, 2.6, 1.2, -2.0, 2.4],
    [1480, 372, 260, 240, 60, 2, 1.9, 2.2, 1.2], [2085, 243, 260, 300, 130, 2.6, 1.1, -1.5, 2.8], [1900, 312, 230, 230, 130, 2.2, 1.6, 2.4, 1.6],
    [2360, 262, 230, 240, 130, 2.2, 1.15, 1.7, 2.4], [2210, 322, 260, 280, 120, 2.2, 1.7, -2.2, 1.5], [2815, 245, 250, 300, 130, 2.7, 1.1, 1.5, 2.6],
    [3190, 262, 230, 300, 130, 2.2, 1.2, -1.6, 2.2], [2570, 308, 270, 260, 120, 2.2, 1.6, 2.2, 1.7], [3010, 318, 240, 300, 120, 2.2, 1.7, -2.3, 1.6],
    [330, 356, 330, 330, 60, 2, 2.1, -2.0, 1.1], [900, 366, 300, 320, 60, 2, 2.1, 2.1, 1.1], [2050, 376, 320, 320, 60, 2, 2.1, -2, 1.1],
    [2800, 368, 340, 330, 60, 2, 2.1, 2.1, 1.1],
  ].map { Hill(x: $0[0], top: $0[1], left: $0[2], right: $0[3], drop: $0[4], power: $0[5], rows: $0[6], tilt: $0[7], curve: $0[8]) }

  /// One column of the hills. Columns don't touch each other, so they are painted on every core at once.
  private static func column(_ L: LandLayer, _ column: Int) {
    let x = Double(column), H = Int(Self.H), cells = L.cells + column * 4, row = L.width * 4
    var own = [Int8](repeating: -1, count: H)
    for k in stride(from: hills.count - 1, through: 0, by: -1) {
      let h = hills[k], n = Double(k), u = (x - h.x) / (x < h.x ? h.left : h.right)
      let top = h.top + h.drop * (1 - exp(-pow(abs(u), h.power))) + (n1(x * 0.07 + h.x) - 0.5) * 1.5
      if top > Self.H || abs(u) > 2.4 { continue }
      for line in max(0, Int(top.rounded(.up)))..<max(0, Int(top.rounded(.up)), H) {
        if own[line] >= 0 { break }
        let y = Double(line), v = y - top, wide = 2.7 * h.rows
        let lump = n2(x * 0.34 + n * 3, v * 0.12) - 0.5
        let bend = h.tilt * u * 1.3 + h.curve * u * u * 0.5
        let r = 18 / wide * ((1 + v / 9).squareRoot() - 1) + bend + (n2(x * 0.018 + n * 9, y * 0.03) - 0.5) * 1.1 + lump * 0.26
        let f = r - r.rounded(.down), sp = wide * (1 + v / 9).squareRoot(), leaf = f < 0.68
        let bush = leaf ? sin(.pi * pow(f / 0.68, 0.72)) : 0, clump = n2(x * 0.42 + r.rounded(.down) * 17.3, n * 3.1)
        let bare = smooth(0.76, 0.81, n2(x * 0.016 + n * 5.3, v * 0.021 + n * 2.1) + (n2(x * 0.2, y * 0.2) - 0.5) * 0.05)
        let fine = smooth(1.6, 3.4, sp)
        var up = mix(0.5, leaf ? 0.35 + 0.65 * (1 - f / 0.68) : 0, fine) * (0.82 + 0.36 * clump), t = mix(0.6, 0.28 + 0.62 * bush, fine)
        if clump < 0.07 && leaf { t *= 0.75; up *= 0.75 }
        t = mix(t, 0.50 + (h2((x / 2).rounded(.down), y) - 0.5) * 0.10, bare)
        up = mix(up, 0.42, bare)
        if v < 1 + n1(x * 0.35 + n * 7) * 1.6 { up = 0.95; t = 0.62 + 0.3 * n1(x * 0.21 + n * 3) }
        t *= mix(1.04, 0.5, cl(v / 150))
        L.set(x, y, .land, t, cl(u * 0.85, -1, 1), up)
        own[line] = Int8(k)
      }
    }
    // Mist where one hill dips behind the next.
    for y in stride(from: H - 2, to: 200, by: -1) where own[y] >= 0 && own[y + 1] != own[y] {
      for j in 0..<17 {
        if own[y - j] != own[y] { break }
        let q = 1 - Double(j) / 17, c = cells + (y - j) * row
        c[1] = UInt8(mix(Double(c[1]), 150, q * 0.45))
        c[3] = UInt8(mix(Double(c[3]), 70, q * 0.8))
      }
    }
  }

  static func near() -> LandLayer {
    let L = LandLayer(width, height), strip = 50
    DispatchQueue.concurrentPerform(iterations: width / strip) { s in for x in s * strip..<(s + 1) * strip { column(L, x) } }
    for (x, y, _) in path where !(x > 1452 && x < 1684) {
      let w = 1.7 + max(0, y - 238) * 0.052
      steps(-w * 1.5, w * 1.5, through: true) { a in
        steps(-w * 0.5, w * 0.5, through: true) { b in
          let p = a / (w * 1.5), q = b / (w * 0.5 + 0.3), e = p * p + q * q
          if e < 1 + (h2(x + a, y + b) - 0.5) * 0.5 && !L.empty(x + a, y + b) {
            L.set(x + a, y + b, .path, e > 0.62 ? 0.62 : 0.95 + (h2(Double(Int(x + a) >> 1), y + b) - 0.5) * 0.22, 0, 0.72)
          }
        }
      }
    }
    // The footbridge: one low arch, with water under it.
    for column in 1446...1690 {
      let x = Double(column), u = (x - 1568) / 122, d = 267 + 11 * u * u, arch = abs(u) < 0.74
      let under = max(d + 4, 300 - 31 * max(0, 1 - (u / 0.74) * (u / 0.74)).squareRoot())
      steps(d, arch ? under : min(H, d + 34)) { y in
        let j = y - d, i = Int(j), joint = i % 4 == 0 || (column + ((i >> 2) % 2) * 4) % 8 == 0
        if j < 4 || L.empty(x, y) { L.set(x, y, .stone, j < 2 ? 1 : joint ? 0.42 : 0.72, -0.25, j < 2 ? 1 : 0.25) }
      }
      if arch { for q in [0.0, 1] where L.empty(x, under + q - 1) || under < d + 6 { L.set(x, under + q - 1, .stone, 0.25, 0, 0.1) } }
      if column % 13 == 0 { steps(0, 6) { L.set(x, d - $0, .dark) } }
      L.set(x, d - 6, .dark)
    }
    house(L, 488, 263, 1.35, 1, 1)
    tree(L, 452, 262, 1.55); tree(L, 606, 262, 1.0)
    puff(L, 436, 262, 8, 4, .tree, 0.6); puff(L, 592, 263, 7, 3, .tree, 0.6)
    for (x, h) in [(300.0, 20.0), (309, 26), (318, 18), (1190, 24), (1199, 31), (1209, 22), (2262, 22), (2272, 29), (2990, 24), (3000, 31), (3010, 21)] {
      var y = 200.0
      while L.empty(x, y) && y < H { y += 1 }
      poplar(L, x, y + 3, h)
    }
    post(L, 938, 257, 2, 16); post(L, 1448, 277, 3, 17); post(L, 1692, 277, 4, 17)
    tree(L, 1300, 257, 1.15); tree(L, 1322, 260, 0.8); tree(L, 1808, 262, 1.25); tree(L, 1846, 265, 0.85)
    house(L, 2126, 262, 0.95, 5, 1); house(L, 2040, 263, 1.25, 5, -1); house(L, 2196, 270, 0.72, 5, 1)
    tree(L, 1972, 265, 1.2); tree(L, 2098, 259, 0.85)
    house(L, 2786, 263, 1.35, 6, 1)
    tree(L, 2752, 262, 1.55); tree(L, 2908, 263, 1.0); puff(L, 2738, 262, 8, 4, .tree, 0.6)
    return L
  }

  /// Across the water: low hills, terraces and small towns whose windows come on one by one.
  static func mid() -> LandLayer {
    var dice = Dice(seed: 77)
    let L = LandLayer(1900, shore), W = 1900.0
    for (cx, y, w, d, t) in [
      (90.0, 178.0, 220.0, 60.0, 0.55), (640, 170, 190, 60, 0.55), (1180, 182, 240, 50, 0.55), (1640, 168, 220, 60, 0.55), (330, 192, 240, 30, 0.8),
      (860, 190, 260, 30, 0.8), (1420, 192, 300, 30, 0.8),
    ] {
      steps(0, W) { x in
        let u = (x - cx) / w, top = y + d * (1 - exp(-u * u)) + (n1(x * 0.11 + cx) - 0.5) * 2.4
        steps(top.rounded(.up), shoreY) { yy in
          let v = yy - top, r = v * 0.42 + u * 3, terrace = r - r.rounded(.down) < 0.5 ? 0.25 : 0
          L.set(x, yy, .mid, t * (v < 1 ? 1.25 : 0.72 + terrace) + 0.18 * smooth(shoreY - 22, shoreY, yy), cl(u), v < 1 ? 1 : 0.4)
        }
      }
    }
    for _ in 0..<150 {
      let x = (dice.roll() * W).rounded(.down)
      var y = 150.0
      while L.empty(x, y) && y < shoreY - 1 { y += 1 }
      y += dice.roll() * dice.roll() * 24
      if y > shoreY - 2 { continue }
      let s = 1 + dice.roll() * 2.6
      puff(L, x, y - s, s + 0.6, s, .mid, 0.38, 0.1)
    }
    func below(_ n: Double) -> Double { (dice.roll() * n).rounded(.down) }
    for (x0, n) in [(250.0, 17), (800, 9), (1130, 20), (1660, 8)] {
      var x = x0
      for i in 0..<n {
        let w = 6 + below(8), h = 4 + below(5), b = shoreY - 1 - (dice.roll() * 9 * sin(.pi * Double(i) / Double(n))).rounded(.towardZero), roof = 2 + below(3)
        steps(0, w) { a in
          let lit = a < w * 0.35
          steps(0, h) { j in L.set(x + a, b - j, .mid, lit ? 0.62 : 0.42, lit ? -0.6 : 0.5, 0.2) }
          let q = min(a, w - 1 - a, roof)
          steps(0, q, through: true) { j in L.set(x + a, b - h - j, .mid, 0.3 + (j == q ? 0.3 : 0), 0, 0.8) }
        }
        for k in 0..<(w > 9 ? 3 : 2) {
          let wx = x + 1 + Double(k) * 3
          guard wx < x + w - 1 else { continue }
          let wy = b - 1 - below(h - 2)
          L.set(wx, wy, .townWindow, dice.roll())
          if w > 10 && dice.roll() < 0.5 { L.set(wx + 1, b - 2, .townWindow, dice.roll()) }
        }
        x += w + below(3) - 1
      }
      let sx = (x0 + (x - x0) * 0.44).rounded(.down)
      steps(0, 24) { j in
        steps(-2, 2, through: true) { a in
          if j < 15 || abs(a) <= (24 - j) / 4 { L.set(sx + a, shoreY - 4 - j, .mid, a < 0 ? 0.62 : 0.4, a < 0 ? -0.6 : 0.5, 0.3) }
        }
      }
      L.set(sx, shoreY - 16, .townWindow, 0.05)
    }
    return L
  }

  /// The far range: peaks placed by hand, each with a lit and a shaded side.
  static func far() -> LandLayer {
    let L = LandLayer(1500, shore)
    func range(_ peaks: [(x: Double, y: Double, left: Double, right: Double)], _ tone: Double, _ rough: Double) {
      steps(0, 1500) { x in
        var top = 1e9, which = 0
        for (i, p) in peaks.enumerated() {
          let d = x - p.x, n = Double(i)
          let y = p.y + abs(d) * (d < 0 ? p.left : p.right) + (n1(x * 0.09 + n * 7) - 0.5) * rough + (n1(x * 0.31 + n * 3) - 0.5) * rough * 0.45 - max(0, 8 - abs(d)) * 0.12
          if y < top { top = y; which = i }
        }
        let p = peaks[which], n = Double(which)
        steps(top.rounded(.up), shoreY) { y in
          let v = y - top, ridge = p.x + (n1(y * 0.10 + n * 5) - 0.5) * 22 * cl((y - p.y) / 22) + (y - p.y) * 0.12, s = x < ridge ? -1.0 : 1
          let spur = n2(x * 0.085 + s * y * 0.075 + n * 9, y * 0.018 + 3), face = cl(s * 0.75 + (spur > 0.55 ? 0.55 * s : spur < 0.4 ? -0.7 * s : 0), -1, 1)
          L.set(x, y, .far, tone + (v < 1 ? 0.12 : 0) + 0.42 * smooth(shoreY - 62, shoreY, y) * (1 - tone), face, v < 1.5 ? 0.8 : 0.38 + (spur > 0.5 ? 0.25 : 0))
        }
      }
    }
    range([(70, 132, 0.42, 0.36), (260, 104, 0.50, 0.40), (420, 136, 0.4, 0.5), (640, 96, 0.44, 0.52), (800, 128, 0.4, 0.3), (1010, 112, 0.5, 0.42), (1200, 138, 0.4, 0.36), (1390, 108, 0.46, 0.4)], 0.2, 9)
    range([(10, 164, 0.2, 0.22), (180, 158, 0.24, 0.2), (395, 166, 0.2, 0.24), (560, 155, 0.2, 0.26), (770, 164, 0.24, 0.2), (930, 158, 0.22, 0.2), (1110, 162, 0.24, 0.22), (1300, 156, 0.2, 0.26), (1480, 164, 0.2, 0.2)], 0.52, 5)
    return L
  }

  static func clouds() -> LandLayer {
    var dice = Dice(seed: 91)
    let L = LandLayer(1600, shore, wraps: true)
    for (x, y, w, n, k) in [(180.0, 150.0, 78.0, 11, 13.0), (560, 128, 120, 15, 17), (980, 152, 70, 9, 11), (1330, 136, 105, 13, 16)] {
      for i in 0..<n {
        let u = Double(i) / Double(n - 1) * 2 - 1, r = (1 - u * u * 0.72) * k * (0.65 + dice.roll() * 0.7)
        puff(L, x + u * w, y - r * 0.5, r * 1.7, r, .cloud, 0.9, 0.07)
      }
      steps(-w * 1.05, w * 1.05) { a in
        let e = 1 - abs(a / (w * 1.05)), t = 1 + 5 * e * n1((x + a) * 0.05) - (n1((x + a) * 0.13) < 0.3 ? 2 : 0)
        steps(0, t) { j in L.set(x + a, y + j - 1, .cloud, 0.55, 0, 0.05) }
      }
    }
    for (x, y, w, t) in [
      (330.0, 96.0, 80.0, 4.0), (410, 103, 60, 3), (760, 84, 110, 4), (850, 92, 60, 3), (1120, 98, 90, 4), (60, 82, 70, 3), (1510, 90, 80, 4), (700, 168, 90, 3),
      (1180, 170, 80, 3), (40, 172, 80, 3),
    ] {
      steps(-w, w) { a in
        let e = 1 - (a / w) * (a / w)
        steps(0, t * e * (0.4 + n1((x + a) * 0.06 + y))) { j in L.set(x + a, y + j, .cloud, 0.75, 0, j < 1 ? 0.9 : 0.15) }
      }
    }
    return L
  }

  /// The dark ground nearest to you: grass and seed heads. Words can stand on it.
  static func fore() -> LandLayer {
    var dice = Dice(seed: 12)
    let L = LandLayer(1400, height, wraps: true), W = 1400.0
    func dark(_ x: Double, _ y: Double) { L.set(x, y, .dark) }
    steps(0, W) { x in
      steps((392 + 8 * sin(x / W * .pi * 4) + 5 * sin(x / W * .pi * 10 + 1)).rounded(.down), H) { dark(x, $0) }
    }
    for _ in 0..<1900 {
      let x = dice.roll() * W, thick = n1(x * 0.018), l = 6 + dice.roll() * 26 * thick * thick + dice.roll() * 6, b = (dice.roll() - 0.4) * 0.9
      let ground = 396 + 8 * sin(x / W * .pi * 4)
      steps(0, l) { j in dark(x + b * j * j / l * 0.8, ground - j) }
    }
    for _ in 0..<34 {
      let x = dice.roll() * W
      if n1(x * 0.018) < 0.45 { continue }
      let l = 36 + dice.roll() * 26, b = 0.1 + dice.roll() * 0.35, ex = x + b * l, ey = 396 - l
      steps(0, l) { j in dark(x + b * j * j / l, 396 - j) }
      for j in 0..<9 {
        for a in [0.0, 1] { dark(ex + Double(j) * b * 0.6 + (j % 2 == 1 ? a : -a) * 0.9, ey + Double(j) - 5) }
      }
    }
    return L
  }
}
