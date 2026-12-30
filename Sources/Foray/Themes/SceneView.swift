import AppKit
import Metal
import QuartzCore

/// What a scene is shown for and what is happening. Everything a scene draws follows from this, so the same state
/// always gives the same picture.
struct SceneState: Equatable {
  enum Place { case firstRun, update, preview }
  var place = Place.preview
  var size = CGSize(width: 640, height: 400)  // points
  var scale: CGFloat = 2
  /// Seconds the scene has been running, and the hour of the day (0..<24).
  var time = 0.0, hour = 21.0
  /// How far the first run or the download is, 0...1. Eased already.
  var progress = 0.0
  /// How fast that is changing, per second. 0 at rest.
  var speed = 0.0
  /// Seconds since something happened (a key, a found thing, an update finished), or nil.
  var event: Double?
  /// What the person typed or found, for scenes that spell it.
  var text = ""
  /// In points from the top left, or nil when the pointer is elsewhere.
  var pointer: CGPoint?
  var dark = true
}

protocol ThemeScene: AnyObject {
  /// Draws one frame. `target` is BGRA, not sRGB-encoded by the GPU: write display colours.
  func draw(_ state: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer)
  /// False when the next frame would look the same: the view stops drawing.
  func moves(_ state: SceneState) -> Bool
}

/// Shows the current theme's scene. Draws at most 60 frames a second, and none while hidden, covered or at rest.
final class SceneView: NSView {
  static let device = MTLCreateSystemDefaultDevice()
  private static let queue = device?.makeCommandQueue()
  private static var scenes = [String: ThemeScene]()
  static func scene(_ theme: Theme) -> ThemeScene? {
    if let made = scenes[theme.id] { return made }
    guard let device, let make = theme.scene else { return nil }
    do {
      let made = try make(device)
      scenes[theme.id] = made
      return made
    } catch {
      fputs("Foray: scene \(theme.id): \(error)\n", stderr)
      return nil
    }
  }

  /// The theme's files changed: its scene is made again when next shown.
  static func forget(_ id: String) {
    scenes[id] = nil
    making.remove(id)
  }

  /// Makes a theme's scene off the main thread, because compiling its shader can take most of a second the first time.
  private static var making = Set<String>()
  private static var waiting = [String: [() -> Void]]()
  private static func prepare(_ theme: Theme, _ done: @escaping () -> Void) {
    guard let device, let make = theme.scene else { return }
    guard making.insert(theme.id).inserted else {
      waiting[theme.id]?.append(done)  // two views can want the same one. Nil here: it failed
      return
    }
    waiting[theme.id, default: []].append(done)
    DispatchQueue.global(qos: .userInitiated).async {
      let made = Result { try make(device) }
      DispatchQueue.main.async {
        switch made {
        case .success(let scene):
          if scenes[theme.id] == nil { scenes[theme.id] = scene }
          making.remove(theme.id)
          waiting.removeValue(forKey: theme.id)?.forEach { $0() }
        case .failure(let error):
          waiting[theme.id] = nil
          fputs("Foray: scene \(theme.id): \(error)\n", stderr)  // stays in `making`, so it isn't tried again
        }
      }
    }
  }

  /// Nil: the current theme, whatever it becomes.
  var fixed: Theme? { didSet { wake() } }
  private var theme: Theme { fixed ?? Theme.current }
  private var state = SceneState()
  private var goal = 0.0
  private var happened: CFTimeInterval?
  private var start = CACurrentMediaTime(), last = 0.0
  private var link: CADisplayLink?
  private let metal = CAMetalLayer()

  init(_ place: SceneState.Place, frame: NSRect = .zero) {
    super.init(frame: frame)
    state.place = place
    wantsLayer = true
    metal.device = Self.device
    metal.pixelFormat = .bgra8Unorm
    metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    metal.isOpaque = true
    metal.framebufferOnly = false
    metal.maximumDrawableCount = 2
    NotificationCenter.default.addObserver(forName: Theme.changed, object: nil, queue: .main) { [weak self] _ in self?.wake() }
    NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.wake() }
  }
  required init?(coder: NSCoder) { fatalError() }
  override func makeBackingLayer() -> CALayer { metal }
  override var isFlipped: Bool { true }

  /// Where the first run or a download is. Moves there on a spring without overshoot.
  func go(to progress: Double) { goal = min(1, max(0, progress)); wake() }
  func happen(_ text: String? = nil) {
    if let text { state.text = text }
    happened = CACurrentMediaTime()
    wake()
  }
  private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    link?.invalidate()
    link = nil
    guard let window else { return }
    link = displayLink(target: self, selector: #selector(tick))
    link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    link?.add(to: .main, forMode: .common)
    NotificationCenter.default.addObserver(self, selector: #selector(seen), name: NSWindow.didChangeOcclusionStateNotification, object: window)
    updateTrackingAreas()
    wake()
  }
  @objc private func seen() { wake() }
  override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); wake() }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); wake() }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }
  override func mouseMoved(with event: NSEvent) { state.pointer = convert(event.locationInWindow, from: nil); wake() }
  override func mouseExited(with event: NSEvent) { state.pointer = nil; wake() }

  func wake() { link?.isPaused = false }
  @objc private func tick() {
    guard let window, window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor, bounds.width > 1 else {
      link?.isPaused = true
      return
    }
    guard let scene = Self.scenes[theme.id] else {
      link?.isPaused = true
      Self.prepare(theme) { [weak self] in self?.wake() }
      return
    }
    let now = CACurrentMediaTime(), dt = min(0.05, now - last)
    last = now
    state.size = bounds.size
    state.scale = window.backingScaleFactor
    state.dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    state.hour = Self.hour()
    if still {
      (state.time, state.progress, state.speed, state.event, state.pointer) = (0, goal, 0, happened.map { _ in 60 }, nil)
    } else {
      state.time = now - start
      let step = (goal - state.progress) * (1 - exp(-6 * dt))
      (state.progress, state.speed) = (state.progress + step, step / max(dt, 0.001))
      if abs(goal - state.progress) < 0.0005 { (state.progress, state.speed) = (goal, 0) }
      state.event = happened.map { now - $0 }
    }
    let size = CGSize(width: bounds.width * state.scale, height: bounds.height * state.scale)
    if metal.drawableSize != size { metal.drawableSize = size; metal.contentsScale = state.scale }
    guard let drawable = metal.nextDrawable(), let commands = Self.queue?.makeCommandBuffer() else { return }
    scene.draw(state, into: drawable.texture, with: commands)
    commands.present(drawable)
    commands.commit()
    if still || (state.progress == goal && !scene.moves(state)) { link?.isPaused = true }
  }
  static func hour(_ date: Date = Date()) -> Double {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
    return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
  }

  /// One frame as a picture, for theme cards and checks. No window needed.
  static func picture(_ theme: Theme, _ state: SceneState, scene given: ThemeScene? = nil) -> CGImage? {
    let w = Int(state.size.width * state.scale), h = Int(state.size.height * state.scale)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead, .shaderWrite]
    d.storageMode = .shared
    guard let scene = given ?? scene(theme), let texture = device?.makeTexture(descriptor: d), let commands = queue?.makeCommandBuffer() else { return nil }
    scene.draw(state, into: texture, with: commands)
    commands.commit()
    commands.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    return CGContext(
      data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
  }
}
