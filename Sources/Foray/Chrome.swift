import AppKit
import Catalog

// Clip the material at the outer layer. The content's fill alone cannot
// clip the glass compositor's rectangular edge against a bright desktop.
enum Finish { case frost, gloss, glass }

private final class GlassContent: NSView {
  var finish = Finish.frost { didSet { needsDisplay = true; if finish != .gloss { layerContentsRedrawPolicy = .onSetNeedsDisplay } else { layerContentsRedrawPolicy = .duringViewResize } } }
  private var rounded: Bool { finish == .gloss }

  // A theme's ground is one colour and one picture of its rim, both kept by the graphics chip. The launcher changes
  // height as you type; then only two layers move, and nothing is drawn again.
  private let upper = CALayer(), top = CALayer(), bottom = CALayer(), strip = Still(), rim = Still()
  private static let foot: CGFloat = 40, full = NSSize(width: 750, height: 474)
  private var drawn = ""
  private static var lights = [Bool: CGImage]()
  private var themed: Theme.Look? {
    rounded ? nil : Theme.current.look(effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
  }
  override var wantsUpdateLayer: Bool { finish != .gloss }
  override func updateLayer() {
    strip.isHidden = themed != nil || finish == .glass
    if finish != .glass { rim.isHidden = true }
    if themed == nil, finish == .frost, let layer {
      (upper.isHidden, bottom.isHidden, layer.contents) = (true, true, nil)
      let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, workspace = NSWorkspace.shared
      let opaque = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
      layer.backgroundColor = CGColor(gray: dark ? (opaque ? 0.11 : 0) : 0.98, alpha: opaque ? 1 : (dark ? 0.15 : 0.83))
      if strip.superlayer == nil { layer.insertSublayer(strip, at: 0) }
      strip.frame = CGRect(x: 0, y: 0, width: Self.full.width, height: Self.foot)
      strip.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
      return
    }
    if finish == .glass, let layer {
      // The glass is the system's. This only keeps words readable over a busy window.
      (upper.isHidden, bottom.isHidden, layer.contents) = (true, true, nil)
      let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      layer.backgroundColor = CGColor(gray: dark ? 0 : 1, alpha: dark ? 0.32 : 0.52)
      if rim.superlayer == nil {
        layer.addSublayer(rim)
        rim.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        // Its two ends are kept and the middle is stretched, so one picture fits the bare field and any list
        rim.contentsCenter = CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001)
      }
      rim.isHidden = false
      rim.frame = layer.bounds
      rim.contentsScale = 2
      rim.contents = Self.lights[dark] ?? { let made = Self.light(dark); Self.lights[dark] = made; return made }()
      return
    }
    guard let layer, let look = themed else { return }
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, workspace = NSWorkspace.shared
    let opaque = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    layer.contents = nil
    layer.backgroundColor = look.tint.withAlphaComponent(opaque ? 1 : look.tint.alphaComponent).cgColor
    // A rim may follow the hour (Last Light), so it is drawn again when a quarter of an hour has passed.
    let key = "\(Theme.current.id) \(dark) \(Int(SceneView.hour() * 4))"
    if drawn != key {
      drawn = key
      let picture = Self.rim(dark), foot = Self.foot / Self.full.height
      for (part, rect) in [(top, CGRect(x: 0, y: foot, width: 1, height: 1 - foot)), (bottom, CGRect(x: 0, y: 0, width: 1, height: foot))] {
        part.contents = picture
        part.contentsRect = rect
      }
    }
    if upper.superlayer == nil {
      upper.masksToBounds = true
      upper.addSublayer(top)
      layer.insertSublayer(upper, at: 0)
      layer.insertSublayer(bottom, at: 0)
    }
    (upper.isHidden, bottom.isHidden) = (false, false)
    placeRim()
  }
  private func placeRim() {
    let foot = Self.foot, full = Self.full.height - foot
    upper.frame = CGRect(x: 0, y: foot, width: bounds.width, height: max(0, bounds.height - foot))
    top.frame = CGRect(x: 0, y: upper.bounds.height - full, width: bounds.width, height: full)
    bottom.frame = CGRect(x: 0, y: 0, width: bounds.width, height: foot)
  }
  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    guard upper.superlayer != nil else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    placeRim()
    CATransaction.commit()
  }
  /// Clear's edge: a bright line where the glass faces the light, at the upper left and again at the lower right, and a
  /// glow that fades inwards. Worked out for every pixel from how far it is from the edge and which way the edge faces.
  private static func light(_ dark: Bool) -> CGImage? {
    let w = Int(full.width) * 2, h = 112, r = 56.0
    var px = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h {
      for x in 0..<w {
        let X = Double(x) + 0.5, Y = Double(y) + 0.5  // from the top left
        let cx = min(max(X, r), Double(w) - r), dx = X - cx, dy = Y - r, away = max((dx * dx + dy * dy).squareRoot(), 0.001)
        let deep = r - away  // pixels inside the edge
        guard deep > -1, deep < 26 else { continue }
        let nx = dx / away, ny = dy / away, along = X / Double(w)
        let facing = pow(abs(nx * 0.42 + ny * 0.91), 2.0)
        let side = 1 - 0.55 * abs(ny) * (ny < 0 ? along : 1 - along)  // brighter to the left above, to the right below
        let line = min(1, max(0, deep + 0.5)) * min(1, max(0, 2.5 - deep))
        let glow = min(1, max(0, deep + 0.5)) * exp(-max(0, deep) / 5.5)
        let a = min(1, line * (0.20 + 0.46 * facing) * side * (dark ? 1 : 1.45) + glow * (0.05 + 0.09 * facing) * side * (dark ? 1 : 1.6))
        let v = UInt8(a * 255 + 0.5), i = (y * w + x) * 4
        (px[i], px[i + 1], px[i + 2], px[i + 3]) = (v, v, v, v)
      }
    }
    return CGContext(
      data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
  }
  private static func rim(_ dark: Bool) -> CGImage? {
    guard let edge = Theme.current.edge,
      let context = CGContext(
        data: nil, width: Int(full.width) * 2, height: Int(full.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    context.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    edge(NSRect(origin: .zero, size: full), dark)
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
  }
  override func draw(_ dirtyRect: NSRect) {
    (upper.isHidden, bottom.isHidden, strip.isHidden, rim.isHidden) = (true, true, true, true)
    let outer = NSBezierPath(roundedRect: bounds, xRadius: 28, yRadius: 28)
    func ring(_ width: CGFloat, _ alphas: [CGFloat], angle: CGFloat) {
      let path = NSBezierPath()
      path.append(outer)
      path.append(
        NSBezierPath(
          roundedRect: bounds.insetBy(dx: width, dy: width),
          xRadius: 28 - width, yRadius: 28 - width))
      path.windingRule = .evenOdd
      NSGradient(colors: alphas.map { NSColor(white: 1, alpha: $0) })?.draw(in: path, angle: angle)
    }
    ring(4.5, [0.23, 0.035, 0.01, 0.16], angle: -65)
    ring(1.25, [0.72, 0.13, 0.04, 0.38], angle: -65)
    NSGradient(
      colorsAndLocations: (.white.withAlphaComponent(0.22), 0),
      (.white.withAlphaComponent(0.045), 0.045), (.clear, 0.18), (.clear, 0.89),
      (.white.withAlphaComponent(0.085), 1))?.draw(in: outer, angle: -90)
  }
}

// Animate only the color behind a row. The icon, type, and hit region never move.
final class SelectionLens: NSView {
  private let fill = CAGradientLayer()

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: 734, height: 38))
    wantsLayer = true
    fill.frame = bounds.insetBy(dx: 1, dy: 0.5)
    fill.cornerRadius = 18.5
    fill.locations = [0, 0.12, 0.56, 0.9, 1]
    fill.borderWidth = 0.8
    fill.borderColor = CGColor(gray: 1, alpha: 0.36)
    layer?.addSublayer(fill)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    if dress() { return }
    let accent = NSColor.controlAccentColor
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    fill.colors = [0.40, 0.06, 0, 0.15, 0.63].map { amount in
      (accent.blended(withFraction: amount, of: .white) ?? accent)
        .withAlphaComponent(0.48).cgColor
    }
    CATransaction.commit()
  }
  /// The theme's own selection. False: Classic, drawn in the accent colour as above.
  @discardableResult func dress() -> Bool {
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, theme = Theme.current
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    guard let look = theme.look(dark) else {
      (fill.startPoint, fill.endPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
      fill.cornerRadius = 18.5
      fill.locations = [0, 0.12, 0.56, 0.9, 1]
      fill.borderWidth = 0.8
      fill.borderColor = CGColor(gray: 1, alpha: 0.36)
      fill.shadowOpacity = 0
      return false
    }
    let down = look.selectionStops != nil
    // Layers of an unflipped view count y from the bottom.
    (fill.startPoint, fill.endPoint) = down ? (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)) : (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
    fill.locations = look.selectionStops
    fill.colors = (look.selection.count > 1 ? look.selection : look.selection + look.selection).map(\.cgColor)
    fill.cornerRadius = theme.selectionRadius
    fill.borderWidth = 0.8
    fill.borderColor = look.selectionEdge.cgColor
    fill.shadowOpacity = look.selectionGlow == nil ? 0 : 1
    if let glow = look.selectionGlow {
      fill.shadowColor = glow.cgColor
      (fill.shadowOffset, fill.shadowRadius) = (CGSize(width: 0, height: -6), 7)
      let under = fill.bounds.insetBy(dx: 8, dy: 8), r = under.height / 2
      fill.shadowPath = CGPath(roundedRect: under, cornerWidth: r, cornerHeight: r, transform: nil)
    }
    return true
  }
  func place(_ rect: NSRect, bounce: Bool) {
    let changed = frame.origin != rect.origin
    frame = rect
    if !bounce { fill.removeAllAnimations() }
    guard changed, bounce, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      return
    }
    for (axis, start) in [("x", 0.977), ("y", 1.13)] {
      let spring = CASpringAnimation(keyPath: "transform.scale." + axis)
      spring.mass = 1
      spring.stiffness = 780
      spring.damping = 31
      spring.fromValue = start
      spring.toValue = 1
      spring.duration = spring.settlingDuration
      fill.add(spring, forKey: axis)
    }
  }
}

// Swap only the material. Keep the field editor and results attached while
// appearance settings change, and never stack two active backdrop effects.
final class LauncherSurface: NSView {
  fileprivate let content = GlassContent()
  private(set) var backdrop: NSView?
  private(set) var finish = Finish.frost
  var glossy: Bool { finish == .gloss }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    content.frame = bounds
    content.autoresizingMask = [.width, .height]
    content.wantsLayer = true
    addSubview(content)
  }
  required init?(coder: NSCoder) { fatalError() }

  func configure(_ finish: Finish, scrim: Int) {
    let glossy = finish == .gloss, radius: CGFloat = glossy ? 28 : Theme.current.radius
    if backdrop == nil || self.finish != finish || layer?.cornerRadius != radius {
      backdrop?.removeFromSuperview()
      let material: NSView
      if finish != .frost {
        let glass = NSGlassEffectView(frame: bounds)
        glass.style = finish == .gloss ? .clear : .regular
        glass.cornerRadius = radius
        material = glass
      } else {
        let frost = NSVisualEffectView(frame: bounds)
        frost.blendingMode = .behindWindow
        frost.material = .sidebar
        frost.state = .active
        material = frost
      }
      material.autoresizingMask = [.width, .height]
      material.wantsLayer = true
      addSubview(material, positioned: .below, relativeTo: content)
      backdrop = material
      self.finish = finish
      for view in [self, material, content] {
        view.layer?.cornerCurve = .continuous
        view.layer?.cornerRadius = radius
        view.layer?.masksToBounds = true
      }
    }
    if finish == .gloss { content.layer?.backgroundColor = CGColor(gray: 0, alpha: glossy ? CGFloat(scrim) / 100 : 0) }
    content.finish = finish
    content.needsDisplay = true
  }
}

func applyFinish(_ panel: NSPanel, glossy: Bool, scrim: Int = 75) {
  guard let root = panel.contentView as? LauncherSurface else { return }
  let workspace = NSWorkspace.shared
  let clear = !workspace.accessibilityDisplayShouldReduceTransparency && !workspace.accessibilityDisplayShouldIncreaseContrast
  let finish: Finish = !clear || Theme.current.dark != nil ? .frost : Theme.current.glass ? .glass : glossy ? .gloss : .frost
  panel.appearance = finish == .gloss ? NSAppearance(named: .darkAqua) : nil
  root.configure(finish, scrim: scrim)
}

func surface(_ panel: NSPanel, glossy: Bool) -> NSView {
  let frame = panel.contentView!.bounds
  let root = LauncherSurface(frame: frame)
  panel.contentView = root
  applyFinish(panel, glossy: glossy)
  return root.content
}

let resultDetailColor = Ink.detail

final class ActionButton: NSButton {
  override func draw(_ dirtyRect: NSRect) {
    let color = isEnabled ? resultDetailColor : NSColor.disabledControlTextColor
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color,
    ]
    let title = "Actions" as NSString
    title.draw(
      at: NSPoint(x: 1, y: bounds.midY - title.size(withAttributes: attributes).height / 2),
      withAttributes: attributes)
    for (index, text) in ["⌘", "K"].enumerated() {
      let key = NSRect(x: 56 + 25 * index, y: 5, width: 23, height: 20)
      (isHighlighted ? Ink.detail.withAlphaComponent(0.25) : Ink.key).setFill()
      NSBezierPath(roundedRect: key, xRadius: 5, yRadius: 5).fill()
      let size = (text as NSString).size(withAttributes: attributes)
      (text as NSString).draw(
        at: NSPoint(x: key.midX - size.width / 2, y: key.midY - size.height / 2),
        withAttributes: attributes)
    }
  }
}

func caption(_ frame: NSRect, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
  let label = NSTextField(labelWithString: "")
  label.frame = frame
  label.font = .systemFont(ofSize: size, weight: weight)
  label.lineBreakMode = .byTruncatingMiddle
  label.textColor = Ink.text
  return label
}

final class Hairline: NSView {
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { layer?.backgroundColor = Ink.hair.cgColor }
}
func separator(_ view: NSView, at y: CGFloat) {
  view.addSubview(Hairline(frame: NSRect(x: 0, y: y, width: view.bounds.width, height: 1)))
}

/// Words and icons drawn once and kept, so a key press only changes which picture a layer shows. Drawn by the same
/// label cells as before, so they look the same to the pixel.
enum Pictures {
  /// What a picture depends on besides its text.
  struct Place { var scale: CGFloat = 2, look = "", appearance = NSAppearance.currentDrawing() }
  final class Kept { let image: CGImage, size: CGSize; init(_ i: CGImage, _ s: CGSize) { (image, size) = (i, s) } }
  private static let words: NSCache<NSString, Kept> = { let c = NSCache<NSString, Kept>(); c.totalCostLimit = 5 << 20; return c }()
  private static let icons: NSCache<NSImage, NSMutableDictionary> = { let c = NSCache<NSImage, NSMutableDictionary>(); c.countLimit = 60; return c }()
  private static let cell: NSTextFieldCell = {
    let c = NSTextFieldCell(textCell: "")
    (c.lineBreakMode, c.isBordered, c.drawsBackground) = (.byTruncatingMiddle, false, false)
    return c
  }()
  private static let stand = NSView()
  /// The theme changed: its colours are in the pictures.
  static func forget() { words.removeAllObjects(); icons.removeAllObjects() }

  /// `key` names everything the text's look depends on that `place` doesn't. `text` is made only if it is needed.
  static func words(_ key: String, _ place: Place, most: CGFloat, height: CGFloat, right: Bool = false, styled: Bool = false, _ text: () -> NSAttributedString) -> Kept? {
    let key = "\(key)\u{1}\(place.scale)\(place.look)" as NSString
    if let hit = words.object(forKey: key) { return hit }
    var made: Kept?
    place.appearance.performAsCurrentDrawingAppearance {
      let words = NSMutableAttributedString(attributedString: text()), style = NSMutableParagraphStyle()
      (style.alignment, style.lineBreakMode) = (right ? .right : .left, .byTruncatingMiddle)
      if !styled { words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length)) }
      cell.attributedStringValue = words
      cell.alignment = right ? .right : .left
      let size = CGSize(width: min(most, ceil(cell.cellSize.width) + 1), height: height)
      made = draw(size, place.scale, flipped: true) { cell.drawInterior(withFrame: $0, in: stand) }
    }
    if let made { words.setObject(made, forKey: key, cost: made.image.bytesPerRow * made.image.height) }
    return made
  }
  static func icon(_ image: NSImage, _ place: Place) -> CGImage? {
    let kept = icons.object(forKey: image) ?? NSMutableDictionary(), key = "\(place.scale)\(place.look)"
    if let hit = kept[key] { return (hit as! CGImage) }
    var made: Kept?
    place.appearance.performAsCurrentDrawingAppearance {
      made = draw(CGSize(width: 22, height: 22), place.scale, flipped: false) { box in
        let k = min(1, 22 / max(image.size.width, image.size.height, 1)), size = CGSize(width: image.size.width * k, height: image.size.height * k)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1)
      }
    }
    kept[key] = made?.image
    icons.setObject(kept, forKey: image)
    return made?.image
  }
  private static func draw(_ size: CGSize, _ scale: CGFloat, flipped: Bool, _ body: (NSRect) -> Void) -> Kept? {
    guard size.width >= 1, size.height >= 1,
      let c = CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    c.scaleBy(x: scale, y: scale)
    if flipped { c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: flipped)
    body(NSRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return c.makeImage().map { Kept($0, size) }
  }
}

/// A layer that changes at once.
final class Still: CALayer {
  override func action(forKey event: String) -> CAAction? { nil }
}

// A small fixed set of rows shows one line each: three pictures and a rounded ground, all layers of the row itself.
// Nothing is laid out or drawn for a word that was seen before.
final class ResultRow: NSButton, NSViewToolTipOwner {
  private let ground = Still(), iconLayer = Still(), nameLayer = Still(), infoLayer = Still()
  private var icon: NSImage? { didSet { if icon !== oldValue { dressIcon() } } }
  private static let nameFont = NSFont.systemFont(ofSize: 13.5, weight: .medium), infoFont = NSFont.systemFont(ofSize: 13)
  private var name = "", detail = ""
  private var stale = true
  private var shown: Command?
  private var shownHint: String?
  private var shownIcon: String?
  private var showingFiles = false
  private static var pending = [String: [(NSImage) -> Void]]()
  var usesLens = false { didSet { if usesLens != oldValue { needsDisplay = true } } }
  /// Called when the pointer actually moves over this row (not when rows re-render under it).
  var hovered: ((Int) -> Void)?
  private var chosen: Bool?
  private static let cache = NSCache<NSString, NSImage>()
  private static let worker = DispatchQueue(label: "Foray.icons", qos: .userInitiated)

  init(index: Int) {
    super.init(frame: NSRect(x: 8, y: 344 - index * 38, width: 734, height: 38))
    title = ""
    isBordered = false
    tag = index
    focusRingType = .none
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    ground.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
    iconLayer.frame = NSRect(x: 7, y: 8, width: 22, height: 22)
    for part in [ground, iconLayer, nameLayer, infoLayer] { layer?.addSublayer(part) }
    addToolTip(bounds, owner: self, userData: nil)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
  }
  required init?(coder: NSCoder) { fatalError() }
  func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    "⌘\(self.tag + 1)  " + name
  }
  override func mouseMoved(with event: NSEvent) {
    if !isHidden { hovered?(tag) }
  }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

  /// What VoiceOver says for this row. The words are pictures, so nothing else says them.
  var spoken: String { [name, shownHint, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
  override func accessibilityLabel() -> String? { spoken }

  // MARK: Looks

  private var place = Pictures.Place()
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
  override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }
  override var wantsUpdateLayer: Bool { true }
  /// The theme, light and dark, the display or the pressed state changed. Not called for a key press.
  override func updateLayer() {
    let appearance = effectiveAppearance
    place = Pictures.Place(scale: window?.backingScaleFactor ?? 2, look: appearance.name.rawValue, appearance: appearance)
    for part in [ground, iconLayer, nameLayer, infoLayer] { part.contentsScale = place.scale }
    dressIcon()
    stale = true
    dress()
  }
  private func dressIcon() {
    guard !place.look.isEmpty else { return }  // not shown yet
    iconLayer.contents = icon.flatMap { Pictures.icon($0, place) }
  }
  private func dress() {
    guard !place.look.isEmpty else { return }
    let marked = (chosen == true && !usesLens) || isHighlighted
    ground.isHidden = !marked
    if marked {
      place.appearance.performAsCurrentDrawingAppearance {
        ground.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.16 : 0.105).cgColor
        ground.borderColor = NSColor.labelColor.cgColor
      }
      ground.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0
      ground.cornerRadius = usesLens ? 19 : Theme.current.selectionRadius
    }
    guard stale else { return }
    stale = false
    let on = chosen == true, hint = shownHint
    let words = Pictures.words("n\(on)\(name)\u{1}\(hint ?? "")", place, most: 442, height: 18) { hinted(name, hint, on) }
    if nameLayer.contents as! CGImage? !== words?.image {
      nameLayer.contents = words?.image
      nameLayer.frame = CGRect(origin: CGPoint(x: 38, y: 10), size: words?.size ?? .zero)
    }
    let side = Pictures.words("i\(on)\(detail)", place, most: 241, height: 18, right: true) {
      Self.line(detail, Self.infoFont, on ? Ink.selectedDetail : resultDetailColor)
    }
    if infoLayer.contents as! CGImage? !== side?.image {
      infoLayer.contents = side?.image
      infoLayer.frame = CGRect(origin: CGPoint(x: 726 - (side?.size.width ?? 0), y: 10), size: side?.size ?? .zero)
    }
  }
  private static func line(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
    NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
  }
  /// Drawn beforehand (scripts/theme-icons), because some icons take half a second to draw.
  private static func themeIcon(_ id: String) -> NSImage? {
    if let hit = cache.object(forKey: "theme:\(id)" as NSString) { return hit }
    if let own = Theme.custom.first(where: { $0.id == id }) {  // not kept: its files may change
      return own.icon.map { icon in NSImage(size: NSSize(width: 22, height: 22), flipped: false) { icon($0); return true } }
    }
    guard let image = Theme.resource("ThemeIcons/\(id).png").flatMap(NSImage.init(contentsOf:)) else { return nil }
    image.size = NSSize(width: 22, height: 22)
    cache.setObject(image, forKey: "theme:\(id)" as NSString)
    return image
  }
  func select(_ on: Bool) {
    if chosen != on { (chosen, stale) = (on, true) }
    if stale { dress() }
  }
  /// The name, and after it the other name that was typed.
  private func hinted(_ name: String, _ hint: String?, _ on: Bool) -> NSAttributedString {
    let text = NSMutableAttributedString(attributedString: Self.line(name, Self.nameFont, on ? Ink.selectedText : Ink.text))
    if let hint { text.append(Self.line("  " + hint, Self.infoFont, on ? Ink.selectedDetail : resultDetailColor)) }
    return text
  }
  func show(_ item: Command, fileScope: Bool, query: String = "", iconApp: String? = nil) {
    let iconApp = iconApp.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    let sameTarget = shown?.target == item.target && shownIcon == iconApp
    let hint = fileScope ? nil : item.matchedAlias(for: query)
    if sameTarget && showingFiles == fileScope && shown?.name == item.name && shown?.key == item.key
      && shownHint == hint
    {
      return
    }
    shown = item
    shownIcon = iconApp
    shownHint = hint
    showingFiles = fileScope
    (name, stale) = (item.name, true)
    let web = item.target.hasPrefix("https://")
    let app = !web && item.target.hasSuffix(".app")
    let ext = (item.target as NSString).pathExtension.lowercased()
    if item.target.hasPrefix(copyTargetPrefix) {
      detail = item.name.hasPrefix("= ") ? "Calculator" : "Emoji"
    } else if item.target.hasPrefix(timerTargetPrefix) {
      detail = "Timer"
    } else if item.target.hasPrefix(veilTargetPrefix) {
      detail = "Veil"
    } else if item.target.hasPrefix(processTargetPrefix) {
      detail = Processes.shared.detail(item.target) ?? ""
    } else if item.target.hasPrefix(SpotifySearch.target) {
      detail = SpotifySearch.shared.detail(item.target) ?? "Spotify"
    } else if item.target.hasPrefix(actionTargetPrefix) {
      detail =
        item.target.contains("spotify") ? "Spotify" : item.target.contains("media") ? "Media"
        : item.target.contains(":window:") ? "Window" : "Command"
    } else if item.target.hasPrefix(themeTargetPrefix) {
      detail = Theme.chosen.id == String(item.target.dropFirst(themeTargetPrefix.count)) ? "In use" : "Theme"
    } else if item.target.hasPrefix(urlTargetPrefix) {
      detail = "Website"
    } else if item.target.hasPrefix(searchTargetPrefix) {
      detail = "Web Search"
    } else if let label = WindowIndex.shared.label(for: item.target) {
      detail = label
    } else if item.target.hasPrefix(agentTargetPrefix) {
      detail = "Agent"
    } else if !fileScope && isProject(item) {
      detail = "Project"
    } else if item.target.hasPrefix(settingsPanePrefix) {
      detail = "System Settings"
    } else if item.target == settingsTarget {
      detail = "⌘,"
    } else if let key = item.key {
      detail = key
    } else if web {
      detail = item.template ? "Search" : "Quicklink"
    } else if app {
      detail = "Application"
    } else if fileScope {
      detail = (item.target as NSString).abbreviatingWithTildeInPath
    } else {
      detail = ext.isEmpty ? "Folder" : "File"
    }
    guard !sameTarget else { return }
    if item.target.hasPrefix(themeTargetPrefix), let picture = Self.themeIcon(String(item.target.dropFirst(themeTargetPrefix.count))) {
      icon = picture
      return
    }
    if !app && iconApp == nil {
      icon = Badge.image(for: item, ext: ext)
      return
    }
    let path = iconApp ?? (item.target as NSString).expandingTildeInPath
    if let image = Self.cache.object(forKey: path as NSString) {
      icon = image
      return
    }
    icon = Badge.app.image
    // A row can move while its icon loads. Share one workspace lookup per path.
    let receive: (NSImage) -> Void = { [weak self] image in
      if self?.shown?.target == item.target && self?.shownIcon == iconApp {
        self?.icon = image
      }
    }
    if Self.pending[path] != nil {
      Self.pending[path]?.append(receive)
      return
    }
    Self.pending[path] = [receive]
    Self.worker.async {
      let image = autoreleasepool { rowIcon(NSWorkspace.shared.icon(forFile: path)) }
      DispatchQueue.main.async {
        Self.cache.countLimit = 40
        Self.cache.setObject(image, forKey: path as NSString)
        Self.pending.removeValue(forKey: path)?.forEach { $0(image) }
      }
    }
  }
}

/// An app's icon at the size a row draws it, for normal and Retina displays: about 10 KB. The system's own
/// keeps 256 and 512 pixel copies once drawn, up to 1 MB each (23 of Foray's 40 MB, 2026-12-24).
func rowIcon(_ icon: NSImage, side: CGFloat = 22) -> NSImage {
  let out = NSImage(size: NSSize(width: side, height: side))
  for scale in [1, 2] {
    let px = Int(side) * scale
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return icon }
    rep.size = out.size  // Before the context, which takes its scale from it.
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return icon }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    icon.draw(in: NSRect(origin: .zero, size: out.size), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    out.addRepresentation(rep)
  }
  return out
}

// Local, fixed-size artwork. Web commands never fetch favicons.
private enum Badge {
  case folder, link, search, settings, code, text, photo, pdf, file, app, sum

  static func image(for item: Command, ext: String) -> NSImage {
    if item.target == settingsTarget || item.target.hasPrefix(settingsPanePrefix)
      || item.target.hasPrefix(agentTargetPrefix)
    {
      return settings.image
    }
    if item.target.hasPrefix("https://") { return item.template ? search.image : link.image }
    if item.target.hasPrefix(urlTargetPrefix) { return link.image }
    if item.target.hasPrefix(actionTargetPrefix) { return settings.image }
    if item.target.hasPrefix(searchTargetPrefix) { return search.image }
    if item.target.hasPrefix(themeTargetPrefix) { return photo.image }
    if item.target.hasPrefix(copyTargetPrefix) { return sum.image }
    switch ext {
    case "": return folder.image
    case "json", "html", "htm", "swift", "py": return code.image
    case "md", "markdown", "txt", "mdx": return text.image
    case "jpg", "jpeg", "png", "heic", "gif": return photo.image
    case "pdf": return pdf.image
    default: return file.image
    }
  }

  private var style: (String, NSColor) {
    switch self {
    case .folder: return ("folder.fill", .systemBlue)
    case .search: return ("magnifyingglass", .systemIndigo)
    case .link: return ("link", .systemTeal)
    case .settings: return ("gearshape.fill", .systemGray)
    case .code: return ("chevron.left.forwardslash.chevron.right", .systemOrange)
    case .text: return ("text.alignleft", .systemBlue)
    case .photo: return ("photo.fill", .systemPink)
    case .pdf: return ("doc.richtext.fill", .systemRed)
    case .file: return ("doc.fill", .systemCyan)
    case .app: return ("square.grid.2x2.fill", .systemPurple)
    case .sum: return ("equal", .systemGray)
    }
  }

  private static var images = [Badge: NSImage]()
  var image: NSImage {
    if let cached = Self.images[self] { return cached }
    let (symbol, color) = style
    let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(
        NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
          .applying(.init(paletteColors: [.white])))
    let result = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
      let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
      NSGradient(starting: color, ending: color.blended(withFraction: 0.24, of: .black) ?? color)?
        .draw(in: tile, angle: -90)
      if let glyph {
        let size = glyph.size
        glyph.draw(
          at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
          from: .zero, operation: .sourceOver, fraction: 1)
      }
      return true
    }
    Self.images[self] = result
    return result
  }
}
