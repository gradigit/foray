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

/// What an app calls itself in Korean: 계산기, 캘린더. Read once for each app.
private func koreanNames(_ app: String) -> [String] {
  if let known = namesLock.withLock({ namesRead[app] }) { return known }
  let names: [String] = autoreleasepool {
    let folder = app + "/Contents/Resources/"
    let words = NSDictionary(contentsOfFile: folder + "InfoPlist.loctable")?["ko"] as? [String: Any]
      ?? NSDictionary(contentsOfFile: folder + "ko.lproj/InfoPlist.strings") as? [String: Any]
    let found = ["CFBundleDisplayName", "CFBundleName"].compactMap { words?[$0] as? String }
      .filter { $0.unicodeScalars.contains { (0xac00...0xd7a3).contains($0.value) } }
    return found.count > 1 && found[0] == found[1] ? [found[0]] : found
  }
  namesLock.withLock { namesRead[app] = names }
  return names
}
private var namesRead = [String: [String]]()
private let namesLock = NSLock()

func apps(in folders: [String] = applicationFolders, korean: Bool = false) -> [Command] {
  let names = [
    "ChatGPT": ["codex"], "System Settings": ["preferences", "system preferences"],
    "Calendar": ["ical"], "Visual Studio Code": ["vscode"], "Activity Monitor": ["task manager"],
  ]
  let finder = Command("Finder", "/System/Library/CoreServices/Finder.app", aliases: Korean.apps["Finder"])
  return
    ([finder]
    + folders.flatMap { path -> [Command] in
      return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter {
        !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".app")
      }.map {
        let title = String($0.dropLast(4))
        let target = path + "/" + $0
        return Command(title, target, aliases: Korean.add(korean ? koreanNames(target) : nil, to: Korean.add(Korean.apps[title], to: names[title])))
      }
    }).sorted { $0.name < $1.name }
}

// Arm before scanning so an installation concurrent with startup is observed.
final class ApplicationWatch {
  private var watch: PathWatch?
  private let queue = DispatchQueue(label: "local.foray.applications", qos: .utility)
  private let folders: [String]
  private var known: [[String]]
  private let changed: ([Command]) -> Void

  init(
    _ initial: [Command], folders: [String] = applicationFolders,
    changed: @escaping ([Command]) -> Void
  ) {
    self.folders = folders
    known = initial.map(Self.key)
    self.changed = changed
    watch = PathWatch(folders) { [weak self] in self?.scan() }
    scan()
  }

  private static func key(_ app: Command) -> [String] { [app.target] + (app.aliases ?? []) }
  private func scan() {
    queue.async { [weak self, folders] in
      let entries = apps(in: folders, korean: true)
      let next = entries.map(Self.key)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.known != next else { return }
        self.known = next
        self.changed(entries)
      }
    }
  }
}
