import AppKit

/// Other apps some features need. Without them, their rows and prefixes stay out of the way.
/// Read at launch and when an app is installed or removed, never while you type.
enum Companions {
  static var ghostty = true, liquidBar = true, spotify = true

  static func refresh(_ installed: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
    ghostty = installed("com.mitchellh.ghostty")
    liquidBar = installed("com.gradigit.LiquidBar")
    Addons.all.forEach { $0.refresh(installed) }
    spotify = installed("com.spotify.client") || Addons.all.contains { $0.plays }
  }
}
