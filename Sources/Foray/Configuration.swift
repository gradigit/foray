import AppKit
import Catalog

struct Configuration {
  let path: String
  let data: Data
  let settings: Settings
  let keys: [(String, Shortcut)]
  let bound: [Command]

  static var activePath: String {
    FileManager.default.fileExists(atPath: "local.json") ? "local.json" : "commands.json"
  }
  init() throws {
    let path = Self.activePath
    try self.init(path: path, data: Data(contentsOf: URL(fileURLWithPath: path)))
  }
  init(path: String, data: Data, creatingPrivateFile: Bool = false) throws {
    self.path = path
    self.data = data
    settings = try JSONDecoder().decode(Settings.self, from: data)
    guard (4...8).contains(settings.rows ?? 8), (40...90).contains(settings.scrim ?? 75) else {
      throw Failure("Choose 4–8 rows and a 40–90% glass shade.")
    }
    let prefix = settings.prefixForSearch
    guard !prefix.contains(where: \.isWhitespace) else {
      throw Failure("The web search prefix must be one word.")
    }
    for template in [settings.primarySearch, settings.secondarySearch] {
      guard template.hasPrefix("https://"), template.contains("{query}"),
        URL(string: template.replacingOccurrences(of: "{query}", with: "x"))?.host != nil
      else { throw Failure("Search URLs need https:// and {query}.") }
    }
    // Only what the file names itself: a default that isn't there is no mistake of yours
    for browser in [settings.commandBrowser, settings.optionBrowser].compactMap({ $0 }) {
      guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) != nil else {
        throw Failure("No app with bundle ID " + browser)
      }
    }
    for folder in settings.projectFolders ?? [] {
      var dir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: (folder as NSString).expandingTildeInPath, isDirectory: &dir),
        dir.boolValue
      else { throw Failure("Project folder not found: " + folder) }
    }
    guard (settings.spotifyClientID ?? "").isEmpty || SpotifyAccount.valid(clientID: settings.spotifyClientID!) else {
      throw Failure("A Spotify Client ID is 32 letters and digits. Copy it from your app on Spotify’s dashboard.")
    }
    try Self.check(settings.agentWords, prefix: prefix)
    let own = (settings.hotkeys ?? [:]).sorted { $0.key < $1.key }
    bound = settings.commands.filter { $0.key != nil } + own.map { Command($0.key, Hotkeys.target($0.key)) }
    keys = try ([settings.toggle] + settings.commands.compactMap(\.key) + own.map(\.value)).map { ($0, try Shortcut($0)) }
    guard Set(keys.map { $0.1 }).count == keys.count else { throw Failure("Duplicate shortcut") }
    var seen = Set<String>()
    for command in settings.commands {
      for a in command.aliases ?? [] {
        guard !a.isEmpty, seen.insert(a.lowercased()).inserted else {
          throw Failure("Duplicate or empty alias")
        }
        guard !command.template || a.lowercased() != prefix.lowercased() else {
          throw Failure("The web search prefix \(prefix) is also a quicklink alias.")
        }
        guard !command.template
          || !settings.agentWords.contains(where: { [$0.word, $0.resume, $0.ask].contains(a.lowercased()) })
        else { throw Failure("\(a) is both an agent word and a quicklink alias.") }
      }
      if command.template {
        guard !command.name.isEmpty, let aliases = command.aliases, !aliases.isEmpty,
          aliases.allSatisfy({
            !$0.contains(where: { $0.isWhitespace }) && !$0.hasPrefix("/") && !$0.hasPrefix("?")
          }),
          command.resolve("check")?.url != nil
        else { throw Failure("Invalid quicklink template") }
      } else {
        guard !command.name.isEmpty, let url = command.url,
          !url.isFileURL || (creatingPrivateFile && command.target == "local.json")
            || FileManager.default.fileExists(atPath: url.path)
        else { throw Failure("Check target for " + command.name) }
      }
    }
    try Self.check(settings.snippets ?? [], seen.union(settings.agentWords.flatMap { [$0.word, $0.resume, $0.ask ?? ""] }.map { $0.lowercased() }))
  }
  private static func check(_ snippets: [Snippet], _ taken: Set<String>) throws {
    var names = Set<String>(), aliases = taken
    for s in snippets {
      guard !s.name.trimmingCharacters(in: .whitespaces).isEmpty, !s.text.isEmpty else { throw Failure("A snippet needs a name and a text.") }
      guard names.insert(s.name.lowercased()).inserted else { throw Failure("Two snippets are called \(s.name).") }
      if let a = s.alias, !a.isEmpty {
        guard !a.contains(where: \.isWhitespace) else { throw Failure("A snippet’s alias must be one word.") }
        guard aliases.insert(a.lowercased()).inserted else { throw Failure("The alias \(a) is already in use.") }
      }
    }
  }
  /// Start and resume words are typed before or after a project, so each must be one distinct word.
  private static func check(_ words: [AgentWord], prefix: String) throws {
    var seen: Set<String> = [prefix.lowercased()]
    for w in words {
      for word in [w.word, w.resume] + (w.ask.flatMap { $0.isEmpty ? nil : [$0] } ?? []) {
        guard !word.isEmpty, !word.contains(where: \.isWhitespace) else {
          throw Failure("Agent words must be one word each: check \(w.name.isEmpty ? w.word : w.name).")
        }
        guard seen.insert(word.lowercased()).inserted else {
          throw Failure("The agent word \(word) is already in use.")
        }
      }
      guard !w.name.isEmpty, !w.continueLast.isEmpty,
        ![w.name, w.continueLast, w.command ?? "-", w.resumeCommand ?? "-"].contains(where: {
          $0.isEmpty || $0.contains(where: \.isNewline)
        })
      else { throw Failure("The agent \(w.word) needs a name and one-line commands.") }
    }
  }
  func save(
    over base: Configuration,
    in directory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  ) throws {
    let url = directory.appendingPathComponent("local.json")
    let active = FileManager.default.fileExists(atPath: url.path) ? "local.json" : "commands.json"
    guard path == "local.json", active == base.path,
      try Data(contentsOf: directory.appendingPathComponent(base.path)) == base.data
    else {
      throw Failure("Settings changed on disk. Reload before saving.")
    }
    if path != base.path {
      try data.write(to: url, options: .withoutOverwriting)
    } else {
      try data.write(to: url, options: .atomic)
    }
  }
}

final class PathWatch {
  private let paths: [String]
  private var sources = [DispatchSourceFileSystemObject]()
  private var pending: DispatchWorkItem?
  private let reload: () -> Void

  init(_ paths: [String], reload: @escaping () -> Void) {
    self.paths = paths
    self.reload = reload
    arm()
  }

  // Watch both file writes and directory renames from atomic saves.
  private func arm() {
    sources.forEach { $0.cancel() }
    sources.removeAll()
    for path in paths {
      // Watch the nearest existing parent until a missing folder is created.
      var target = path
      var fd = Darwin.open(target, O_EVTONLY)
      while fd < 0 && errno == ENOENT && target.hasPrefix("/") && target != "/" {
        target = (target as NSString).deletingLastPathComponent
        fd = Darwin.open(target, O_EVTONLY)
      }
      guard fd >= 0 else { continue }
      let descriptor = fd
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd,
        eventMask: [.write, .delete, .rename], queue: .main)
      source.setCancelHandler { close(descriptor) }
      source.setEventHandler { [weak self] in
        guard let self else { return }
        self.pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
          self?.arm()
          self?.reload()
        }
        self.pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
      }
      source.activate()
      sources.append(source)
    }
  }
  deinit { sources.forEach { $0.cancel() } }
}
