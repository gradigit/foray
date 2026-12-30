import AppKit
import ApplicationServices
import SwiftUI

/// The permission to act in other apps, once called Accessibility. Since 27.3 it has another name, and you add the app yourself.
enum Permission {
  static func name(_ v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
    v.majorVersion == 27 && v.minorVersion < 3 ? "Device Control and Data Access" : "System & App Protection Override"
  }
  /// In System Settings, Privacy & Security. The newer ones as in manual.raycast.com/accessibility-permission (2026-12-29).
  static func steps(_ v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> [String] {
    let name = name(v)
    guard v.majorVersion > 27 || (v.majorVersion == 27 && v.minorVersion >= 3) else {
      return ["In Privacy & Security, open \(name)", "Turn on Foray in the list"]
    }
    return [
      "In Privacy & Security, open \(name)", "Click + and choose Foray under Recently Requested", "Click Override System Protections",
      "Click OK next to each item", "Click Allow \(name) and enter your Mac password",
    ]
  }
  static let uses: [(symbol: String, words: String)] = [
    ("doc.on.clipboard", "Pastes what you pick"), ("macwindow", "Moves windows to the display you are on"),
    ("playpause", "Presses the media keys"),
  ]
  static var granted: Bool { AXIsProcessTrusted() }
  /// macOS's own question, which also puts Foray where the list can find it, and the page it is about.
  static func ask() {
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    openSettings()
  }
  static func openSettings() { PermissionsPage.open("Privacy_Accessibility") }
}

/// What macOS has to allow, what for, and whether it does. Read while this page is open only.
struct PermissionsPage: View {
  static let rule = #"""
    rule=$(mktemp) && echo "$(id -un) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0" > "$rule"
    sudo visudo -cf "$rule" && sudo install -m 0440 -o root -g wheel "$rule" /etc/sudoers.d/foray-pmset; rm "$rule"
    """#
  /// Pasted into any shell: fish has no here-documents, so the script is one quoted argument (it has no ').
  static var command: String { "bash -c '\(rule)'" }

  @State private var accessibility = AXIsProcessTrusted()
  @State private var lid: Bool?
  @State private var copied = false
  private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

  static func open(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)!)
  }

  private func state(_ on: Bool?) -> some View {
    Label(
      on == nil ? "Checking" : on == true ? "Allowed" : "Not allowed",
      systemImage: on == nil ? "ellipsis.circle" : on == true ? "checkmark.circle.fill" : "exclamationmark.circle"
    ).foregroundStyle(on == true ? Tint.good : Tint.quiet)
  }
  private enum Tint { static let good = Color.green, quiet = Color.secondary }

  var body: some View {
    Group {
      Section {
        LabeledContent(Permission.name()) { state(accessibility) }
        if !accessibility {
          Button("Allow…") { Permission.ask() }
        }
      } footer: {
        Note("Pastes what you pick, moves windows to the display you are on, and presses media keys." + (accessibility ? "" : " " + Permission.steps().joined(separator: ". ") + "."))
      }
      Section {
        LabeledContent("Automation") { Button("Open Automation…") { Self.open("Privacy_Automation") } }
      } footer: {
        Note("Finds and opens tabs in your browser and Ghostty. macOS asks once for each app, the first time Foray needs it. If you said no, turn it on there.")
      }
      Section {
        LabeledContent("Stay awake with lid closed") { state(lid) }
        if lid == false {
          Button(copied ? "Copied. Paste it into a terminal" : "Copy Setup Command") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Self.command, forType: .string)
            copied = true
          }
        }
      } footer: {
        Note("Needs an administrator once. The command lets your account switch this one sleep setting without a password, and nothing else.")
      }
      Section {
      } footer: {
        Note("Updates keep these permissions: every version is signed the same way, and one that isn’t won’t install.")
      }
    }
    .onReceive(tick) { _ in accessibility = AXIsProcessTrusted() }
    .onAppear { check() }
    // Back from the terminal or System Settings. Not on the timer: each look at the lid rule runs sudo
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
  }

  private func check() {
    accessibility = AXIsProcessTrusted()
    guard lid != true else { return }
    DispatchQueue.global(qos: .utility).async {
      let allowed = LidAwake.allowed()
      DispatchQueue.main.async { lid = allowed }
    }
  }
}
