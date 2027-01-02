import Catalog
import Foundation

let settingsPanePrefix = "x-apple.systempreferences:"

// System Settings panes, opened by deep link. Shown only when the pane's
// extension exists on this Mac, so renamed or removed panes drop out.
private let paneTable: [(String, String, [String])] = [
  ("Sound", "com.apple.Sound-Settings.extension",
   ["audio", "volume", "output", "input", "microphone", "speakers"]),
  ("Displays", "com.apple.Displays-Settings.extension",
   ["monitor", "screen", "resolution", "brightness"]),
  ("Wi-Fi", "com.apple.wifi-settings-extension", ["wifi", "wireless"]),
  ("Bluetooth", "com.apple.BluetoothSettings", []),
  ("Network", "com.apple.Network-Settings.extension", ["ethernet", "internet", "proxy", "dns"]),
  ("VPN", "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", []),
  ("Battery", "com.apple.Battery-Settings.extension", ["power", "energy"]),
  ("General", "com.apple.systempreferences.GeneralSettings", []),
  ("About This Mac", "com.apple.SystemProfiler.AboutExtension", ["about", "serial"]),
  ("Software Update", "com.apple.Software-Update-Settings.extension", ["update", "macos update"]),
  ("Storage", "com.apple.settings.Storage", ["disk space"]),
  ("AirDrop & Handoff", "com.apple.AirDrop-Handoff-Settings.extension", ["airdrop", "handoff"]),
  ("Login Items & Extensions", "com.apple.LoginItems-Settings.extension",
   ["login items", "startup items"]),
  ("Language & Region", "com.apple.Localization-Settings.extension", ["language", "region"]),
  ("Date & Time", "com.apple.Date-Time-Settings.extension", ["clock", "time zone"]),
  ("Sharing", "com.apple.Sharing-Settings.extension",
   ["computer name", "screen sharing", "file sharing", "remote login"]),
  ("Time Machine", "com.apple.Time-Machine-Settings.extension", ["backup"]),
  ("Transfer or Reset", "com.apple.Transfer-Reset-Settings.extension", ["reset", "erase"]),
  ("Startup Disk", "com.apple.Startup-Disk-Settings.extension", []),
  ("Device Management", "com.apple.Profiles-Settings.extension", ["profiles", "mdm"]),
  ("Accessibility", "com.apple.Accessibility-Settings.extension", ["a11y", "zoom", "voiceover"]),
  ("Appearance", "com.apple.Appearance-Settings.extension", ["dark mode", "light mode", "accent"]),
  ("Control Center", "com.apple.ControlCenter-Settings.extension", ["menu bar"]),
  ("Siri", "com.apple.Siri-Settings.extension", ["apple intelligence"]),
  ("Spotlight", "com.apple.Spotlight-Settings.extension", []),
  ("Privacy & Security", "com.apple.settings.PrivacySecurity.extension",
   ["privacy", "security", "permissions", "full disk access", "accessibility access", "filevault"]),
  ("Desktop & Dock", "com.apple.Desktop-Settings.extension",
   ["dock", "mission control", "hot corners", "stage manager"]),
  ("Wallpaper", "com.apple.Wallpaper-Settings.extension", ["background"]),
  ("Lock Screen", "com.apple.Lock-Screen-Settings.extension", ["screen saver"]),
  ("Notifications", "com.apple.Notifications-Settings.extension", ["alerts"]),
  ("Focus", "com.apple.Focus-Settings.extension", ["do not disturb", "dnd"]),
  ("Screen Time", "com.apple.Screen-Time-Settings.extension", []),
  ("Touch ID & Password", "com.apple.Touch-ID-Settings.extension",
   ["touch id", "password", "fingerprint"]),
  ("Users & Groups", "com.apple.Users-Groups-Settings.extension", ["users", "accounts"]),
  ("Internet Accounts", "com.apple.Internet-Accounts-Settings.extension", ["mail accounts"]),
  ("Apple Account", "com.apple.systempreferences.AppleIDSettings", ["apple id", "icloud"]),
  ("Family", "com.apple.Family-Settings.extension", []),
  ("Wallet & Apple Pay", "com.apple.WalletSettingsExtension", ["apple pay"]),
  ("Keyboard", "com.apple.Keyboard-Settings.extension",
   ["shortcuts", "input sources", "dictation", "key repeat"]),
  ("Mouse", "com.apple.Mouse-Settings.extension", ["scroll direction"]),
  ("Trackpad", "com.apple.Trackpad-Settings.extension", ["gestures", "tap to click"]),
  ("Printers & Scanners", "com.apple.Print-Scan-Settings.extension", ["printer", "scanner"]),
  ("Game Controllers", "com.apple.Game-Controller-Settings.extension", ["gamepad"]),
  ("Game Center", "com.apple.Game-Center-Settings.extension", []),
  ("Headphones", "com.apple.HeadphoneSettings", ["airpods"]),
]

func settingsPanes(available ids: Set<String>? = nil) -> [Command] {
  let present = ids ?? installedPaneIDs()
  return paneTable.filter { present.contains($0.1) }.map {
    Command($0.0, settingsPanePrefix + $0.1, aliases: Korean.add(Korean.panes[$0.0], to: $0.2))
  }
}

private var paneIcons = [String: String]()
/// Where a page's own icon is. A few pages have none; Icons draws those.
func settingsPaneIcon(_ target: String) -> String? { paneIcons[String(target.dropFirst(settingsPanePrefix.count))] }

private func installedPaneIDs() -> Set<String> {
  let root = "/System/Library/ExtensionKit/Extensions"
  let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
  var ids = Set<String>()
  for name in names where name.hasSuffix(".appex") {
    let info = URL(fileURLWithPath: "\(root)/\(name)/Contents/Info.plist")
    if let dict = NSDictionary(contentsOf: info), let id = dict["CFBundleIdentifier"] as? String {
      ids.insert(id)
      if dict["CFBundleIcons"] != nil { paneIcons[id] = "\(root)/\(name)" }
    }
  }
  return ids
}
