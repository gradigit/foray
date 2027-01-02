import Foundation

public struct Settings: Decodable {
  public let korean: Bool?
  public let animations: Bool?
  public let scrim: Int?
  public let rows: Int?
  public let excludedApps: [String]?
  public let documentExtensions: [String]?
  public let ignoredFiles: [String]?
  public static let defaultExtensions = ["md", "markdown", "html", "htm", "mdx"]
  public let adaptive: Bool?
  public let glossy: Bool?
  /// The look of the whole app: a Theme id. None is Classic.
  public let theme: String?
  public let toggle: String
  public let folders: [String]
  public let commands: [Command]
  // Web: search prefix, engines ({query} templates) and browsers for ⌘↩ / ⌥↩.
  public let searchPrefix: String?
  public let searchURL: String?
  public let altSearchURL: String?
  public let webFallback: Bool?
  public let commandBrowser: String?
  public let optionBrowser: String?
  // Projects: roots whose child folders are projects, plus home folders ending in tempSuffix.
  public let projectFolders: [String]?
  public let tempSuffix: String?
  /// Feature groups turned off in Settings (Feature raw values).
  public let disabledFeatures: [String]?
  /// Lid-closed awake switches itself off below this battery percentage.
  public let lidAwakeMinBattery: Int?
  /// Ready Claude sessions kept parked for the ai-temp folder (default 1).
  public let warmAgentCount: Int?
  /// The words that start a coding agent in a project ("ccy term").
  public let agents: [AgentWord]?
  /// Hotkeys by what they open: a command's id ("mute"), "snippet:Name", an app's path or a settings page's address.
  public let hotkeys: [String: String]?
  public let snippets: [Snippet]?
  /// Where the Screenshots row goes. None: where macOS saves them, or a folder called Screenshots in there.
  public let screenshotsFolder: String?
  /// Find every file in the home folder by name.
  public let findFiles: Bool?
  /// The app each person registers at Spotify for "sp ". Not a secret.
  public let spotifyClientID: String?
}

/// Text that is pasted by name.
public struct Snippet: Codable, Equatable {
  public var name: String
  public var alias: String?
  public var text: String
  public init(name: String, alias: String? = nil, text: String) { (self.name, self.alias, self.text) = (name, alias, text) }
}

/// One coding agent: `word` starts it, `resume` and `continue` are its other two commands. Each is typed
/// into a new Ghostty tab, so shell aliases work. The two words run as they are unless `command` or
/// `resumeCommand` says what to type instead ("clauder" → `claude --resume`).
public struct AgentWord: Codable, Equatable {
  public var word: String
  public var name: String
  public var resume: String
  public var continueLast: String
  public var command: String?
  public var resumeCommand: String?
  /// Typed before a question, sends it to this agent in the background ("ask why is the sky blue").
  public var ask: String?
  enum CodingKeys: String, CodingKey {
    case word, name, resume, command, resumeCommand, ask
    case continueLast = "continue"
  }
  public init(
    word: String, name: String, resume: String, continueLast: String, command: String? = nil,
    resumeCommand: String? = nil, ask: String? = nil
  ) {
    (self.word, self.name, self.resume, self.continueLast) = (word, name, resume, continueLast)
    (self.command, self.resumeCommand, self.ask) = (command, resumeCommand, ask)
  }
  public static let defaults = [
    AgentWord(
      word: "claude", name: "Claude", resume: "clauder", continueLast: "claude --continue",
      resumeCommand: "claude --resume", ask: "ask"),
    AgentWord(
      word: "codex", name: "Codex", resume: "codexr", continueLast: "codex resume --last",
      resumeCommand: "codex resume"),
  ]
}

extension Settings {
  public var prefixForSearch: String { searchPrefix ?? "g" }
  public var primarySearch: String { searchURL ?? "https://www.google.com/search?q={query}" }
  public var secondarySearch: String { altSearchURL ?? "https://duckduckgo.com/?q={query}" }
  public var commandBrowserID: String { commandBrowser ?? "com.google.Chrome" }
  public var optionBrowserID: String { optionBrowser ?? "com.apple.Safari" }
  public var projectRoots: [String] { projectFolders ?? ["~/Projects"] }
  public var temporarySuffix: String { tempSuffix ?? "-temp" }
  public var agentWords: [AgentWord] { agents ?? AgentWord.defaults }
}
public struct Command: Decodable {
  public let name: String
  public let target: String
  public let aliases: [String]?
  public let key: String?
  public init(_ name: String, _ target: String, aliases: [String]? = nil) {
    self.name = name
    self.target = target
    self.aliases = aliases
    key = nil
  }
  public var template: Bool { target.contains("{query}") }

  // Only substitute into one HTTPS query parameter. The host stays fixed.
  public func resolve(_ argument: String) -> Command? {
    let text = argument.trimmingCharacters(in: .whitespacesAndNewlines)
    guard template, !text.isEmpty, target.hasPrefix("https://"),
      target.components(separatedBy: "{query}").count == 2,
      let parts = URLComponents(string: target.replacingOccurrences(of: "{query}", with: "test")),
      parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
      let question = target.firstIndex(of: "?"),
      target[question...].split(separator: "#", omittingEmptySubsequences: false).first?
        .contains("={query}") == true,
      let encoded = text.addingPercentEncoding(
        withAllowedCharacters:
          CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))
    else { return nil }
    return Command(name, target.replacingOccurrences(of: "{query}", with: encoded))
  }

  public var url: URL? {
    guard !template else { return nil }
    if target.hasPrefix("https://") {
      guard let url = URL(string: target), url.host != nil else { return nil }
      return url
    }
    if target.hasPrefix("x-apple.systempreferences:") { return URL(string: target) }
    guard !target.contains("://"), !target.isEmpty else { return nil }
    return URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
  }
}

public func files(
  in folders: [String], documents: Bool,
  extensions: [String] = Settings.defaultExtensions, ignoring: [String] = []
) -> [Command] {
  let excluded = Set(ignoring.map { $0.lowercased() })
  let types = Set(extensions.map { $0.lowercased() })
  let fm = FileManager.default
  var result = [Command]()
  for folder in folders {
    let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
    let entries =
      (try? fm.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    for url in entries {
      guard !excluded.contains(url.lastPathComponent.lowercased()) else { continue }
      let doc = types.contains(url.pathExtension.lowercased())
      if doc == documents { result.append(Command(url.lastPathComponent, url.path)) }
    }
  }
  return result.sorted { $0.name < $1.name }
}

extension Command {
  /// The alias that explains why this row matched `text`, when its name alone does not.
  /// Used to show e.g. "menu bar" beside Control Center.
  public func matchedAlias(for text: String) -> String? {
    func fold(_ s: String) -> String {
      s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .replacingOccurrences(of: "-", with: " ")
    }
    let query = fold(text).trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty, !template, let aliases, !fold(name).contains(query) else { return nil }
    let words = fold(name).split(separator: " ")
    if words.contains(where: { $0.hasPrefix(query) }) { return nil }
    return aliases.first { fold($0).hasPrefix(query) }
      ?? aliases.first { fold($0).split(separator: " ").contains { $0.hasPrefix(query) } }
      ?? aliases.first { fold($0).contains(query) }
  }
}
