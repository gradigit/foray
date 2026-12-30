import AppKit
import Catalog
import Foundation

let veilTargetPrefix = "foray-veil:"

/// "veil " asks Veil, if its command is installed, for a floating pane: "veil price of bitcoin".
/// Veil opens a pane it already has that fits, or has an agent make one. Panes it knows are listed below
/// to open or close. Their folders are read only while "veil " is typed.
enum VeilAsk {
  private static let command = NSHomeDirectory() + "/.local/bin/veil"
  private static let panes = URL(fileURLWithPath: NSHomeDirectory() + "/.veil/panes")

  static func query(_ text: String) -> String? {
    guard Companions.veil, text.lowercased().hasPrefix("veil ") else { return nil }
    return String(text.dropFirst(5)).trimmingCharacters(in: .whitespaces)
  }

  static func rows(_ query: String) -> [Command] {
    let known = knownPanes().filter { pane in
      query.isEmpty || (pane.name + " " + pane.about).localizedCaseInsensitiveContains(query)
    }.map { pane in
      Command("\(pane.open ? "Close" : "Open") \(pane.name)\(pane.about.isEmpty ? "" : " — " + pane.about)",
              veilTargetPrefix + (pane.open ? "close:" : "open:") + pane.name)
    }
    return (query.isEmpty ? [] : [Command("Show “\(query)”", veilTargetPrefix + "ask:" + query)]) + known
  }

  static func run(_ target: String) {
    let parts = target.dropFirst(veilTargetPrefix.count).split(separator: ":", maxSplits: 1).map(String.init)
    guard parts.count == 2, FileManager.default.isExecutableFile(atPath: command) else { return NSSound.beep() }
    let veil = Process()
    veil.executableURL = URL(fileURLWithPath: command)
    veil.arguments = parts
    veil.standardOutput = FileHandle.nullDevice
    veil.standardError = FileHandle.nullDevice
    try? veil.run()
  }

  private static func knownPanes() -> [(name: String, about: String, open: Bool)] {
    let folders = (try? FileManager.default.contentsOfDirectory(at: panes, includingPropertiesForKeys: nil)) ?? []
    return folders.compactMap { folder in
      guard let data = try? Data(contentsOf: folder.appendingPathComponent("pane.json")),
            let pane = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
      return (folder.lastPathComponent, pane["about"] as? String ?? "", pane["open"] as? Bool ?? true)
    }.sorted { $0.name < $1.name }
  }
}
