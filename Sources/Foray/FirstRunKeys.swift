import AppKit
import Carbon

/// Which of macOS's own shortcuts a key combination already is. Other apps' shortcuts can't be read, so
/// Foray only says that a combination was refused, never who has it.
enum MacShortcuts {
  /// The ones worth naming, by their number in com.apple.symbolichotkeys.
  enum Use: Int, CaseIterable {
    case lastSource = 60, nextSource, spotlight = 64, finderSearch
    var purpose: String {
      switch self {
      case .lastSource: "to go back to the last input source"
      case .nextSource: "to switch to the next input source"
      case .spotlight: "to open Spotlight"
      case .finderSearch: "to search in Finder"
      }
    }
    /// Until someone changes it, the preferences hold no entry.
    fileprivate var standard: Shortcut {
      let flags = switch self {
      case .lastSource: controlKey
      case .nextSource: controlKey | optionKey
      case .spotlight: cmdKey
      case .finderSearch: cmdKey | optionKey
      }
      return Shortcut(key: UInt32(kVK_Space), flags: UInt32(flags))
    }
  }

  /// `hotkeys` is AppleSymbolicHotKeys. With one input source, macOS ignores the two that switch between them.
  static func use(of key: Shortcut, hotkeys: [String: Any], sources: Int) -> Use? {
    Use.allCases.first { use in
      if sources < 2, use == .lastSource || use == .nextSource { return false }
      let entry = hotkeys[String(use.rawValue)] as? [String: Any]
      if let on = entry?["enabled"] as? NSNumber, !on.boolValue { return false }
      let numbers = ((entry?["value"] as? [String: Any])?["parameters"] as? [NSNumber])?.map(\.intValue)
      guard let numbers, numbers.count == 3 else { return use.standard == key }
      return shortcut(code: numbers[1], cocoa: numbers[2]) == key
    }
  }
  private static func shortcut(code: Int, cocoa: Int) -> Shortcut {
    let map: [(NSEvent.ModifierFlags, Int)] = [
      (.shift, shiftKey), (.control, controlKey), (.option, optionKey), (.command, cmdKey), (.function, 1 << 17),
    ]
    let on = NSEvent.ModifierFlags(rawValue: UInt(cocoa))
    return Shortcut(key: UInt32(code), flags: UInt32(map.reduce(0) { on.contains($1.0) ? $0 | $1.1 : $0 }))
  }

  /// What to say about a combination, or nil if macOS has no use for it. `taken`: the shortcuts macOS says are on.
  static func note(_ name: String, hotkeys: [String: Any], sources: Int, taken: Set<Shortcut>) -> String? {
    guard let key = try? Shortcut(name), taken.isEmpty || taken.contains(key) else { return nil }
    let use = use(of: key, hotkeys: hotkeys, sources: sources)
    // macOS lists its input source keys as on even when there is nothing to switch to
    if use == nil, sources < 2, [Use.lastSource, .nextSource].contains(where: { $0.standard == key }) { return nil }
    guard use != nil || taken.contains(key) else { return nil }
    return "macOS also uses \(spoken(name)), \(use?.purpose ?? "for a shortcut of its own")."
  }
  static func note(_ name: String) -> String? {
    let hotkeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
    var list: Unmanaged<CFArray>?
    let on = CopySymbolicHotKeys(&list) == noErr ? list?.takeRetainedValue() as? [[String: Any]] ?? [] : []
    let taken = on.filter { ($0[kHISymbolicHotKeyEnabled] as? NSNumber)?.boolValue == true }.compactMap { one -> Shortcut? in
      guard let key = one[kHISymbolicHotKeyCode] as? NSNumber, let flags = one[kHISymbolicHotKeyModifiers] as? NSNumber else { return nil }
      return Shortcut(key: key.uint32Value, flags: flags.uint32Value)
    }
    let only = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as Any, kTISPropertyInputSourceIsSelectCapable as String: true]
    let sources = (TISCreateInputSourceList(only as CFDictionary, false)?.takeRetainedValue() as NSArray?)?.count ?? 1
    return note(name, hotkeys: hotkeys, sources: sources, taken: Set(taken))
  }

  /// "ctrl+option+space" as its keys: the sign on the cap and its name.
  static func caps(_ name: String) -> [(id: String, sign: String, name: String)] {
    let known = [
      "ctrl": ("⌃", "control"), "option": ("⌥", "option"), "shift": ("⇧", "shift"), "cmd": ("⌘", "command"), "space": ("", "space"),
      "return": ("↩", "return"), "tab": ("⇥", "tab"),
    ]
    return name.lowercased().components(separatedBy: "+").map { ($0, known[$0]?.0 ?? $0.uppercased(), known[$0]?.1 ?? "") }
  }
  /// "⌃⌥Space"
  static func spoken(_ name: String) -> String { caps(name).map { $0.sign.isEmpty ? $0.name.capitalized : $0.sign }.joined() }
}
