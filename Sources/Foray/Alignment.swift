import AppKit

// The raw origin always follows the pointer. A snapped window must not
// become the reference for the next delta or it will stick indefinitely.
struct SnapAxis {
  private(set) var guide: CGFloat?
  private(set) var locked = false

  mutating func align(
    _ raw: CGFloat, length: CGFloat, min lower: CGFloat,
    max upper: CGFloat, bypass: Bool
  ) -> CGFloat {
    let previous = locked ? guide : nil
    guide = nil
    locked = false
    guard !bypass, upper - lower >= length else { return raw }
    var target = (upper + lower - length) / 2
    var line = (upper + lower) / 2
    // Omit crowded edge targets on small screens.
    if upper - lower - length >= 96 {
      let start = lower + 16
      let end = upper - length - 16
      if abs(raw - start) < abs(raw - target) {
        target = start
        line = start
      }
      if abs(raw - end) < abs(raw - target) {
        target = end
        line = end + length
      }
    }
    let distance = abs(raw - target)
    if distance <= 28 { guide = line }
    locked = distance <= (previous == line ? 16 : 9)
    return locked ? target : raw
  }
}

private final class Dots: NSView {
  var locked = false { didSet { if locked != oldValue { needsDisplay = true } } }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath()
    let vertical = bounds.height > bounds.width
    path.move(to: vertical ? NSPoint(x: bounds.midX, y: 0) : NSPoint(x: 0, y: bounds.midY))
    path.line(
      to: vertical
        ? NSPoint(x: bounds.midX, y: bounds.height) : NSPoint(x: bounds.width, y: bounds.midY))
    path.lineCapStyle = .round
    path.setLineDash([0.1, 6.9], count: 2, phase: 0)
    path.lineWidth = 3
    NSColor.black.withAlphaComponent(0.38).setStroke()
    path.stroke()
    path.lineWidth = 2
    (locked ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.85)).setStroke()
    path.stroke()
  }
}

// Two narrow strips, created only near a target. Avoid a full-screen backing
// store and never take clicks or keyboard focus from the launcher.
private final class Guide {
  private var strip: NSPanel?
  func show(_ axis: SnapAxis, vertical: Bool, in screen: NSRect, behind panel: NSWindow) {
    guard let line = axis.guide else {
      if strip?.isVisible == true { strip?.orderOut(nil) }
      return
    }
    let rect =
      vertical
      ? NSRect(x: line - 2, y: screen.minY, width: 4, height: screen.height)
      : NSRect(x: screen.minX, y: line - 2, width: screen.width, height: 4)
    if strip == nil {
      let window = NSPanel(
        contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      window.backgroundColor = .clear
      window.isOpaque = false
      window.hasShadow = false
      window.ignoresMouseEvents = true
      window.animationBehavior = .none
      window.hidesOnDeactivate = false
      window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      window.level = panel.level
      window.contentView = Dots(frame: NSRect(origin: .zero, size: rect.size))
      strip = window
    }
    guard let strip else { return }
    if strip.frame != rect { strip.setFrame(rect, display: true) }
    (strip.contentView as? Dots)?.locked = axis.locked
    if !strip.isVisible { strip.order(.below, relativeTo: panel.windowNumber) }
  }
  deinit { strip?.orderOut(nil) }
}

final class LauncherDrag {
  private let offset: NSPoint
  private let vertical = Guide(), horizontal = Guide()
  private var x = SnapAxis(), y = SnapAxis()

  init(at point: NSPoint, frame: NSRect) {
    offset = NSPoint(x: point.x - frame.minX, y: point.y - frame.maxY)
  }

  func move(_ panel: NSWindow, to point: NSPoint, bypass: Bool, dropping: Bool = false) {
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? panel.screen
    else { return }
    let area = screen.visibleFrame
    let size = panel.frame.size
    var origin = NSPoint(
      x: x.align(
        point.x - offset.x, length: size.width, min: area.minX, max: area.maxX, bypass: bypass),
      y: y.align(
        point.y - offset.y - size.height, length: size.height, min: area.minY, max: area.maxY,
        bypass: bypass))
    if dropping {
      origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
      origin.y = min(area.maxY - size.height, max(area.minY, origin.y))
    } else {
      vertical.show(x, vertical: true, in: area, behind: panel)
      horizontal.show(y, vertical: false, in: area, behind: panel)
    }
    if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
  }
}
