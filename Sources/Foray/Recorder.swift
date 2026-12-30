import Carbon
import SwiftUI

private let startingRecorder = Notification.Name("ForayStartingShortcut")

struct Recorder: View {
  @Environment(\.tones) private var tones
  @Binding var value: String
  @State private var token = UUID()
  @State private var monitor: Any?
  @State private var quiet: UnsafeMutableRawPointer?
  @State private var hint: String?
  let clearable: Bool
  /// What the shortcut is for, for VoiceOver.
  var name = "Shortcut"

  private func stop() {
    guard let monitor else { return }
    NSEvent.removeMonitor(monitor)
    self.monitor = nil
    if let quiet { PopSymbolicHotKeyMode(quiet) }
    quiet = nil
    Keys.recording = nil
    hint = nil
  }
  private func take(_ proposed: String) {
    stop()
    value = proposed
  }
  private func start() {
    NotificationCenter.default.post(name: startingRecorder, object: token)
    // Foray's own shortcuts, and with Accessibility allowed the Mac's, are caught before a window sees them.
    // Hold both back, so that pressing one that is taken can say so.
    Keys.recording = { if let text = $0.text { take(text) } }
    quiet = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      // Key equivalents can arrive with no event.window. This local monitor
      // only lives while recording in the settings window or its sheet.
      if let window = event.window ?? NSApp.keyWindow, !(window is PreferencesWindow || window.sheetParent is PreferencesWindow) {
        return event
      }
      if event.keyCode == 53 {
        stop()
        return nil
      }
      let flags: [(NSEvent.ModifierFlags, String)] = [(.control, "ctrl"), (.option, "option"), (.shift, "shift"), (.command, "cmd")]
      let parts = flags.compactMap { event.modifierFlags.contains($0.0) ? $0.1 : nil }
      // Tab alone still leaves the field, so the keyboard is never caught here
      if event.keyCode == 48, parts.isEmpty || parts == ["shift"] {
        stop()
        return event
      }
      guard let keyName = Shortcut.name(for: Int(event.keyCode)) else {
        hint = "Try a letter, number or F-key"
        return nil
      }
      let proposed = (parts + [keyName]).joined(separator: "+")
      guard (try? Shortcut(proposed)) != nil else {
        hint = "Include ⌃, ⌥ or ⌘"
        return nil
      }
      take(proposed)
      return nil
    }
  }

  var body: some View {
    HStack(spacing: 4) {
      Button { monitor == nil ? start() : stop() } label: {
        Group {
          if monitor != nil {
            Text(hint ?? "Press keys, Esc stops").font(.callout).padding(.horizontal, 6)
          } else if value.isEmpty {
            Text("Record").font(.callout).quiet().padding(.horizontal, 6)
          } else {
            Caps(keys: Shortcut.caps(value))
          }
        }
        .frame(minHeight: 20).padding(3)
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(monitor == nil ? tones.hair : tones.control), lineWidth: monitor == nil ? 1 : 2) }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain).help("Click to record a shortcut")
      .accessibilityLabel(monitor != nil ? "Recording. \(hint ?? "Press keys, Escape stops")" : "\(name): \(value.isEmpty ? "no shortcut" : Caps.spoken(Shortcut.caps(value)))")
      .accessibilityHint("Records a shortcut")
      if clearable && !value.isEmpty {
        Button("Clear the shortcut for \(name)", systemImage: "xmark.circle.fill") {
          stop()
          value = ""
        }.labelStyle(.iconOnly).buttonStyle(.plain).quiet().help("Clear shortcut")
      }
    }
    .onDisappear { stop() }
    .onReceive(NotificationCenter.default.publisher(for: startingRecorder)) {
      if $0.object as? UUID != token { stop() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
  }
}
