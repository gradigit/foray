import AppKit

/// Other apps some features need. Without them, their rows and prefixes stay out of the way.
/// Read at launch and when an app is installed or removed, never while you type.
enum Companions {
  static var ghostty = true, liquidBar = true, spotify = true, thud = true, veil = true

  static func refresh(_ installed: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
    ghostty = installed("com.mitchellh.ghostty")
    liquidBar = installed("com.gradigit.LiquidBar")
    thud = installed("local.terminalhud.thud")
    spotify = thud || installed("com.spotify.client")
    veil = FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/.local/bin/veil")
  }
}
