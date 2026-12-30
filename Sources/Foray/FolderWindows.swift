import AppKit
import ApplicationServices

/// Opens folders in Finder windows that are on the right display from their first frame.
/// Finder ignores a position given when it makes a window, and does not say where it remembers a closed
/// folder's window. So Foray notes where folder windows are moved and resized, and queues the bounds
/// right behind the make.
enum FolderWindows {
  static let finder = "com.apple.finder"
  private static let key = "folderFrames"
  /// Finder's own size for a folder it has not shown before.
  private static let fresh = CGSize(width: 920, height: 492)

  /// Does nothing when a window of that name is open: the ordinary open then brings it forward.
  /// Call off the main thread.
  static func make(_ url: URL, named name: String, on target: CGRect) {
    guard let names = AE.get(finder, AE.prop("pnam", of: AE.all("brow"))) else { return }
    let open = names.numberOfItems > 0
      ? (1...names.numberOfItems).compactMap { names.atIndex($0)?.stringValue } : [names.stringValue ?? ""]
    guard !open.contains(name) else { return }
    let noted = (UserDefaults.standard.dictionary(forKey: key)?[url.standardizedFileURL.path] as? String)
      .map { NSRectFromString($0) }
    let bounds = noted.map { OpenHere.brought($0, to: target) }
      ?? free(OpenHere.placed(CGRect(origin: target.origin, size: fresh), from: .zero, to: target), windows())
    AE.make(finder, "brow", at: url, named: name, bounds: bounds)
  }

  /// Steps down and right while another window starts at exactly this corner.
  static func free(_ frame: CGRect, _ taken: [CGPoint]) -> CGRect {
    var frame = frame
    while taken.contains(frame.origin) { frame = frame.offsetBy(dx: 24, dy: 24) }
    return frame
  }

  private static func windows() -> [CGPoint] {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return all.compactMap {
      ($0[kCGWindowBounds as String] as? NSDictionary)
        .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary)?.origin }
    }
  }

  // MARK: Noting where folder windows go. Main thread.

  private static var observer: AXObserver?
  private static var relaunch: NSObjectProtocol?
  private static var settle: DispatchWorkItem?

  static func watch() {
    relaunch = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      if app?.bundleIdentifier == finder { observe() }
    }
    observe()
  }

  private static func observe() {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: finder).first?.processIdentifier
    else { return }
    observer = nil  // The old Finder's.
    AXObserverCreate(pid, { _, _, _, _ in FolderWindows.moved() }, &observer)
    guard let observer else { return }
    let app = AXUIElementCreateApplication(pid)
    for name in [kAXWindowMovedNotification, kAXWindowResizedNotification] {
      AXObserverAddNotification(observer, app, name as CFString, nil)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
  }

  /// Asks Finder once its windows have been still for half a second, not at every step of a drag.
  /// The window reported with a move can be invalid (-25202, seen with the screen locked).
  private static func moved() {
    settle?.cancel()
    let work = DispatchWorkItem { save() }
    settle = work
    OpenHere.queue.asyncAfter(deadline: .now() + 0.5, execute: work)
  }

  private static func save() {
    guard let ids = AE.get(finder, AE.prop("ID  ", of: AE.all("brow"))) else { return }
    let screens = DispatchQueue.main.sync { NSScreen.screens.map(\.frame.size) }
    var frames = UserDefaults.standard.dictionary(forKey: key) ?? [:]
    for i in 0..<ids.numberOfItems {
      guard let id = ids.atIndex(i + 1)?.int32Value else { continue }
      let window = AE.id("brow", String(id))
      // Some windows, such as Recents, show no folder.
      guard let text = AE.get(finder, AE.prop("pURL", of: AE.prop("fvtg", of: window)))?.stringValue,
        let url = URL(string: text), url.isFileURL,
        let frame = AE.get(finder, AE.prop("pbnd", of: window)).flatMap(rect),
        !screens.contains(frame.size)  // Full screen.
      else { continue }
      frames[url.standardizedFileURL.path] = NSStringFromRect(frame)
    }
    UserDefaults.standard.set(frames, forKey: key)
  }

  /// QuickDraw's rectangle: top, left, bottom and right in 16 bits each.
  static func rect(_ d: NSAppleEventDescriptor) -> CGRect? {
    guard let data = d.coerce(toDescriptorType: AE.code("qdrt"))?.data, data.count == 8 else { return nil }
    let v = data.withUnsafeBytes { raw in (0..<4).map { CGFloat(raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) } }
    return CGRect(x: v[1], y: v[0], width: v[3] - v[1], height: v[2] - v[0])
  }
}
