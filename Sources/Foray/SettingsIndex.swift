import Catalog
import Foundation

enum Pane: String, CaseIterable, Identifiable {
  case general = "General"
  case appearance = "Appearance"
  case search = "Search"
  case links = "Links and keys"
  case web = "Web"
  case projects = "Projects and agents"
  case files = "Files"
  case permissions = "Permissions"
  case file = "Settings file"
  var id: Self { self }
  var icon: String {
    switch self {
    case .general: return "gearshape"
    case .appearance: return "circle.lefthalf.filled"
    case .search: return "text.magnifyingglass"
    case .links: return "link"
    case .web: return "globe"
    case .projects: return "square.stack.3d.up"
    case .files: return "folder"
    case .permissions: return "hand.raised"
    case .file: return "curlybraces"
    }
  }
}

/// One row of the window. The rows take their words from here and so does the search, so neither can miss one.
struct Setting {
  let id: String
  let pane: Pane
  let title: String
  var detail: String?
  /// Its key in local.json, and what else people call it.
  var key: String?
  var words = ""

  static let toggle = Setting(id: "toggle", pane: .general, title: "Show or hide Foray", key: "toggle", words: "hotkey shortcut open launcher keyboard")
  static let login = Setting(id: "login", pane: .general, title: "Open at login", words: "launch start startup")
  static let updates = Setting(id: "updates", pane: .general, title: "Updates", words: "version new check github download install")
  static let around = Setting(id: "around", pane: .general, title: "Getting around", words: "keys help shortcuts launcher result number")
  static let welcome = Setting(id: "welcome", pane: .general, title: "Show the welcome again", detail: "The first minute with Foray, from the start.", words: "first run onboarding tour")

  static var theme: Setting { Setting(id: "theme", pane: .appearance, title: "Theme", key: "theme", words: "look colour color dark light skin " + Theme.all.map(\.name).joined(separator: " ")) }
  static let ownTheme = Setting(id: "ownTheme", pane: .appearance, title: "Make your own theme", words: "agent design create new custom folder claude codex")
  static let rows = Setting(id: "rows", pane: .appearance, title: "Visible results", detail: "How tall the launcher can get.", key: "rows", words: "height size number lines")
  static let animations = Setting(id: "animations", pane: .appearance, title: "Spring selection", detail: "Reduce Motion in System Settings wins over this.", key: "animations", words: "animation motion bounce")
  static let glossy = Setting(id: "glossy", pane: .appearance, title: "Glass finish", detail: "System follows light and dark. Dark gloss is always dark.", key: "glossy", words: "classic gloss material transparent")
  static let scrim = Setting(id: "scrim", pane: .appearance, title: "Black overlay", detail: "How dark the glass is.", key: "scrim", words: "classic shade darkness opacity")

  static let adaptive = Setting(id: "adaptive", pane: .search, title: "Learn from what you open", detail: "Scores stay on this Mac and fade over about a week, with the first four letters you typed before each pick.", key: "adaptive", words: "ranking history adaptive order")
  static let korean = Setting(id: "korean", pane: .search, title: "Match Korean and English layouts", detail: "Finds Slack for 님. Exact names and aliases still come first.", key: "korean", words: "한글 한국어 dubeolsik keyboard hangul")
  static let features = Setting(id: "features", pane: .search, title: "What Foray can do", key: "disabledFeatures", words: "features commands turn off disable")
  static let excluded = Setting(id: "excluded", pane: .search, title: "Leave out these apps", detail: "Exact names, with commas between. A quicklink to one still works.", key: "excludedApps", words: "exclude hide applications")
  static let measure = Setting(id: "measure", pane: .search, title: "Speed", detail: "1,000 fixed searches in your own list, without the drawing.", words: "performance benchmark measure ranking")
  static let reset = Setting(id: "reset", pane: .search, title: "Forget what it learned", detail: "Starts the ranking over.", words: "reset clear history ranking")

  static let links = Setting(id: "links", pane: .links, title: "Quicklinks and hotkeys", key: "commands", words: "commands alias shortcut add url app folder")

  static let prefix = Setting(id: "searchPrefix", pane: .web, title: "Search prefix", detail: "Type it, a space, then what you want to find.", key: "searchPrefix", words: "google")
  static let searchURL = Setting(id: "searchURL", pane: .web, title: "Search with ↩", detail: "{query} is where your words go.", key: "searchURL", words: "engine google url")
  static let altURL = Setting(id: "altSearchURL", pane: .web, title: "Search with ⌥↩", key: "altSearchURL", words: "second engine duckduckgo url option")
  static let fallback = Setting(id: "webFallback", pane: .web, title: "Offer a web search below every list", key: "webFallback", words: "fallback google")
  static let commandBrowser = Setting(id: "commandBrowser", pane: .web, title: "⌘↩ opens in", detail: "An app’s bundle ID, such as com.google.Chrome.", key: "commandBrowser", words: "browser chrome command")
  static let optionBrowser = Setting(id: "optionBrowser", pane: .web, title: "⌥↩ opens websites in", key: "optionBrowser", words: "browser safari option")

  static let projectFolders = Setting(id: "projectFolders", pane: .projects, title: "Project folders", detail: "Each folder inside these is a project. Commas between.", key: "projectFolders", words: "repo code root")
  static let suffix = Setting(id: "tempSuffix", pane: .projects, title: "Temporary folders end in", detail: "Folders in your home folder with this ending, such as ai-temp, are projects too.", key: "tempSuffix", words: "suffix temp")
  static let agents = Setting(id: "agents", pane: .projects, title: "Agents", key: "agents", words: "claude codex resume continue word coding ghostty terminal")

  static let folders = Setting(id: "folders", pane: .files, title: "Search folders", key: "folders", words: "directory documents downloads / ?")
  static let extensions = Setting(id: "documentExtensions", pane: .files, title: "Documents for ?", detail: "File endings, with commas between. Everything else is under /.", key: "documentExtensions", words: "extensions markdown html type")
  static let ignored = Setting(id: "ignoredFiles", pane: .files, title: "Never show", detail: "File names, with commas between.", key: "ignoredFiles", words: "ignore hide files")

  static let permissions = Setting(id: "permissions", pane: .permissions, title: "Permissions", words: "accessibility automation privacy allow lid closed awake paste")
  static let file = Setting(id: "file", pane: .file, title: "local.json", detail: "Everything in this window, in one text file.", words: "json edit textedit finder config advanced configuration")
  static let agent = Setting(id: "agent", pane: .file, title: "Let an agent do it", words: "claude code codex instructions copy ai")
  static let guide = Setting(id: "guide", pane: .file, title: "Guide", detail: "What Foray can do, on GitHub.", words: "help readme documentation manual")

  static var all: [Setting] { [
    toggle, login, updates, around, welcome, theme, ownTheme, rows, animations, glossy, scrim, adaptive, korean, features, excluded, measure, reset, links,
    prefix, searchURL, altURL, fallback, commandBrowser, optionBrowser, projectFolders, suffix, agents, folders, extensions, ignored, permissions,
    file, agent, guide,
  ] }
  static func feature(_ f: Feature) -> Setting { Setting(id: "feature." + f.rawValue, pane: .search, title: f.title, words: "feature " + f.rawValue) }

  /// Every word has to start one of the setting's words. Titles come before other mentions.
  static func find(_ query: String, in draft: SettingsDraft) -> [Hit] {
    func words(_ s: String) -> [String] {
      s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .split { !$0.isLetter && !$0.isNumber && !"/?⌘⌥↩".contains($0) }.map(String.init)
    }
    let wanted = words(query)
    guard !wanted.isEmpty else { return [] }
    func has(_ text: String) -> Bool {
      let all = words(text)
      return wanted.allSatisfy { w in all.contains { $0.hasPrefix(w) } }
    }
    let classic = draft.theme == Theme.classic.id
    let shown = (all + Feature.allCases.map(feature)).filter {
      switch $0.id {
      case glossy.id: return classic
      case scrim.id: return classic && draft.glossy
      case animations.id: return !classic || draft.glossy
      default: return true
      }
    }
    let titles = shown.filter { has($0.title) }
    let mentions = shown.filter { s in !has(s.title) && has([s.title, s.detail ?? "", s.words, s.key ?? "", s.pane.rawValue].joined(separator: " ")) }
    return (titles + mentions).map { Hit(id: $0.id, page: $0.pane, title: $0.title) }
      + draft.commands.filter { has($0.name + " " + $0.aliases) }.map { Hit(id: $0.row, page: .links, title: $0.name) }
      + draft.agents.filter { has($0.word.name + " " + $0.word.word) }.map { Hit(id: $0.row, page: .projects, title: $0.word.name) }
  }
}

struct Hit: Identifiable, Equatable {
  let id: String
  let page: Pane
  let title: String
}
