import AppKit
import Catalog

let snippetTargetPrefix = "foray-snippet:"

/// Text you use again and again, pasted by name or alias. {date} and {time} become today's.
enum Snippets {
  static var all = [Snippet]()
  static var rows: [Command] { all.map { Command($0.name, snippetTargetPrefix + $0.name, aliases: [$0.alias, "snippet", "스니펫", "문구"].compactMap { $0 }.filter { !$0.isEmpty }) } }
  static func text(_ target: String, now: Date = Date()) -> String? {
    guard let found = all.first(where: { snippetTargetPrefix + $0.name == target }) else { return nil }
    return found.text.replacingOccurrences(of: "{date}", with: now.formatted(.iso8601.year().month().day().dateSeparator(.dash)))
      .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
  }
}

/// What a hotkey of its own can open: Foray's commands by their id, snippets, and apps, folders and settings pages by target.
enum Hotkeys {
  static func target(_ id: String) -> String {
    if id.hasPrefix("snippet:") { return snippetTargetPrefix + id.dropFirst(8) }
    return id.hasPrefix("/") || id.hasPrefix("~") || id.hasPrefix(settingsPanePrefix) ? id : actionTargetPrefix + id
  }
  static func id(_ target: String) -> String {
    if target.hasPrefix(snippetTargetPrefix) { return "snippet:" + target.dropFirst(snippetTargetPrefix.count) }
    return target.hasPrefix(actionTargetPrefix) ? String(target.dropFirst(actionTargetPrefix.count)) : target
  }
  static var commands: [Command] { Actions.shared.rows.filter { !$0.name.hasPrefix("Now Playing") && !$0.target.hasPrefix(meetingTargetPrefix) } + Snippets.rows }
  /// Read when the page opens.
  static func others() -> [Command] { apps(korean: true) + settingsPanes() }
  static func name(_ id: String) -> String {
    let t = target(id)
    if t.hasPrefix(snippetTargetPrefix) { return String(t.dropFirst(snippetTargetPrefix.count)) }
    return commands.first { $0.target == t }?.name ?? settingsPanes().first { $0.target == t }?.name ?? ((id as NSString).lastPathComponent as NSString).deletingPathExtension
  }
}
