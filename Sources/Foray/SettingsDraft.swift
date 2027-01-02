import Catalog
import Foundation

let settingsTarget = "foray://preferences"

struct CommandEdit: Identifiable, Equatable {
  var id = UUID()
  var original: Int?
  var name = ""
  var target = ""
  var aliases = ""
  var key = ""
}

struct AgentEdit: Identifiable, Equatable {
  var id = UUID()
  var original: Int?
  var word = AgentWord(word: "", name: "", resume: "", continueLast: "")
}

struct SnippetEdit: Identifiable, Equatable {
  var id = UUID()
  var original: Int?
  var name = "", alias = "", text = ""
}

struct SettingsDraft: Equatable {
  var toggle: String
  var theme: String
  var adaptive, korean, glossy, animations: Bool
  var rows, scrim: Int
  var excluded, extensions, ignored: String
  var folders: [String]
  var commands: [CommandEdit]
  var searchPrefix, searchURL, altSearchURL, commandBrowser, optionBrowser: String
  var webFallback: Bool
  var projectFolders, tempSuffix: String
  var disabledFeatures: Set<String>
  var agents: [AgentEdit]
  var hotkeys: [String: String]
  var snippets: [SnippetEdit]
  var screenshots: String
  var findFiles: Bool
  var spotifyClientID: String

  init(_ source: Configuration) {
    let s = source.settings
    toggle = s.toggle
    theme = s.theme ?? Theme.classic.id
    adaptive = s.adaptive ?? true
    korean = s.korean ?? true
    glossy = s.glossy ?? false
    animations = s.animations ?? true
    rows = s.rows ?? 8
    scrim = s.scrim ?? 75
    excluded = (s.excludedApps ?? []).joined(separator: ", ")
    extensions = (s.documentExtensions ?? Settings.defaultExtensions).joined(separator: ", ")
    ignored = (s.ignoredFiles ?? []).joined(separator: ", ")
    folders = s.folders
    searchPrefix = s.prefixForSearch
    searchURL = s.primarySearch
    altSearchURL = s.secondarySearch
    commandBrowser = s.commandBrowserID
    optionBrowser = s.optionBrowserID
    webFallback = s.webFallback ?? true
    projectFolders = s.projectRoots.joined(separator: ", ")
    tempSuffix = s.temporarySuffix
    disabledFeatures = Set(s.disabledFeatures ?? [])
    agents = s.agentWords.enumerated().map { AgentEdit(original: s.agents == nil ? nil : $0, word: $1) }
    hotkeys = s.hotkeys ?? [:]
    snippets = (s.snippets ?? []).enumerated().map { SnippetEdit(original: $0, name: $1.name, alias: $1.alias ?? "", text: $1.text) }
    screenshots = s.screenshotsFolder ?? ""
    findFiles = s.findFiles ?? false
    spotifyClientID = s.spotifyClientID ?? ""
    commands = s.commands.enumerated().map { i, command in
      CommandEdit(
        original: i, name: command.name, target: command.target,
        aliases: (command.aliases ?? []).joined(separator: ", "), key: command.key ?? "")
    }
  }

  /// The same rows keep their identity when the file is read again, so an open editor or a focused row stays put.
  func keepingRows(of old: SettingsDraft) -> SettingsDraft {
    func match<T: Identifiable>(_ new: [T], _ old: [T], _ same: [(T, T) -> Bool]) -> [T.ID?] {
      var free = old
      var ids = [T.ID?](repeating: nil, count: new.count)
      for test in same {
        for i in new.indices where ids[i] == nil {
          if let at = free.firstIndex(where: { test($0, new[i]) }) { ids[i] = free.remove(at: at).id }
        }
      }
      return ids
    }
    var out = self
    for (i, id) in match(commands, old.commands, [{ $0.name == $1.name && $0.target == $1.target }, { $0.name == $1.name }, { $0.target == $1.target }]).enumerated() {
      if let id { out.commands[i].id = id }
    }
    for (i, id) in match(agents, old.agents, [{ $0.word.word == $1.word.word }, { $0.word.name == $1.word.name }]).enumerated() {
      if let id { out.agents[i].id = id }
    }
    for (i, id) in match(snippets, old.snippets, [{ $0.name == $1.name }, { $0.text == $1.text }]).enumerated() {
      if let id { out.snippets[i].id = id }
    }
    return out
  }

  static func list(_ value: String) -> [String] {
    value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
  }

  // Overlay edits on the original objects so future agent-defined keys survive.
  func proposal(from base: Configuration) throws -> Configuration {
    typealias Object = [String: Any]
    guard var root = try JSONSerialization.jsonObject(with: base.data) as? Object,
      let original = root["commands"] as? [Object]
    else { throw Failure("Invalid configuration.") }
    let prior = SettingsDraft(base)
    root["toggle"] = toggle
    if theme != prior.theme { root["theme"] = theme }
    root["adaptive"] = adaptive
    root["korean"] = korean
    root["glossy"] = glossy
    root["animations"] = animations
    root["rows"] = rows
    root["scrim"] = scrim
    if excluded != prior.excluded { root["excludedApps"] = Self.list(excluded) }
    if extensions != prior.extensions {
      root["documentExtensions"] = Self.list(extensions).map {
        $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
      }
    }
    if ignored != prior.ignored { root["ignoredFiles"] = Self.list(ignored) }
    root["folders"] = folders
    if findFiles != prior.findFiles { root["findFiles"] = findFiles }
    // Write web and project keys only when changed, so defaults can evolve.
    func trimmed(_ v: String) -> String { v.trimmingCharacters(in: .whitespacesAndNewlines) }
    if searchPrefix != prior.searchPrefix { root["searchPrefix"] = trimmed(searchPrefix) }
    if searchURL != prior.searchURL { root["searchURL"] = trimmed(searchURL) }
    if altSearchURL != prior.altSearchURL { root["altSearchURL"] = trimmed(altSearchURL) }
    if commandBrowser != prior.commandBrowser { root["commandBrowser"] = trimmed(commandBrowser) }
    if optionBrowser != prior.optionBrowser { root["optionBrowser"] = trimmed(optionBrowser) }
    if webFallback != prior.webFallback { root["webFallback"] = webFallback }
    if projectFolders != prior.projectFolders { root["projectFolders"] = Self.list(projectFolders) }
    if tempSuffix != prior.tempSuffix { root["tempSuffix"] = trimmed(tempSuffix) }
    if disabledFeatures != prior.disabledFeatures { root["disabledFeatures"] = disabledFeatures.sorted() }
    if agents.map(\.word) != prior.agents.map(\.word) {
      let old = root["agents"] as? [Object] ?? []
      root["agents"] = agents.map { edit -> Object in
        let w = edit.word
        var out = edit.original.flatMap { old.indices.contains($0) ? old[$0] : nil } ?? [:]
        out["word"] = trimmed(w.word)
        out["name"] = trimmed(w.name)
        out["resume"] = trimmed(w.resume)
        out["continue"] = trimmed(w.continueLast)
        out["command"] = w.command
        out["resumeCommand"] = w.resumeCommand
        out["ask"] = w.ask.map(trimmed).flatMap { $0.isEmpty ? nil : $0 }
        return out
      }
    }
    if spotifyClientID != prior.spotifyClientID { root["spotifyClientID"] = trimmed(spotifyClientID).isEmpty ? nil : trimmed(spotifyClientID) }
    if hotkeys != prior.hotkeys { root["hotkeys"] = hotkeys.isEmpty ? nil : hotkeys }
    if screenshots != prior.screenshots { root["screenshotsFolder"] = trimmed(screenshots).isEmpty ? nil : trimmed(screenshots) }
    if snippets.map({ [$0.name, $0.alias, $0.text] }) != prior.snippets.map({ [$0.name, $0.alias, $0.text] }) {
      let old = root["snippets"] as? [Object] ?? []
      root["snippets"] = snippets.map { edit -> Object in
        var out = edit.original.flatMap { old.indices.contains($0) ? old[$0] : nil } ?? [:]
        out["name"] = trimmed(edit.name)
        out["alias"] = trimmed(edit.alias).isEmpty ? nil : trimmed(edit.alias)
        out["text"] = edit.text
        return out
      }
    }
    root["commands"] = try commands.map { edit -> Object in
      var object = edit.original.map { original[$0] } ?? [:]
      let title = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty else { throw Failure("Every quicklink needs a name.") }
      object["name"] = title
      object["target"] = edit.target
      if edit.target == "commands.json"
        && edit.original.map({
          prior.commands[$0].target == "commands.json"
            && prior.commands[$0].name == "Edit launcher settings"
        }) == true
      {
        object["target"] = "local.json"
      }
      if edit.original.map({ prior.commands[$0].aliases }) != edit.aliases {
        object["aliases"] = Self.list(edit.aliases)
      }
      object["key"] = edit.key.isEmpty ? nil : edit.key
      return object
    }
    var data = try JSONSerialization.data(
      withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    data.append(10)
    return try Configuration(
      path: "local.json", data: data, creatingPrivateFile: base.path == "commands.json")
  }
}
