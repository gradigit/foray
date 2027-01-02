import Carbon
import Catalog
import ServiceManagement
import SwiftUI

/// One text field's way in and out of the settings.
struct TextSetting {
  let setting: Setting
  let get: (SettingsDraft) -> String
  let set: (inout SettingsDraft, String) -> Void
  init(_ setting: Setting, _ path: WritableKeyPath<SettingsDraft, String>) {
    self.setting = setting
    get = { $0[keyPath: path] }
    set = { $0[keyPath: path] = $1 }
  }
}

/// A shortcut that was recorded but not written, because something else uses it.
struct Clash: Equatable {
  enum Way { case move, anyway, none }
  let row, shortcut, why: String
  let way: Way
}

/// Something changed local.json from outside: what, for the banner.
struct Outside: Equatable {
  let changes: [String]
  let entry: UUID
}

/// Every change is written at once, or not at all with the reason beside its row (`refusals`).
final class PreferencesModel: ObservableObject {
  struct Entry {
    let id = UUID()
    let row, what: String
    let before: Configuration
    var at = Date()
  }
  static let toggleRow = Setting.toggle.id
  static func hotkeyRow(_ id: String) -> String { "hotkey." + id }
  private static func hotkey(_ row: String) -> String? { row.hasPrefix("hotkey.") ? String(row.dropFirst(7)) : nil }

  /// Turning the page leaves its fields, so what was typed there is written.
  @Published var pane: Pane = .general { didSet { if pane != oldValue { commitAll() } } }
  /// The row a search jumped to. It is scrolled to and outlined for a moment.
  @Published var spot: String?
  @Published var query = ""
  @Published private(set) var findNow = 0
  @Published private(set) var draft: SettingsDraft
  @Published private(set) var baseline: Configuration
  /// What is in text fields and not written yet, by setting.
  @Published private(set) var typed = [String: String]()
  @Published private(set) var refusals = [String: String]()
  @Published private(set) var history = [Entry]()
  @Published private(set) var outside: Outside?
  /// Why the file on disk can't be used, while the last good settings stay on.
  @Published private(set) var broken: String?
  @Published private(set) var clash: Clash?
  @Published private(set) var notice = "Changes are saved as you make them"
  @Published var login = SMAppService.mainApp.status

  private let apply: (Configuration, Configuration) throws -> Void
  let clearHistory: () -> Void
  let performance: () -> String
  private let read: () throws -> Configuration
  private let systemUses: (String) -> String?
  private var open = [String: TextSetting]()

  init(
    _ config: Configuration, apply: @escaping (Configuration, Configuration) throws -> Void,
    clearHistory: @escaping () -> Void, performance: @escaping () -> String,
    read: @escaping () throws -> Configuration = { try Configuration() },
    systemUses: @escaping (String) -> String? = { MacShortcuts.note($0) }
  ) {
    self.apply = apply
    self.clearHistory = clearHistory
    self.performance = performance
    self.read = read
    self.systemUses = systemUses
    baseline = config
    draft = SettingsDraft(config)
  }

  // MARK: Changing

  func say(_ text: String) {
    notice = text
    AccessibilityNotification.Announcement(text).post()
  }

  /// Checks, writes and applies one change. Returns why it could not, and then nothing was written.
  @discardableResult
  func change(_ row: String, _ what: String, _ edit: (inout SettingsDraft) -> Void) -> String? {
    do {
      do { try write(row, what, edit) } catch {
        // The file may have moved on under us. Take what is there, then make this change on top of it.
        let now: Configuration
        do { now = try read() } catch {
          refused(error)
          throw Failure("Fix local.json first. " + (broken ?? ""))
        }
        guard now.data != baseline.data || now.path != baseline.path else { throw error }
        external(now)
        try write(row, what, edit)
      }
      refusals[row] = nil
      return nil
    } catch {
      let why = Self.reason(error)
      refusals[row] = why
      AccessibilityNotification.Announcement(why).post()
      return why
    }
  }
  private func write(_ row: String, _ what: String, _ edit: (inout SettingsDraft) -> Void) throws {
    var next = draft
    edit(&next)
    guard next != draft else { return }
    let made = try next.proposal(from: baseline)
    try apply(baseline, made)
    // A run of clicks on one stepper is one change to undo
    if [Setting.rows.id, Setting.scrim.id].contains(row), let last = history.last, last.row == row, Date().timeIntervalSince(last.at) < 1.5 {
      history.removeLast()
      var merged = Entry(row: row, what: what, before: last.before)
      merged.at = Date()
      history.append(merged)
    } else {
      history.append(Entry(row: row, what: what, before: baseline))
    }
    take(made, rows: next)
    say(what)
  }
  private func take(_ new: Configuration, rows: SettingsDraft? = nil) {
    draft = SettingsDraft(new).keepingRows(of: rows ?? draft)
    baseline = new
    broken = nil
    // A field you changed back to what is now written has nothing left to say
    for (id, field) in open where typed[id] == field.get(draft) { forget(id) }
  }

  func undo() {
    guard let last = history.last else { return }
    do {
      let back = try Configuration(path: "local.json", data: last.before.data, creatingPrivateFile: true)
      try apply(baseline, back)
      history.removeLast()
      if outside?.entry == last.id { outside = nil }
      refusals = refusals.filter { typed[$0.key] != nil }
      clash = nil
      take(back)
      say("Undone: " + last.what)
    } catch {
      // Not ours to overwrite: show what is on disk now, and leave the list of changes alone
      if let now = try? read(), now.data != baseline.data { external(now) }
      say("Can’t undo. " + Self.reason(error))
    }
  }

  // MARK: Text fields

  /// Something typed is not written: still being typed, or refused.
  var dirty: Bool { !typed.isEmpty }

  func text(_ field: TextSetting) -> String { typed[field.setting.id] ?? field.get(draft) }
  func type(_ text: String, in field: TextSetting) {
    let id = field.setting.id
    if text == field.get(draft) { return forget(id) }
    typed[id] = text
    open[id] = field
  }
  /// Return, or leaving the field.
  func commit(_ field: TextSetting) {
    let id = field.setting.id
    guard let text = typed[id] else { return }
    let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if change(id, "\(field.setting.title): \(shown.isEmpty ? "none" : shown)", { field.set(&$0, text) }) == nil { forget(id) }
  }
  func commitAll() { open.values.forEach(commit) }
  func forget(_ id: String) {
    typed[id] = nil
    open[id] = nil
    refusals[id] = nil
  }

  // MARK: The file changed by someone else

  /// `inside`: Foray's launcher did it, so it needs no banner.
  func external(_ new: Configuration, inside: Bool = false) {
    guard new.data != baseline.data || new.path != baseline.path else {
      broken = nil
      return
    }
    let changes = Self.differences(baseline, new)
    let entry = Entry(row: "outside", what: changes.first ?? "Change outside Foray", before: baseline, at: .distantPast)
    history.append(entry)
    take(new)
    clash = nil
    if inside { say(entry.what) } else {
      outside = Outside(changes: changes.isEmpty ? ["Only the layout of the file"] : changes, entry: entry.id)
      say("Changed outside Foray")
    }
  }
  func refused(_ error: Error) { broken = Self.reason(error) }
  func dismissOutside() { outside = nil }
  /// The banner's own Undo is only offered while nothing came after it.
  var canUndoOutside: Bool { outside != nil && history.last?.id == outside?.entry }

  // MARK: Shortcuts

  func shortcut(_ row: String) -> String {
    if let id = Self.hotkey(row) { return draft.hotkeys[id] ?? "" }
    return row == Self.toggleRow ? draft.toggle : draft.commands.first { $0.row == row }?.key ?? ""
  }
  private func name(_ row: String) -> String {
    if let id = Self.hotkey(row) { return Hotkeys.name(id) }
    return row == Self.toggleRow ? "Show or hide Foray" : draft.commands.first { $0.row == row }?.name ?? "Shortcut"
  }
  /// Who has this shortcut already, other than `row`.
  func owner(of shortcut: String, besides row: String) -> (row: String, name: String)? {
    guard let wanted = try? Shortcut(shortcut) else { return nil }
    let all = [(Self.toggleRow, "Show or hide Foray", draft.toggle)] + draft.commands.map { ($0.row, $0.name, $0.key) }
      + draft.hotkeys.map { (Self.hotkeyRow($0.key), Hotkeys.name($0.key), $0.value) }
    return all.first { $0.0 != row && !$0.2.isEmpty && (try? Shortcut($0.2)) == wanted }.map { ($0.0, $0.1) }
  }
  func record(_ value: String, for row: String) {
    clash = nil
    refusals[row] = nil
    guard value != shortcut(row) else { return }
    let shown = Shortcut.symbols(value)
    if !value.isEmpty {
      if let owner = owner(of: value, besides: row) {
        let isToggle = owner.row == Self.toggleRow
        clash = Clash(
          row: row, shortcut: value, why: isToggle ? "\(shown) opens Foray itself." : "\(shown) already opens \(owner.name).",
          way: isToggle ? .none : .move)
      } else if let note = systemUses(value) {
        clash = Clash(row: row, shortcut: value, why: note + " You can turn that off in System Settings, Keyboard.", way: .anyway)
      }
      if let clash { return AccessibilityNotification.Announcement(clash.why).post() }
    }
    set(value, for: row)
  }
  func settleClash() {
    guard let clash else { return }
    self.clash = nil
    set(clash.shortcut, for: clash.row, from: clash.way == .move ? owner(of: clash.shortcut, besides: clash.row)?.row : nil)
  }
  func keepOld() { clash = nil }
  private func set(_ value: String, for row: String, from old: String? = nil) {
    change(row, "\(name(row)): \(value.isEmpty ? "no shortcut" : Shortcut.symbols(value))") { draft in
      if row == Self.toggleRow { draft.toggle = value }
      if let old, let id = Self.hotkey(old) { draft.hotkeys[id] = nil }
      if let id = Self.hotkey(row) { draft.hotkeys[id] = value.isEmpty ? nil : value }
      for i in draft.commands.indices {
        if draft.commands[i].row == old { draft.commands[i].key = "" }
        if draft.commands[i].row == row { draft.commands[i].key = value }
      }
    }
  }

  // MARK: Quicklinks and agents

  /// Nil when it is written, or why it can't be.
  func keep(_ item: CommandEdit) -> String? {
    let isNew = !draft.commands.contains { $0.id == item.id }
    let why = change(item.row, (isNew ? "Added " : "Changed ") + item.name) { draft in
      if let i = draft.commands.firstIndex(where: { $0.id == item.id }) {
        var item = item
        item.original = draft.commands[i].original
        draft.commands[i] = item
      } else {
        var item = item
        item.original = nil
        draft.commands.append(item)
      }
    }
    refusals[item.row] = nil  // the editor shows it
    return why
  }
  func keep(_ agent: AgentEdit) -> String? {
    let isNew = !draft.agents.contains { $0.id == agent.id }
    let why = change(agent.row, (isNew ? "Added " : "Changed ") + agent.word.name) { draft in
      if let i = draft.agents.firstIndex(where: { $0.id == agent.id }) {
        draft.agents[i].word = agent.word
      } else {
        draft.agents.append(AgentEdit(id: agent.id, word: agent.word))
      }
    }
    refusals[agent.row] = nil
    return why
  }
  func keep(_ item: SnippetEdit) -> String? {
    let isNew = !draft.snippets.contains { $0.id == item.id }
    let why = change(item.row, (isNew ? "Added " : "Changed ") + item.name) { draft in
      if let i = draft.snippets.firstIndex(where: { $0.id == item.id }) {
        // Its hotkey goes by its name
        if let key = draft.hotkeys.removeValue(forKey: "snippet:" + draft.snippets[i].name) { draft.hotkeys["snippet:" + item.name.trimmingCharacters(in: .whitespacesAndNewlines)] = key }
        draft.snippets[i] = item
      } else { draft.snippets.append(item) }
    }
    refusals[item.row] = nil
    return why
  }
  func remove(_ item: SnippetEdit) {
    change(Setting.snippets.id, "Removed " + item.name) {
      $0.snippets.removeAll { $0.id == item.id }
      $0.hotkeys["snippet:" + item.name] = nil
    }
  }
  func remove(_ item: CommandEdit) { change(Setting.links.id, "Removed " + item.name) { $0.commands.removeAll { $0.id == item.id } } }
  func remove(_ agent: AgentEdit) { change(Setting.agents.id, "Removed " + agent.word.name) { $0.agents.removeAll { $0.id == agent.id } } }
  func move(_ item: CommandEdit, _ offset: Int) {
    change(Setting.links.id, "Moved \(item.name) \(offset < 0 ? "up" : "down")") { draft in
      guard let i = draft.commands.firstIndex(where: { $0.id == item.id }), draft.commands.indices.contains(i + offset) else { return }
      draft.commands.swapAt(i, i + offset)
    }
  }

  // MARK: Getting around

  func find() { findNow += 1 }
  func jump(to hit: Hit) {
    query = ""
    pane = hit.page
    spot = hit.id
  }
  var hits: [Hit] { Setting.find(query, in: draft) }

  func loginChanged(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      refusals[Setting.login.id] = nil
      say(on ? "Foray opens at login" : "Foray no longer opens at login")
    } catch { refusals[Setting.login.id] = error.localizedDescription }
    login = SMAppService.mainApp.status
  }

  // MARK: Words

  static func reason(_ error: Error) -> String {
    switch error {
    case let failure as Failure: return failure.description
    case DecodingError.dataCorrupted(let context):
      let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
      return detail ?? context.debugDescription
    case DecodingError.keyNotFound(let key, _): return "“\(key.stringValue)” is missing."
    case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
      return "“\(context.codingPath.map(\.stringValue).joined(separator: " "))” has the wrong kind of value."
    default: return error.localizedDescription
    }
  }

  /// What is different, in the words of this window. Keys it has no row for are named as they are in the file.
  static func differences(_ old: Configuration, _ new: Configuration) -> [String] {
    typealias Object = [String: Any]
    func object(_ c: Configuration) -> Object { (try? JSONSerialization.jsonObject(with: c.data)) as? Object ?? [:] }
    func same(_ a: Any?, _ b: Any?) -> Bool { (a as? NSObject) == (b as? NSObject) }
    func shown(_ value: Any?) -> String {
      switch value {
      case nil: return "default"
      case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return n.boolValue ? "on" : "off"
      case let list as [String]: return list.isEmpty ? "none" : list.joined(separator: ", ")
      case let value?: return value is Object || value is [Any] ? "changed" : "\(value)"
      }
    }
    let a = object(old), b = object(new)
    var out = [String]()
    for key in Set(a.keys).union(b.keys).sorted() where key != "commands" && !same(a[key], b[key]) {
      let title = Setting.all.first { $0.key == key }?.title ?? key
      var value = shown(b[key])
      if key == "toggle" { value = Shortcut.symbols(new.settings.toggle) }
      if key == "theme" { value = Theme.named(new.settings.theme)?.name ?? value }
      out.append("\(title): \(value)")
    }
    let before = a["commands"] as? [Object] ?? [], after = b["commands"] as? [Object] ?? []
    func names(_ list: [Object]) -> [String] { list.map { $0["name"] as? String ?? "" } }
    let gone = names(before).filter { !names(after).contains($0) }, added = names(after).filter { !names(before).contains($0) }
    out += added.map { "Added " + $0 } + gone.map { "Removed " + $0 }
    for item in after {
      let name = item["name"] as? String ?? ""
      if let was = before.first(where: { $0["name"] as? String == name }), !same(was, item) {
        let key = item["key"] as? String
        out.append(same(was["key"], key) ? "Changed " + name : "\(name): \(key.map(Shortcut.symbols) ?? "no shortcut")")
      }
    }
    if gone.isEmpty, added.isEmpty, names(before) != names(after) { out.append("Order of quicklinks") }
    return out
  }
}

extension CommandEdit { var row: String { "link." + id.uuidString } }
extension SnippetEdit { var row: String { "snippet." + id.uuidString } }
extension AgentEdit { var row: String { "agent." + id.uuidString } }

extension Shortcut {
  static let glyphs = ["cmd": "⌘", "ctrl": "⌃", "option": "⌥", "shift": "⇧", "space": "Space", "return": "↩", "tab": "⇥"]
  /// One per key cap: "ctrl+option+space" is ⌃, ⌥, Space.
  static func caps(_ value: String) -> [String] {
    value.isEmpty ? [] : value.lowercased().components(separatedBy: "+").map { glyphs[$0] ?? $0.uppercased() }
  }
  static func symbols(_ value: String) -> String { caps(value).joined() }
  /// As it is written in local.json.
  var text: String? {
    guard let name = Self.name(for: Int(key)) else { return nil }
    let parts = [(controlKey, "ctrl"), (optionKey, "option"), (shiftKey, "shift"), (cmdKey, "cmd")].filter { Int(flags) & $0.0 != 0 }.map(\.1)
    return (parts + [name]).joined(separator: "+")
  }
}
