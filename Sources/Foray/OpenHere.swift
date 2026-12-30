import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
private func AXWindowID(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
@_silgen_name("CGSMainConnectionID") private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ cid: Int32, _ mask: Int32, _ ids: CFArray) -> Unmanaged<CFArray>?

/// Opens things without waiting for them, and has the window a launch creates appear on the display
/// Foray was used on. macOS and most apps reopen windows wherever they last were.
/// Windows that were already open stay put, except a folder's own Finder window.
enum OpenHere {
  static let queue = DispatchQueue(label: "local.foray.open-here", qos: .userInteractive)

  /// Call on the main thread; returns at once. `NSWorkspace.open(_:)` waits for the app to launch, which
  /// held Foray for 1.2 s on a cold Calculator (2026-12-23) and longer on Chrome, so this uses the
  /// calls that report back instead, from a background thread. `done` runs on the main thread.
  /// Without a screen, windows open wherever the app or macOS puts them.
  static func open(
    _ url: URL, app: URL? = nil, on screen: NSScreen?, done: @escaping (Bool) -> Void = { _ in }
  ) {
    let target = NSScreen.screens.count > 1 ? screen.map { axFrame($0.visibleFrame) } : nil
    DispatchQueue.global(qos: .userInteractive).async {
      let options = NSWorkspace.OpenConfiguration()
      let place = target.flatMap { prepare(url, app: app, to: $0, options) }
      let finished: (NSRunningApplication?, Error?) -> Void = { _, error in
        if let error { NSLog("Foray: opening failed: \(error.localizedDescription)") }
        DispatchQueue.main.async { done(error == nil) }
      }
      if let app {
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: options, completionHandler: finished)
      } else if url.isFileURL && url.pathExtension == "app" {
        NSWorkspace.shared.openApplication(at: url, configuration: options, completionHandler: finished)
      } else {
        NSWorkspace.shared.open(url, configuration: options, completionHandler: finished)
      }
      place?()
    }
  }

  /// Gets ready before opening. Run the returned closure once the open is under way.
  private static func prepare(
    _ url: URL, app: URL?, to target: CGRect, _ options: NSWorkspace.OpenConfiguration
  ) -> (() -> Void)? {
    let isApp = url.isFileURL && url.pathExtension == "app"
    guard AXIsProcessTrusted(),
      let appURL = isApp ? url : app ?? NSWorkspace.shared.urlForApplication(toOpen: url)
    else { return nil }
    let isFolder = !isApp && url.isFileURL
      && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    let folder = isFolder ? FileManager.default.displayName(atPath: url.path) : nil
    let running = process(appURL)
    let isFinder = running?.bundleIdentifier == FolderWindows.finder
    let before = running.map { openWindows($0.processIdentifier) } ?? []
    if isFinder, let folder { FolderWindows.make(url, named: folder, on: target) }
    // With none of its windows open, an app can start hidden and appear once its window is in place.
    // Moving a window that is already showing left it on the wrong display for 0.2 to 0.6 s.
    let hidden = isApp && !isFinder && before.isEmpty
    if hidden {
      options.hides = true
      options.activates = false
      running?.hide()
    }
    let started = Date()
    let limit: TimeInterval = running == nil ? 12 : 3
    return {
      let follow = { poll(appURL, before, folder, target, started.addingTimeInterval(limit)) }
      queue.async {
        guard hidden else { return follow() }
        let patience: TimeInterval = running == nil ? 5 : 0.6
        reveal(
          appURL, target, showBy: started.addingTimeInterval(patience),
          until: started.addingTimeInterval(limit), then: follow)
      }
    }
  }

  /// Shows an app that was opened hidden: once it has a window, placed first, or at `showBy` without one.
  private static func reveal(
    _ app: URL, _ target: CGRect, showBy: Date, until end: Date, then follow: @escaping () -> Void
  ) {
    if let running = process(app) {
      let element = AXUIElementCreateApplication(running.processIdentifier)
      AXUIElementSetMessagingTimeout(element, 0.3)
      // A hidden app's windows all report themselves as dialogs, so take any.
      let windows = copy(element, kAXWindowsAttribute) as? [AXUIElement] ?? []
      if !windows.isEmpty || Date() >= showBy {
        for window in windows { move(window, target) }
        running.unhide()
        // Coming out of hiding, an app can lose a request to be in front, so open it again. That can make
        // an app without a window put one up, so such an app is only asked.
        if windows.isEmpty {
          AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        } else {
          NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
        follow()
        return
      }
    }
    guard Date() < end else { return }
    queue.asyncAfter(deadline: .now() + 0.01) {
      reveal(app, target, showBy: showBy, until: end, then: follow)
    }
  }

  /// Keep the window's relative place, shrink only what cannot fit.
  static func placed(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
    let size = CGSize(
      width: min(window.width, target.width), height: min(window.height, target.height))
    func ratio(_ offset: CGFloat, _ slack: CGFloat) -> CGFloat {
      slack > 0 ? min(1, max(0, offset / slack)) : 0.5
    }
    let x = ratio(window.minX - source.minX, source.width - window.width)
    let y = ratio(window.minY - source.minY, source.height - window.height)
    return CGRect(
      x: (target.minX + x * (target.width - size.width)).rounded(),
      y: (target.minY + y * (target.height - size.height)).rounded(),
      width: size.width, height: size.height)
  }

  private static func poll(
    _ app: URL, _ before: Set<CGWindowID>, _ folder: String?, _ target: CGRect, _ deadline: Date
  ) {
    if let pid = process(app)?.processIdentifier {
      let element = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(element, 0.3)
      let fresh = windows(element).first { w in id(w).map { !before.contains($0) } ?? false }
      var found = fresh
      if found == nil, let folder, let front = copy(element, kAXFocusedWindowAttribute) {
        let window = front as! AXUIElement
        if copy(window, kAXTitleAttribute) as? String == folder { found = window }
      }
      if let found {
        move(found, target)
        // Some apps restore their saved frame just after showing the window.
        queue.asyncAfter(deadline: .now() + 0.25) { move(found, target) }
        return
      }
    }
    guard Date() < deadline else { return }
    queue.asyncAfter(deadline: .now() + 0.03) { poll(app, before, folder, target, deadline) }
  }

  /// The frame unchanged if it is on the target display already. Not on the main thread.
  static func brought(_ frame: CGRect, to target: CGRect) -> CGRect {
    let center = CGPoint(x: frame.midX, y: frame.midY)
    guard !target.contains(center) else { return frame }
    let source = DispatchQueue.main.sync {
      NSScreen.screens.map { axFrame($0.visibleFrame) }.first { $0.contains(center) }
    }
    return placed(frame, from: source ?? frame, to: target)
  }

  /// Nil for a full-screen window.
  static func frame(_ window: AXUIElement) -> CGRect? {
    guard copy(window, "AXFullScreen") as? Bool != true,
      let p = copy(window, kAXPositionAttribute), let s = copy(window, kAXSizeAttribute)
    else { return nil }
    var frame = CGRect.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &frame.origin)
    AXValueGetValue(s as! AXValue, .cgSize, &frame.size)
    return frame
  }

  private static func move(_ window: AXUIElement, _ target: CGRect) {
    guard let frame = frame(window) else { return }
    var new = brought(frame, to: target)
    guard new != frame else { return }
    AXUIElementSetAttributeValue(
      window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &new.origin)!)
    if new.size != frame.size {
      AXUIElementSetAttributeValue(
        window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &new.size)!)
    }
  }

  private static func process(_ app: URL) -> NSRunningApplication? {
    let path = app.resolvingSymlinksInPath().path
    return NSWorkspace.shared.runningApplications.first {
      !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
    }
  }

  /// Windows on any Space. A closed window an app keeps for reuse has no Space,
  /// so it counts as new when it returns.
  private static func openWindows(_ pid: pid_t) -> Set<CGWindowID> {
    let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
    let cid = CGSMainConnectionID()
    return Set(
      all.compactMap { w -> CGWindowID? in
        guard w[kCGWindowOwnerPID as String] as? pid_t == pid,
          w[kCGWindowLayer as String] as? Int == 0,
          let id = w[kCGWindowNumber as String] as? CGWindowID,
          let spaces = CGSCopySpacesForWindows(cid, 7, [id] as CFArray)?.takeRetainedValue(),
          CFArrayGetCount(spaces) > 0
        else { return nil }
        return id
      })
  }

  private static func windows(_ app: AXUIElement) -> [AXUIElement] {
    (copy(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
      copy($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        && copy($0, kAXMinimizedAttribute) as? Bool != true
    }
  }

  private static func id(_ window: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    return AXWindowID(window, &id) == .success ? id : nil
  }

  private static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
  }

  /// AX measures from the top-left corner of the primary display.
  private static func axFrame(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
  }
}
