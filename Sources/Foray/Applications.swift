import Catalog
import Foundation

let applicationFolders = [
  "/Applications", "/Applications/Utilities", "/System/Applications",
  "/System/Applications/Utilities", "~/Applications", "~/Applications/Utilities",
  // Browser-installed web apps (Chrome "Install page as app", etc.).
  "~/Applications/Chrome Apps.localized", "~/Applications/Chromium Apps.localized",
  "~/Applications/Edge Apps.localized", "~/Applications/Brave Browser Apps.localized",
  "/System/Library/CoreServices/Applications",
].map { ($0 as NSString).expandingTildeInPath }

func apps(in folders: [String] = applicationFolders) -> [Command] {
  let names = [
    "ChatGPT": ["codex"], "System Settings": ["preferences", "system preferences"],
    "Calendar": ["ical"], "Visual Studio Code": ["vscode"], "Activity Monitor": ["task manager"],
  ]
  let finder = Command("Finder", "/System/Library/CoreServices/Finder.app")
  return
    ([finder]
    + folders.flatMap { path -> [Command] in
      return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter {
        !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".app")
      }.map {
        let title = String($0.dropLast(4))
        return Command(title, path + "/" + $0, aliases: names[title])
      }
    }).sorted { $0.name < $1.name }
}

// Arm before scanning so an installation concurrent with startup is observed.
final class ApplicationWatch {
  private var watch: PathWatch?
  private let queue = DispatchQueue(label: "local.foray.applications", qos: .utility)
  private let folders: [String]
  private var targets: [String]
  private let changed: ([Command]) -> Void

  init(
    _ initial: [Command], folders: [String] = applicationFolders,
    changed: @escaping ([Command]) -> Void
  ) {
    self.folders = folders
    targets = initial.map(\.target)
    self.changed = changed
    watch = PathWatch(folders) { [weak self] in self?.scan() }
    scan()
  }

  private func scan() {
    queue.async { [weak self, folders] in
      let entries = apps(in: folders)
      let next = entries.map(\.target)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.targets != next else { return }
        self.targets = next
        self.changed(entries)
      }
    }
  }
}
