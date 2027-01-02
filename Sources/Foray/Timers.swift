import AppKit
import Catalog
import UserNotifications

let timerTargetPrefix = "foray-timer:"

/// "timer 25m tea", "타이머 25분 녹차". Each timer waits for a moment on the clock, so nothing runs meanwhile and time asleep
/// counts. They are kept across a restart or an update; one that ended meanwhile is reported at the next launch.
final class Timers {
  struct Item: Codable, Equatable { let id: Int; let end: Date; let label: String; let seconds: Int }
  static let shared = Timers(.standard, Timers.report)
  private static let key = "timers"
  private(set) var items = [Item]()
  private var waiting = [Int: DispatchSourceTimer]()
  private var last = 0
  private let store: UserDefaults?
  private let done: (Item) -> Void
  var changed: (() -> Void)?

  init(_ store: UserDefaults?, _ done: @escaping (Item) -> Void) { (self.store, self.done) = (store, done) }

  var rows: [Command] {
    items.map {
      let left = max(0, Int($0.end.timeIntervalSinceNow))
      let text = left >= 3600 ? "\(left / 3600) h \(left % 3600 / 60) min" : "\(left / 60) min \(left % 60) s"
      return Command("Cancel timer \($0.label.isEmpty ? Span.words($0.seconds) : $0.label) (\(text) left)", timerTargetPrefix + "cancel:\($0.id)", aliases: ["timer", "타이머"])
    }
  }

  func typedRow(_ text: String) -> Command? {
    guard let (seconds, label) = Self.read(text) else { return nil }
    return Command("Start \(Span.words(seconds)) timer\(label.isEmpty ? "" : " — " + label)", timerTargetPrefix + "start:\(seconds):\(label)")
  }

  /// "timer 25m tea", "set a timer for 10 minutes", "10 minute timer", "10분 타이머", "remind me in 10 minutes to call"
  private static func read(_ text: String) -> (Int, String)? {
    func plain(_ found: (seconds: Int, rest: String)?) -> (Int, String)? { found.map { ($0.seconds, $0.rest) } }
    if let rest = Korean.after(["timer", "타이머"], in: text) { return plain(Span.read(rest.lowercased().hasPrefix("for ") ? String(rest.dropFirst(4)) : rest)) }
    var words = text.split(separator: " ").map(String.init)
    guard words.count > 1, words.count < 30 else { return nil }
    let low = words.map { $0.lowercased() }
    if low.starts(with: ["remind", "me", "in"]) {
      guard let found = Span.read(words.dropFirst(3).joined(separator: " ")), !found.rest.isEmpty else { return nil }
      return (found.seconds, found.rest.lowercased().hasPrefix("to ") ? String(found.rest.dropFirst(3)) : found.rest)
    }
    if ["set", "start"].contains(low[0]) {
      words.removeFirst()
      if ["a", "an"].contains(words[0].lowercased()) { words.removeFirst() }
      if words.count > 1, words[0].lowercased() == "timer" { return read(words.joined(separator: " ")) }
    }
    while ["해줘", "맞춰줘", "맞춰", "시작", "켜줘"].contains(words.last) { words.removeLast() }
    guard words.count > 1, Korean.typed(words.last!, ["timer", "타이머"]) else { return nil }
    return Span.read(words.dropLast().joined(separator: " ").replacingOccurrences(of: "-", with: " ")).flatMap { $0.rest.isEmpty ? ($0.seconds, "") : nil }
  }

  func run(_ target: String) {
    let parts = target.dropFirst(timerTargetPrefix.count).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
    if parts.count == 2, parts[0] == "cancel", let id = Int(parts[1]) { return cancel(id) }
    guard parts.count == 3, parts[0] == "start", let seconds = Int(parts[1]), seconds > 0 else { return Record.note("timer: a row that can't be read") }
    start(seconds, parts[2])
  }
  func cancel(_ id: Int) { Record.note("timer \(id) cancelled"); remove(id) }
  func start(_ seconds: Int, _ label: String) {
    last = max(last, store?.integer(forKey: Self.key + "Last") ?? 0) + 1  // a number of its own for each, also after a restart
    store?.set(last, forKey: Self.key + "Last")
    let item = Item(id: last, end: Date().addingTimeInterval(Double(seconds)), label: label, seconds: seconds)
    if store === UserDefaults.standard, Home.bundle.bundlePath.hasSuffix(".app") {
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, error in
        if !ok { Record.note("timer: notifications aren't allowed, so it only makes a sound (\(error.map { "\($0)" } ?? "switched off"))") }
      }
    }
    Record.note("timer \(item.id) started, \(seconds) s")
    items.append(item)
    items.sort { $0.end < $1.end }
    save()
    wait(item)
    changed?()
  }

  /// At launch of the app.
  func restore() {
    guard let data = store?.data(forKey: Self.key) else { return }
    do { items = try JSONDecoder().decode([Item].self, from: data) } catch { return Record.note("timers from before can't be read: \(error)") }
    guard !items.isEmpty else { return }
    Record.note("timers kept: " + items.map { String($0.id) }.joined(separator: " "))
    items.forEach(wait)
    changed?()
  }
  private func wait(_ item: Item) {
    let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)  // not put off while the panel is hidden
    source.schedule(wallDeadline: .now() + max(0, item.end.timeIntervalSinceNow), leeway: .milliseconds(50))
    source.setEventHandler { [weak self] in
      Record.note("timer \(item.id) ended, \(Int(Date().timeIntervalSince(item.end))) s late")
      self?.remove(item.id)
      self?.done(item)
    }
    waiting[item.id] = source
    source.activate()
  }
  private func remove(_ id: Int) {
    waiting.removeValue(forKey: id)?.cancel()
    items.removeAll { $0.id == id }
    save()
    changed?()
  }
  private func save() {
    if items.isEmpty { store?.removeObject(forKey: Self.key) } else { store?.set(try? JSONEncoder().encode(items), forKey: Self.key) }
  }

  private static func report(_ item: Item) {
    NSSound(named: "Glass")?.play()
    guard Home.bundle.bundlePath.hasSuffix(".app") else { return }
    let content = UNMutableNotificationContent()
    content.title = "Timer done"
    content.body = item.label.isEmpty ? Span.words(item.seconds) : item.label
    if Date().timeIntervalSince(item.end) > 60 { content.body += " (ended \(item.end.formatted(date: .omitted, time: .shortened)))" }
    content.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "timer-\(item.id)", content: content, trigger: nil)) {
      if let error = $0 { Record.note("timer \(item.id): notification not shown: \(error)") }
    }
  }
}
