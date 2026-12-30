import AppKit
import ApplicationServices
import Catalog

/// Pressing an app's direct shortcut while that app is already in front raises
/// its next window, like ⌘` (e.g. several Screen Sharing sessions on ⌘F4).
/// Raising the backmost standard window each time visits every window in turn.
enum WindowCycle {
  /// Returns true when the press was handled as a cycle.
  static func cycle(_ command: Command) -> Bool {
    guard let url = command.url, url.isFileURL, url.pathExtension == "app",
      let front = NSWorkspace.shared.frontmostApplication,
      front.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path
    else { return false }
    let app = AXUIElementCreateApplication(front.processIdentifier)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
      let windows = value as? [AXUIElement]
    else { return false }
    // AX lists windows front to back; skip minimized, sheets and panels.
    let cyclable = windows.filter { w in
      var role: CFTypeRef?
      var minimized: CFTypeRef?
      AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &role)
      AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &minimized)
      return (role as? String) == kAXStandardWindowSubrole && (minimized as? Bool) != true
    }
    guard cyclable.count > 1, let next = cyclable.last else { return true }
    AXUIElementPerformAction(next, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(next, kAXMainAttribute as CFString, kCFBooleanTrue)
    return true
  }
}
