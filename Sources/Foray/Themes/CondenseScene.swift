import AppKit
import Metal

/// A bed of dots, and the swarm that leaves it to form what you typed, or the F. In a preview the bed is the whole
/// field of light; in the first run and during an update it is a low dune.
final class CondenseScene: ThemeScene {
  /// The version an update replaces.
  static var running = Updater.current
  private let device: MTLDevice
  private let field, screen, swarm: MTLRenderPipelineState
  /// Several views share this scene, so each place and size has its own dots.
  private struct Key: Hashable { var place: SceneState.Place, width, height, scale: Double }
  private var stages = [Key: Stage](), recent = [Key]()

  init(_ device: MTLDevice) throws {
    self.device = device
    let library = try device.makeLibrary(source: Self.shader, options: nil)
    func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat, blend: Bool) throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: vertex)
      d.fragmentFunction = library.makeFunction(name: fragment)
      let color = d.colorAttachments[0]!
      color.pixelFormat = format
      color.isBlendingEnabled = blend
      color.sourceRGBBlendFactor = .one
      color.destinationRGBBlendFactor = .oneMinusSourceAlpha
      color.sourceAlphaBlendFactor = .one
      color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      return try device.makeRenderPipelineState(descriptor: d)
    }
    field = try pipeline("full", "field", .rgba8Unorm, blend: false)
    screen = try pipeline("full", "screen", .bgra8Unorm, blend: true)
    swarm = try pipeline("dot", "dotInk", .bgra8Unorm, blend: true)
    // Finding the fonts takes longer than a frame, so not while someone types.
    _ = CondensePicture.word("a가", CGSize(width: 80, height: 80), cell: 4, height: 40, baseline: 0.5)
  }

  private func key(_ s: SceneState) -> Key { Key(place: s.place, width: s.size.width, height: s.size.height, scale: s.scale) }
  private func stage(_ s: SceneState) -> Stage {
    let key = key(s)
    recent.removeAll { $0 == key }
    recent.append(key)
    if recent.count > 6 { stages[recent.removeFirst()] = nil }
    // A clock that went back is another view, or motion turned off: start over.
    if let known = stages[key], s.time >= known.last { return known }
    let new = Stage(s)
    stages[key] = new
    return new
  }
  func moves(_ s: SceneState) -> Bool { s.time > 0 && stages[key(s)]?.busy == true }

  func draw(_ s: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
    let stage = stage(s)
    stage.follow(s)
    var u = stage.uniforms(s)
    if stage.live, let cells = stage.cells(device) {
      let pass = MTLRenderPassDescriptor()
      pass.colorAttachments[0].texture = cells
      pass.colorAttachments[0].loadAction = .dontCare
      pass.colorAttachments[0].storeAction = .store
      if let e = commands.makeRenderCommandEncoder(descriptor: pass) {
        e.setRenderPipelineState(field)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
      }
    }
    let pass = MTLRenderPassDescriptor(), ground = s.dark ? (stage.live ? 0x050817 : 0x04060f) : 0xdfe7f7
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(ground >> 16) / 255, green: Double(ground >> 8 & 255) / 255, blue: Double(ground & 255) / 255, alpha: 1)
    pass.colorAttachments[0].storeAction = .store
    guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
    if stage.live, let cells = stage.cells(device) {
      e.setRenderPipelineState(screen)
      e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
      e.setFragmentTexture(cells, index: 0)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
    if let dots = stage.swarm.buffer(device) {
      e.setRenderPipelineState(swarm)
      e.setVertexBuffer(dots, offset: 0, index: 0)
      e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
      e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
      e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: stage.swarm.count)
    }
    e.endEncoding()
  }

  struct Uniforms {
    var view = SIMD4<Float>.zero     // width, height in points, pixels a point, cell
    var time = SIMD4<Float>.zero     // the swarm's, the field's, dark, zoom of the field
    var pointer = SIMD4<Float>.zero  // place, strength, reach
    var clear = SIMD4<Float>.zero    // where the field makes room
    var push = SIMD4<Float>.zero     // how far dots give way, least size in the air
  }

  /// One view's dots.
  private final class Stage {
    let place: SceneState.Place, size: CGSize, cell: CGFloat, swarm: CondenseSwarm
    /// Whether the whole field shows.
    let live: Bool
    private(set) var last = -1.0, busy = false
    private var text: String?, letters = -1, step = -1.0, happened = -Double.infinity
    private var clear = CGRect.zero, texture: MTLTexture?
    private var pointer = CGPoint.zero, seen: CGPoint?, strength = 0.0, idle = 0.0
    /// The field streams while something happens and comes to rest after it. Starts where it looks good.
    private var flow = 33.0
    private var old = CondensePicture(), new = CondensePicture()

    init(_ s: SceneState) {
      (place, size, live) = (s.place, s.size, s.place == .preview)
      // Small pictures get a finer lattice, on whole pixels, so words still have enough dots.
      let fine = min(4, max(2, min(size.height / 52, size.width / 110)))
      cell = (fine * s.scale).rounded() / s.scale
      let count = min(9000, max(1200, Int(size.width * size.height / cell / cell * 0.33)))
      swarm = live
        ? CondenseSwarm(bed: CondenseSwarm.under(size, cell: cell, count: count), quick: 0.42...0.85)
        : CondenseSwarm(bed: CondenseSwarm.dune(size, cell: cell, rows: max(4, Int((size.height / 20 * 4 / cell).rounded())), count: count), quick: 0.38...0.62)
    }

    func cells(_ device: MTLDevice) -> MTLTexture? {
      if let texture { return texture }
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: Int((size.width / cell).rounded(.up)), height: Int((size.height / cell).rounded(.up)), mipmapped: false)
      d.usage = [.renderTarget, .shaderRead]
      d.storageMode = .private
      texture = device.makeTexture(descriptor: d)
      return texture
    }

    /// Takes in what changed since the last frame.
    func follow(_ s: SceneState) {
      let fresh = last < 0, dt = min(0.034, max(0, s.time - max(0, last)))
      let event = s.event.map { s.time - $0 } ?? -.infinity, started = event > happened + 0.004
      let line = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
      // Something new began when the event says so; without one, with the view itself.
      let since = max(s.time - 10, started ? event : fresh ? 0 : s.time)
      if place == .update { download(s, line, fresh: fresh, started: started, since: since) }
      else {
        let joined = place == .firstRun && line.isEmpty ? Int(s.progress * 4 + 0.01) : 0
        if line != text || joined != letters {
          swarm.begin(at: since)
          let picture = line.isEmpty
            ? CondensePicture.mark(size, cell: cell, height: size.height * (live ? 0.52 : 0.587), center: live ? 0.44 : 0.453, letters: joined)
            : .word(line, size, cell: cell, height: size.height * 0.35, baseline: live ? 0.53 : 0.5, width: live ? 0.82 : 0.89)
          let typed = !fresh && !line.isEmpty
          swarm.gather(picture, typed ? .init(sweep: 0.05, loose: 0.05) : .init(sweep: 0.22, loose: live ? 0.2 : 0.07))
          let box = picture.bounds
          if typed { swarm.ripple(CGPoint(x: box.maxX, y: box.midY), 120, reach: 170) }
          clear = box.insetBy(dx: -8, dy: -4)
          (text, letters) = (line, joined)
        } else if started {
          swarm.begin(at: since)
          swarm.ripple(CGPoint(x: size.width / 2, y: size.height * 0.4), 500, reach: 300)
        }
      }
      if started { happened = event }
      if s.time == 0 { swarm.settle() }

      // The pointer, a little behind the real one. It stops counting half a second after it stops.
      let moved = s.pointer != seen
      if let p = s.pointer {
        if seen == nil { pointer = p }
        idle = moved ? 0 : idle + dt
        let k = 1 - exp(-dt * 18)
        pointer = CGPoint(x: pointer.x + (p.x - pointer.x) * k, y: pointer.y + (p.y - pointer.y) * k)
      }
      seen = s.pointer
      let goal = s.pointer != nil && idle < 0.5 ? 1.0 : 0
      strength = s.time == 0 ? 0 : fresh ? goal : strength + (goal - strength) * (1 - exp(-dt * 7))
      if goal == 0, strength < 0.004 { strength = 0 }

      let after = s.time - swarm.ends, pace = s.pointer != nil ? 1 : after < 0 ? 1 : exp(-after * 1.6)
      if live, !fresh, pace > 0.02 { flow += dt * pace }
      busy = after < 0 || strength > 0 || (live && pace > 0.02)
      last = s.time
    }

    /// The old version scatters at once, and the new one gathers dot by dot as the file arrives.
    private func download(_ s: SceneState, _ line: String, fresh: Bool, started: Bool, since: Double) {
      let steps = 48.0, now = s.progress >= 1 ? 1 : (s.progress * steps).rounded(.down) / steps, changed = line != text
      if changed {
        old = version(CondenseScene.running)
        new = line.isEmpty ? .mark(size, cell: cell, height: size.height * 0.55, center: 0.42) : version(line, hot: Self.difference(CondenseScene.running, line))
        text = line
      }
      guard changed || now != step else {
        if started { swarm.begin(at: since); swarm.ripple(CGPoint(x: size.width / 2, y: size.height * 0.4), 500, reach: 300) }
        return
      }
      var show = new
      show.goals = new.goals.filter { $0.turn < now }
      let there = Set(show.goals.map(\.key))
      show.goals += old.goals.filter { $0.turn >= now / 0.12 && !there.contains($0.key) }
      (show.line, step) = ("", now)
      swarm.begin(at: changed ? since : s.time)
      // Dots that set off between two frames, or before the first, are already on their way.
      swarm.gather(show, .init(loose: 0.12, wide: 300, scatter: 1.9, progress: now, longest: fresh ? 9 : changed ? 0 : s.time - last))
      if fresh, now == 0 { swarm.settle() }
    }
    private func version(_ line: String, hot: Range<Int>? = nil) -> CondensePicture {
      .word(line, size, cell: cell, height: size.height * 0.5, baseline: 0.6, hot: hot)
    }
    /// The first number that is not the same in both versions.
    private static func difference(_ old: String, _ new: String) -> Range<Int>? {
      let a = old.split(separator: "."), b = new.split(separator: ".")
      guard a.count == b.count, let i = b.indices.first(where: { a[$0] != b[$0] }), b.allSatisfy({ Int($0) != nil }) else { return nil }
      let start = b[..<i].reduce(0) { $0 + $1.count + 1 }
      return start..<(start + b[i].count)
    }

    func uniforms(_ s: SceneState) -> Uniforms {
      Uniforms(
        view: [Float(size.width), Float(size.height), Float(s.scale), Float(cell)],
        time: [Float(min(1000, s.time - swarm.epoch)), Float(flow), s.dark ? 1 : 0, Float(min(1.6, max(1, 560 / size.height)))],
        pointer: [Float(pointer.x), Float(pointer.y), Float(strength), live ? 90 : 64],
        clear: [Float(clear.minX), Float(clear.minY), Float(clear.maxX), Float(clear.maxY)],
        push: [live ? 18 : 15, live ? Float(cell) * 0.68 : 0, 0, 0])
    }
  }
}
