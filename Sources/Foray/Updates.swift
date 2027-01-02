import AppKit
import Catalog

/// Everything around an update except the update itself (Updater.swift): when to look, what to say, and where.
/// News only ever waits in the launcher's footer. The window opens when someone asks for it.
final class Updates: ObservableObject {
  static let shared = Updates()
  static let target = actionTargetPrefix + "update"
  /// Says Foray, because macOS has a Software Update of its own right beside it.
  static var row: Command {
    Command(shared.news.map { "Update Foray to \($0.version)" } ?? "Check for Foray Updates", target, aliases: ["update", "updates", "upgrade", "check for updates"] + Korean.updates)
  }
  /// What saying yes to the daily look means.
  static let promise = "Asks GitHub for the newest version, and sends nothing about you. News waits in the launcher; nothing installs by itself."

  /// What the footer and the window need to tell about a version. The archive's address and hash are not kept: they are
  /// asked for again before installing.
  struct News: Codable, Equatable {
    let version, notes: String
    let page: URL
    init(_ update: Update) { (version, notes, page) = (update.version, ReleaseNotes.plain(update.notes), update.page) }
    init(version: String, notes: String, page: URL) { (self.version, self.notes, self.page) = (version, notes, page) }
  }
  enum Phase: Equatable {
    /// Nothing asked; `news` says whether there is something to offer.
    case idle, looking, newest
    case getting(Double), checking
    /// In place, but not running yet, and why.
    case installed(String)
    case failed(String, looking: Bool)
  }

  @Published private(set) var phase = Phase.idle
  @Published private(set) var news: News? { didSet { save() } }
  /// The version this app was just updated to, until the launcher has shown it once.
  @Published private(set) var arrived: String?
  /// This copy can't be replaced in place, so the button opens the download page.
  @Published private(set) var manual = false
  /// Set by the main program: whether the launcher is in use, or Settings has changes that are not saved.
  var launcherOpen: () -> Bool = { false }
  var unsaved: () -> Bool = { false }
  var changed: () -> Void = {}

  let current: String
  private let defaults: UserDefaults
  private let ask: () async throws -> Update?
  private var fresh: Update?
  private var leaving = false
  private var asking = false

  init(defaults: UserDefaults = .standard, current: String = Updater.current, ask: @escaping () async throws -> Update? = Updater.check) {
    (self.defaults, self.current, self.ask) = (defaults, current, ask)
    if let data = defaults.data(forKey: "updateReady"), let old = try? JSONDecoder().decode(News.self, from: data) {
      if Updater.isNewer(old.version, than: current) { news = old } else { defaults.removeObject(forKey: "updateReady") }
    }
    if let to = defaults.string(forKey: "updateArrived") {
      if to == current { arrived = to } else { defaults.removeObject(forKey: "updateArrived") }
    }
  }
  private func save() {
    defaults.set(news.flatMap { try? JSONEncoder().encode($0) }, forKey: "updateReady")
    changed()
  }

  // MARK: Once a day, with a yes

  /// Off until someone turns it on, here, in Settings or at the end of the first run.
  var consent: Bool {
    get { defaults.bool(forKey: "checkForUpdates") }
    set {
      objectWillChange.send()
      defaults.set(newValue, forKey: "checkForUpdates")
    }
  }
  /// A day after the last answer, and an hour after a try that got none. A clock set back doesn't stop it.
  static func due(consent: Bool, now: Date, answered: Date?, tried: Date?) -> Bool {
    func past(_ date: Date?, _ wait: TimeInterval) -> Bool { date.map { now.timeIntervalSince($0) >= wait || $0 > now } ?? true }
    return consent && past(answered, 86_400) && past(tried, 3_600)
  }
  /// The launcher closed: a moment when nobody is typing in it, so there is no timer and nothing runs while the Mac is idle.
  func launcherClosed(_ now: Date = Date()) {
    if arrived != nil {
      arrived = nil
      defaults.removeObject(forKey: "updateArrived")
      changed()
    }
    if leaving { relaunch() }
    let last = { [defaults] key in defaults.object(forKey: key) as? Date }
    guard !asking, !busy, Self.due(consent: consent, now: now, answered: last("updateAnswered"), tried: last("updateTried")) else { return }
    defaults.set(now, forKey: "updateTried")
    Task { @MainActor in _ = try? await self.look() }
  }
  @MainActor @discardableResult private func look() async throws -> Update? {
    asking = true
    defer { asking = false }
    let found = try await ask()
    defaults.set(Date(), forKey: "updateAnswered")
    fresh = found
    let next = found.map(News.init)
    if next != news { news = next }
    return found
  }

  // MARK: When asked

  private var busy: Bool {
    switch phase {
    case .getting, .checking, .installed, .looking: true
    default: false
    }
  }
  /// The window opened. With news it shows at once, and the archive is looked up meanwhile.
  func opened() {
    guard !busy else { return }
    phase = news == nil ? .looking : .idle
    Task { @MainActor in
      // Reads the whole app's signature
      let replace = await Task.detached { Updater.canReplace(Bundle.main.bundleURL) }.value
      do {
        let found = try await self.look()
        self.manual = !replace || (found != nil && found?.archive == nil)
        if self.phase == .looking || self.phase == .idle { self.phase = found == nil ? .newest : .idle }
      } catch {
        self.manual = !replace
        if self.phase == .looking { self.phase = .failed(Self.said(error, "No connection to GitHub."), looking: true) }
      }
    }
  }
  func install() {
    guard !busy, let news else { return }
    if manual { NSWorkspace.shared.open(news.page); return }
    phase = .getting(0)
    Task { @MainActor in
      do {
        guard let update = try await (self.fresh == nil ? self.look() : self.fresh) else { self.phase = .newest; return }
        // Something newer came out since: show what it is first
        guard update.version == news.version else { self.phase = .idle; return }
        try await Updater.install(update) { part in
          DispatchQueue.main.async { if case .getting = self.phase { self.phase = part < 1 ? .getting(part) : .checking } }
        }
        self.defaults.set(update.version, forKey: "updateArrived")
        self.news = nil
        self.leave()
      } catch { self.phase = .failed(Self.said(error, "The download stopped. Nothing was changed."), looking: false) }
    }
  }
  func retry(looking: Bool) {
    phase = .idle
    if looking { opened() } else { install() }
  }
  private static func said(_ error: Error, _ other: String) -> String { (error as? Failure)?.description ?? other }

  /// Never while someone is typing in the launcher, or has settings to save.
  func leave() {
    if launcherOpen() {
      leaving = true
      phase = .installed("Foray starts it when you close the launcher.")
    } else {
      relaunch()
    }
  }
  private func relaunch() {
    leaving = false
    guard !unsaved() else { phase = .installed("Save your settings first, then relaunch."); return }
    // Someone who watched it to the end gets the launcher back; otherwise nothing takes the keyboard
    defaults.set(NSApp.isActive, forKey: "updateReopen")
    Task { @MainActor in
      do { try Updater.relaunch() } catch { self.phase = .installed(Self.said(error, "Quit and reopen Foray to use it.")) }
    }
  }
  /// At launch: whether to stay out of the way, because this start came from an update nobody was watching.
  func quietStart() -> Bool {
    defer { defaults.removeObject(forKey: "updateReopen") }
    return arrived != nil && defaults.object(forKey: "updateReopen") as? Bool == false
  }

  /// One line for the footer, and whether it is news to act on.
  var line: (text: String, new: Bool)? {
    if let arrived { return ("Updated to \(arrived)", false) }
    return news.map { ("Foray \($0.version) is ready", true) }
  }

  /// For pictures and tests.
  func pose(_ phase: Phase, news: News?, arrived: String? = nil, manual: Bool = false) {
    (self.phase, self.arrived, self.manual) = (phase, arrived, manual)
    self.news = news
  }
}

/// A GitHub release's text without its Markdown.
enum ReleaseNotes {
  static func plain(_ text: String) -> String {
    var s = String(text.prefix(6_000)).replacingOccurrences(of: "\r\n", with: "\n")
    for (find, put) in [
      (#"<!--[\s\S]*?-->"#, ""), (#"<[^>\n]+>"#, ""), (#"!\[[^\]]*\]\([^)]*\)"#, ""), (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
      (#"(?m)^\s*#{1,6}\s*"#, ""), (#"(?m)^(\s*)[-*+]\s+"#, "$1• "), (#"\*\*([^*]+)\*\*|__([^_]+)__"#, "$1$2"), (#"`([^`\n]+)`"#, "$1"),
      (#"(?m)^\s*(Full Changelog|```).*$"#, ""), (#"\n{3,}"#, "\n\n"),
    ] { s = s.replacingOccurrences(of: find, with: put, options: .regularExpression) }
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
