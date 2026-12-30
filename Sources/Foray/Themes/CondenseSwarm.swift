import Foundation
import Metal

/// A fixed number of dots. Each follows its goal like a critically damped spring, which has an exact answer for any
/// moment: the graphics chip works out every position from where a dot last set off. The CPU only acts when the goals change.
final class CondenseSwarm {
  /// The same layout as in the shader.
  private struct Dot {
    var from = SIMD4<Float>.zero  // place, speed when it set off
    var to = SIMD4<Float>.zero    // place, size, tone it goes to
    var was = SIMD4<Float>.zero   // size, tone when it set off, when that was, how quick it is
    var more = SIMD4<Float>.zero  // amber, part of a picture, two random numbers
  }
  private var dots = [Dot](), bed = [SIMD4<Float>](), keys = [Int]()
  /// The moment the dots' own times count from, and when the last one has arrived.
  private(set) var epoch = 0.0, ends = 0.0
  private var shown = CondensePicture()
  private var made: MTLBuffer?
  var count: Int { dots.count }

  init(bed: [SIMD4<Float>], quick: ClosedRange<Double>) {
    self.bed = bed
    dots = bed.indices.map { i in
      let a = CondenseMark.hash(i, 1), b = CondenseMark.hash(i, 2), p = bed[i]
      let pace = 2 * .pi / (quick.lowerBound + (quick.upperBound - quick.lowerBound) * a)
      return Dot(from: [p.x, p.y, 0, 0], to: p, was: [p.z, p.w, -100, Float(pace)], more: [0, 0, Float(a), Float(b)])
    }
    keys = Array(repeating: -1, count: bed.count)
  }

  func buffer(_ device: MTLDevice) -> MTLBuffer? {
    if made == nil { made = device.makeBuffer(bytes: dots, length: MemoryLayout<Dot>.stride * dots.count, options: .storageModeShared) }
    return made
  }

  /// Everything after this happens at `time`.
  func begin(at time: Double) {
    let gone = Float(time - epoch)
    for i in dots.indices { dots[i].was.z = max(-100, dots[i].was.z - gone) }
    (epoch, made) = (time, nil)
  }
  /// Everyone where they belong, at once.
  func settle() {
    for i in dots.indices { dots[i].was.z = -100 }
    (ends, made) = (epoch, nil)
  }

  private func state(_ i: Int, _ t: Float) -> (at: SIMD4<Float>, look: SIMD2<Float>) {
    let d = dots[i], s = t - d.was.z, look = SIMD2(d.was.x, d.was.y), goal = SIMD2(d.to.x, d.to.y)
    guard s > 0 else { return (d.from, look) }
    let q = d.was.w, e = exp(-q * s), off = SIMD2(d.from.x, d.from.y) - goal, speed = SIMD2(d.from.z, d.from.w), c = speed + off * q
    let p = goal + (off + c * s) * e, v = (speed - c * q * s) * e, k = 1 - exp(-11 * s)
    return ([p.x, p.y, v.x, v.y], look + (SIMD2(d.to.z, d.to.w) - look) * k)
  }
  private func aim(_ i: Int, _ goal: SIMD4<Float>, amber: Bool, in picture: Bool, after wait: Float, kick: SIMD2<Float> = .zero) {
    let now = state(i, min(0, wait))
    // One in flight hardly waits: it would hang in the air.
    let wait = wait > 0 ? wait / (1 + (now.at.z * now.at.z + now.at.w * now.at.w).squareRoot() / 60) : wait
    dots[i].from = [now.at.x, now.at.y, now.at.z + kick.x, now.at.w + kick.y]
    dots[i].to = goal
    dots[i].was = [now.look.x, now.look.y, wait, dots[i].was.w]
    dots[i].more.x = amber ? 1 : 0
    dots[i].more.y = picture ? 1 : 0
    ends = max(ends, epoch + Double(wait) + 1.5)
  }
  private func home(_ i: Int, kick: Float) {
    keys[i] = -1
    let a = dots[i].more.z, b = dots[i].more.w
    aim(i, bed[i], amber: false, in: false, after: b * 0.08, kick: [(a - 0.5) * 700 * kick, -b * 320 * kick])
  }

  struct Manner {
    /// Seconds from the first column to the last, seconds of disorder, points from which dots come, how hard they start.
    var sweep: Double?, loose = 0.07, wide = 420.0, kick: Float = 1, scatter: Float = 1
    /// How long ago a dot of a download set off, by its turn.
    var progress: Double?, longest = 0.0
  }
  /// Dots already in place stay, those of the old picture form the new one, and the rest leave the bed.
  func gather(_ picture: CondensePicture, _ how: Manner = Manner()) {
    let shift = picture.continues(shown) ? picture.origin - shown.origin : 0
    shown = picture
    var goals = picture.goals
    if goals.count > dots.count { goals = Array(goals.sorted { $0.turn < $1.turn }.prefix(dots.count)) }
    var want = [Int: Int](minimumCapacity: goals.count)
    for (j, g) in goals.enumerated() { want[g.key] = j }
    var used = [Bool](repeating: false, count: goals.count), free = [Int](), idle = [Int]()
    func aim(_ i: Int, _ g: CondensePicture.Goal, after: Float, kick: SIMD2<Float> = .zero) {
      keys[i] = g.key
      self.aim(i, [g.x, g.y, g.size, g.tone], amber: g.amber, in: true, after: after, kick: kick)
    }
    for i in dots.indices {
      if keys[i] < 0 { idle.append(i); continue }
      guard let j = want[keys[i] + shift], !used[j] else { free.append(i); continue }
      used[j] = true
      if shift != 0 || dots[i].to.w != goals[j].tone || dots[i].more.x != (goals[j].amber ? 1 : 0) { aim(i, goals[j], after: 0) }
    }
    var need = goals.indices.filter { !used[$0] }.map { goals[$0] }.sorted { $0.x < $1.x }
    let least = Double(need.first?.x ?? 0), most = Double(need.last?.x ?? 0), span = max(1, most - least)
    let sweep = how.sweep ?? min(0.16, span / 3200)
    var take = free.sorted { dots[$0].more.w < dots[$1].more.w }
    while take.count > need.count { home(take.removeLast(), kick: how.scatter) }
    if take.count < need.count {
      let middle = (least + most) / 2
      let near = idle.map { (max(0, abs(Double(bed[$0].x) - middle) - span / 2) + Double(dots[$0].more.z) * how.wide, $0) }.sorted { $0.0 < $1.0 }
      take += near.prefix(need.count - take.count).map(\.1)
    }
    take = take.map { (state($0, 0).at.x, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    need = Array(need.prefix(take.count))
    for (i, g) in zip(take, need) {
      let a = dots[i].more.z, b = dots[i].more.w, k = how.kick
      let kick: SIMD2<Float> = keys[i] < 0 ? [(a - 0.5) * 520 * k, -(200 + 700 * b) * k] : [(a - 0.5) * 900 * k, -(b - 0.3) * 760 * k]
      let wait = how.progress.map { -min(how.longest, max(0, $0 - g.turn) * 2.5) } ?? (Double(g.x) - least) / span * sweep + Double(b) * how.loose
      aim(i, g, after: Float(wait), kick: kick)
    }
    made = nil
  }

  /// A key landing sends a small wave through the dots that are already there.
  func ripple(_ center: CGPoint, _ force: Float, reach: Float) {
    for i in dots.indices {
      let now = state(i, 0), d = SIMD2(now.at.x - Float(center.x), now.at.y - Float(center.y)), far = (d.x * d.x + d.y * d.y).squareRoot()
      guard far < reach, far > 1 else { continue }
      let k = (1 - far / reach) * (1 - far / reach) * force / far, waits = dots[i].was.z
      dots[i].from = [now.at.x, now.at.y, now.at.z + d.x * k, now.at.w + d.y * k]
      dots[i].was = [now.look.x, now.look.y, max(0, waits), dots[i].was.w]
    }
    ends = max(ends, epoch + 1.5)
    made = nil
  }

  // MARK: Beds

  /// A dune of dim dots with one hard edge below and one soft edge above. A picture is made of it, so it thins.
  static func dune(_ size: CGSize, cell: CGFloat, rows: Int, count: Int) -> [SIMD4<Float>] {
    typealias Mark = CondenseMark
    let nx = Int((size.width / cell).rounded(.up)), floor = Int((size.height / cell).rounded(.down)), c = Double(cell)
    var out = [(Double, SIMD4<Float>)]()
    for r in 0..<rows {
      for x in 0..<nx {
        let u = Double(x) / Double(nx), wave = 0.42 + 0.34 * sin(u * 5.1 + 0.6) * sin(u * 2.3 + 1.1) + 0.24 * sin(u * 9.7 + 2)
        let d = 1 - Double(r) / max(4, Double(rows) * wave)
        guard Mark.hash(x, r + 99) < d * 1.25 else { continue }
        let t = min(1, max(0, d)), tone = (0.1 + 0.42 * t) * (0.75 + 0.5 * Mark.hash(x >> 1, r + 7))
        out.append((Mark.hash(x * 7 + 3, r), [Float((Double(x) + 0.5) * c), Float((Double(floor - r) - 0.5) * c), Float(c * (0.3 + 0.5 * t)), Float(tone)]))
      }
    }
    var bed = out.sorted { $0.0 < $1.0 }.prefix(count).map(\.1)
    // More dots than the dune shows wait inside it, unseen.
    for i in 0..<max(0, count - bed.count) { var p = bed[i * 7 % max(1, out.count)]; p.z = 0; bed.append(p) }
    return bed
  }
  /// A bed nobody sees: the dots come out of the field itself.
  static func under(_ size: CGSize, cell: CGFloat, count: Int) -> [SIMD4<Float>] {
    (0..<count).map { i in
      let x = (CondenseMark.hash(i, 5) * size.width / cell).rounded(.down) + 0.5, y = (size.height * (0.8 + 0.19 * CondenseMark.hash(i, 6)) / cell).rounded(.down) + 0.5
      return [Float(x * cell), Float(y * cell), 0, 0.5]
    }
  }
}
