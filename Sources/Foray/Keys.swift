import AppKit
import Carbon

struct Shortcut: Hashable {
  let key: UInt32
  let flags: UInt32
  init(key: UInt32, flags: UInt32) {
    self.key = key
    self.flags = flags
  }
  static let names = [
    "a", "s", "d", "f", "h", "g", "z", "x", "c", "v", "", "b", "q", "w", "e", "r", "y", "t", "1",
    "2", "3", "4", "6", "5", "=", "9", "7", "-", "8", "0", "]", "o", "u", "[", "i", "p", "return",
    "l", "j", "'", "k", ";", "\\", ",", "/", "n", "m", ".", "tab", "space",
  ]
  // Function keys use scattered virtual key codes.
  static let functionKeys: [String: Int] = [
    "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
    "f9": 101, "f10": 109, "f11": 103, "f12": 111,
  ]
  static func name(for code: Int) -> String? {
    if names.indices.contains(code), !names[code].isEmpty { return names[code] }
    return functionKeys.first { $0.value == code }?.key
  }
  init(_ string: String) throws {
    var parts = string.lowercased().components(separatedBy: "+")
    let last = parts.removeLast()
    guard !last.isEmpty, let code = Self.names.firstIndex(of: last) ?? Self.functionKeys[last], !parts.isEmpty else {
      throw Failure("Invalid shortcut: " + string)
    }
    key = UInt32(code)
    var mask = 0
    for part in parts {
      guard
        let value = ["ctrl": controlKey, "option": optionKey, "cmd": cmdKey, "shift": shiftKey][
          part], mask & value == 0
      else { throw Failure("Invalid shortcut: " + string) }
      mask |= value
    }
    guard mask != shiftKey else { throw Failure("Use a modifier other than Shift alone") }
    flags = UInt32(mask)
  }
}

final class Keys {
  private var refs = [Shortcut: (UInt32, EventHotKeyRef)]()
  private var indices = [UInt32: Int]()
  private var next: UInt32 = 0
  private var handler: EventHandlerRef?
  let press: (Int) -> Void
  static var recording: ((Shortcut) -> Void)?
  init(_ bindings: [(String, Shortcut)], press: @escaping (Int) -> Void) throws {
    self.press = press
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, pointer in
        guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x5148_5544
        else { return OSStatus(eventNotHandledErr) }
        let registry = Unmanaged<Keys>.fromOpaque(pointer).takeUnretainedValue()
        if let index = registry.indices[key.id] {
          // While Settings records a shortcut, one of Foray's own is an answer, not a command
          if let recording = Keys.recording, let used = registry.byShortcut.first(where: { $0.value == index })?.key {
            recording(used)
          } else {
            registry.press(index)
          }
        }
        return noErr
      }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else { throw Failure("Hotkey handler unavailable") }
    try replace(bindings)
  }

  // Register additions before dropping old bindings. Keep stable event IDs
  // for retained keys and reject stale events for removed shortcuts.
  // `refused`: at launch, carry on without a shortcut macOS won't give instead of failing.
  func replace(_ bindings: [(String, Shortcut)], persist: () throws -> Void = {}, refused: ((String) -> Void)? = nil) throws {
    var proposed = [Shortcut: (UInt32, EventHotKeyRef)]()
    var mapping = [UInt32: Int]()
    for (index, pair) in bindings.enumerated() {
      let key = pair.1
      if let old = refs[key] {
        proposed[key] = old
        mapping[old.0] = index
        continue
      }
      next += 1
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        key.key, key.flags,
        EventHotKeyID(signature: 0x5148_5544, id: next), GetEventDispatcherTarget(),
        UInt32(kEventHotKeyExclusive), &ref)
      guard status == noErr, let ref else {
        if let refused { refused(pair.0); continue }
        for (k, value) in proposed where refs[k] == nil { UnregisterEventHotKey(value.1) }
        throw Failure("Shortcut unavailable: " + pair.0)
      }
      proposed[key] = (next, ref)
      mapping[next] = index
    }
    do {
      try persist()
    } catch {
      for (k, value) in proposed where refs[k] == nil { UnregisterEventHotKey(value.1) }
      throw error
    }
    for (k, value) in refs where proposed[k] == nil { UnregisterEventHotKey(value.1) }
    refs = proposed
    indices = mapping
    byShortcut = Dictionary(uniqueKeysWithValues: bindings.enumerated().map { ($1.1, $0) })
  }

  /// Binding index for a raw key event, for the Screen Sharing tap below.
  private(set) var byShortcut = [Shortcut: Int]()
  deinit {
    for (_, ref) in refs.values { UnregisterEventHotKey(ref) }
    if let handler { RemoveEventHandler(handler) }
  }
}


/// Screen Sharing reads the keyboard before Carbon hotkeys fire, so while it is
/// frontmost Foray's shortcuts went to the remote Mac. A HID-level tap (the
/// same fix LiquidBar uses for ⌘Tab) catches only Foray's own shortcuts, and
/// only while a remote-screen app is in front; every other key passes through.
/// Needs Accessibility. Costs one dictionary lookup per keyDown while active.
final class RemoteScreenKeys {
  static let remoteApps: Set<String> = ["com.apple.ScreenSharing", "com.apple.RemoteDesktop"]
  private var tap: CFMachPort?
  private weak var keys: Keys?
  private static var current: RemoteScreenKeys?
  private var active = false
  private var observer: NSObjectProtocol?

  init(_ keys: Keys) {
    self.keys = keys
    Self.current = self
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      self?.setActive(Self.remoteApps.contains(app?.bundleIdentifier ?? ""))
    }
    setActive(Self.remoteApps.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""))
  }

  private func setActive(_ on: Bool) {
    active = on
    if on && tap == nil { install() }
    if let tap { CGEvent.tapEnable(tap: tap, enable: on) }
  }

  private func install() {
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
    tap = CGEvent.tapCreate(
      tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
      callback: { _, type, event, _ in
        guard let me = RemoteScreenKeys.current else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
          if let tap = me.tap, me.active { CGEvent.tapEnable(tap: tap, enable: true) }
          return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown, me.active, let keys = me.keys else { return Unmanaged.passUnretained(event) }
        let f = event.flags
        var mods = 0
        if f.contains(.maskCommand) { mods |= cmdKey }
        if f.contains(.maskAlternate) { mods |= optionKey }
        if f.contains(.maskControl) { mods |= controlKey }
        if f.contains(.maskShift) { mods |= shiftKey }
        let code = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        guard let index = keys.byShortcut[Shortcut(key: code, flags: UInt32(mods))] else {
          return Unmanaged.passUnretained(event)
        }
        DispatchQueue.main.async { keys.press(index) }
        return nil
      }, userInfo: nil)
    if let tap {
      CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }
  }
}
