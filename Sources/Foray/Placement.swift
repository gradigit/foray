import AppKit

final class DragArea: NSView {
  var recenter: (() -> Void)?
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  private var drag: LauncherDrag?
  private var moved = false
  func cancelDrag() { drag = nil }
  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    moved = false
    cancelDrag()
    if event.clickCount == 2 {
      recenter?()
      return
    }
    drag = LauncherDrag(
      at: window.convertPoint(toScreen: event.locationInWindow), frame: window.frame)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let window, window.isVisible, let drag else { return }
    moved = true
    drag.move(window, to: NSEvent.mouseLocation, bypass: event.modifierFlags.contains(.option))
  }
  override func mouseUp(with event: NSEvent) {
    defer { cancelDrag() }
    guard moved, let window, window.isVisible else { return }
    drag?.move(
      window, to: NSEvent.mouseLocation, bypass: event.modifierFlags.contains(.option),
      dropping: true)
  }
}

struct Placement {
  // Remember the top edge so a one-result search can expand again.
  private var positions: [UInt32: NSPoint] = [:]
  mutating func remember(_ rect: NSRect, display: UInt32) {
    positions[display] = NSPoint(x: rect.minX, y: rect.maxY)
  }
  mutating func reset(_ display: UInt32) { positions[display] = nil }

  func origin(display: UInt32, visible: NSRect, size: NSSize) -> NSPoint {
    let anchor =
      positions[display]
      ?? NSPoint(
        x: visible.midX - size.width / 2, y: visible.maxY - (visible.height / 8).rounded())
    return NSPoint(
      x: max(visible.minX, min(anchor.x, visible.maxX - size.width)),
      y: min(visible.maxY - size.height, max(visible.minY, anchor.y - size.height)))
  }
}

extension NSScreen {
  var launcherDisplay: UInt32 {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
  }
}

/// The display under the pointer: where Foray opens, and where launches land.
func pointerScreen() -> NSScreen? {
  let mouse = NSEvent.mouseLocation
  return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
}
