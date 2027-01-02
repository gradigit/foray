import AppKit
import Catalog
import ServiceManagement
import SwiftUI

/// The first minute: press the shortcut, try it, one permission, one line for an agent, two choices.
/// Shown by itself once, to someone new. `FirstRun.show()` brings it back.
enum FirstRun {
  static let target = actionTargetPrefix + "welcome"
  static let row = Command("Welcome to Foray", target, aliases: ["welcome", "first run", "tour"] + Korean.welcome)

  /// What the first run needs of the app; main.swift fills it in.
  struct Host {
    var catalog: () -> Catalog
    var shortcut: () -> String
    /// Changes the shortcut and saves it. Throws, and changes nothing, if macOS refuses the keys.
    var use: (String) throws -> Void
    var openLauncher: () -> Void
  }
  static var host: Host?
  /// The shortcut could not be had at launch.
  static var refused = false

  static let doneKey = "firstRunDone", stepKey = "firstRunStep"
  /// For someone new: settings as Foray made them, nothing opened yet. Or for someone who was in the middle of it.
  static func due(_ defaults: UserDefaults, untouched: Bool, used: Bool) -> Bool {
    guard !defaults.bool(forKey: doneKey) else { return false }
    return defaults.object(forKey: stepKey) != nil || (untouched && !used)
  }

  private static var window: FirstRunWindow?
  static func show() {
    guard let host else { return }
    if window == nil { window = FirstRunWindow(FirstRunModel(host)) { window = nil } }
    window?.show()
  }
  /// Foray's own shortcut was pressed. True: the first step wanted it, so the launcher stays closed.
  static func pressed() -> Bool {
    guard let window, window.window.isVisible, window.model.step == .shortcut else { return false }
    window.model.press()
    return true
  }
}

final class FirstRunModel: ObservableObject {
  enum Step: Int, CaseIterable { case shortcut, trial, permission, agent, done }
  @Published private(set) var step = Step.shortcut
  @Published private(set) var forward = true
  // The shortcut
  @Published private(set) var shortcut: String
  @Published private(set) var note: String?
  @Published private(set) var hit = false
  @Published var held = Set<String>()
  @Published var choosing = false
  // The permission
  @Published private(set) var allowed = Permission.granted
  /// System Settings is in front, and this window waits beside it.
  @Published private(set) var guiding = false { didSet { if guiding != oldValue { resized() } } }
  // The rest
  @Published private(set) var copied = false
  @Published var login: Bool
  @Published var daily = Updates.shared.consent
  @Published private(set) var trouble: String?

  let host: FirstRun.Host
  let scene = SceneView(.firstRun)
  private(set) lazy var trial = Trial(host.catalog())
  var resized: () -> Void = {}
  var finished: () -> Void = {}
  private let defaults: UserDefaults

  init(_ host: FirstRun.Host, defaults: UserDefaults = .standard) {
    self.host = host
    self.defaults = defaults
    shortcut = host.shortcut()
    let status = SMAppService.mainApp.status
    // Offered as on to someone new, but only done with the last button
    login = status == .enabled || status == .requiresApproval || !defaults.bool(forKey: FirstRun.doneKey)
    trial.happened = { [weak self] in self?.scene.happen($0) }
    check(refused: FirstRun.refused)
    // Back after macOS or a crash ended Foray in the middle
    if !defaults.bool(forKey: FirstRun.doneKey), let old = Step(rawValue: defaults.integer(forKey: FirstRun.stepKey)) { step = old }
    scene.go(to: progress)
  }
  private var progress: Double { Double(step.rawValue) / Double(Step.allCases.count - 1) }

  func go(_ next: Step) {
    guard next != step else { return }
    forward = next.rawValue > step.rawValue
    guiding = false
    step = next
    if !defaults.bool(forKey: FirstRun.doneKey) { defaults.set(next.rawValue, forKey: FirstRun.stepKey) }
    hit = false
    choosing = false
    scene.happen("")
    scene.go(to: progress)
  }
  func next() { if let next = Step(rawValue: step.rawValue + 1) { go(next) } }
  func back() { if guiding { guiding = false } else if let last = Step(rawValue: step.rawValue - 1) { go(last) } }

  // MARK: The shortcut

  func press() {
    guard step == .shortcut, !hit else { return }
    hit = true
    choosing = false
    scene.happen(MacShortcuts.spoken(shortcut))
    // Long enough to see the keys go down
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in if self?.step == .shortcut { self?.next() } }
  }
  func choose(_ keys: String) {
    guard keys != shortcut else { choosing = false; return }
    do {
      try host.use(keys)
      shortcut = keys
      choosing = false
      FirstRun.refused = false
      check(refused: false)
    } catch { note = Self.trouble(keys, error, keeping: shortcut) }
  }
  static func trouble(_ keys: String, _ error: Error, keeping old: String) -> String {
    let said = (error as? Failure)?.description ?? ""
    if said.hasPrefix("Duplicate") { return "You already use \(MacShortcuts.spoken(keys)) for something else in Foray. Still \(MacShortcuts.spoken(old))." }
    if said.hasPrefix("Shortcut unavailable") { return "macOS refused \(MacShortcuts.spoken(keys)). Another app probably has it. Still \(MacShortcuts.spoken(old))." }
    return "That could not be saved. Still \(MacShortcuts.spoken(old))."
  }
  private func check(refused: Bool) {
    note = refused ? "macOS refused \(MacShortcuts.spoken(shortcut)). Another app probably has it, so choose other keys." : MacShortcuts.note(shortcut)
  }

  // MARK: The permission

  func setUp() {
    Permission.ask()
    guiding = true
  }
  var os = ProcessInfo.processInfo.operatingSystemVersion
  private var posed = false
  func look() {
    guard !posed else { return }
    let now = Permission.granted
    guard now != allowed else { return }
    allowed = now
    if now {
      guiding = false
      scene.happen("")
    }
  }

  // MARK: The rest

  func copyLine() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(Home.agentLine, forType: .string)
    copied = true
    scene.happen()
  }
  func finish() {
    Updates.shared.consent = daily
    let app = SMAppService.mainApp
    do {
      if login, app.status == .notRegistered || app.status == .notFound { try app.register() }
      if !login, app.status == .enabled || app.status == .requiresApproval { try app.unregister() }
    } catch {
      if trouble == nil {
        trouble = "macOS did not allow opening at login. You can add Foray in System Settings, Login Items."
        login = false
        return
      }
    }
    finished()
    host.openLauncher()
  }
  func end() {
    defaults.set(true, forKey: FirstRun.doneKey)
    defaults.removeObject(forKey: FirstRun.stepKey)
  }

  /// For pictures and tests.
  func pose(_ step: Step, hit: Bool = false, note: String? = nil, choosing: Bool = false, allowed: Bool = false, guiding: Bool = false, copied: Bool = false, typed: String = "") {
    (self.step, self.hit, self.note, self.choosing, self.allowed, self.guiding, self.copied) = (step, hit, note, choosing, allowed, guiding, copied)
    trial.query = typed
    posed = true
  }
}

final class FirstRunWindow: NSObject, NSWindowDelegate {
  static let size = NSSize(width: 760, height: 620)
  static func small(_ model: FirstRunModel) -> NSSize { NSSize(width: 400, height: Permission.steps(model.os).count > 2 ? 560 : 440) }
  let model: FirstRunModel
  let window: NSWindow
  private let closed: () -> Void
  private var keys: Any?

  init(_ model: FirstRunModel, closed: @escaping () -> Void) {
    self.model = model
    self.closed = closed
    // Settings' window class: the shortcut recorder listens only there
    window = PreferencesWindow(
      contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    super.init()
    window.title = "Welcome to Foray"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.contentView = Fixed(rootView: FirstRunView(model: model))
    window.setContentSize(Self.size)
    window.center()
    model.resized = { [weak self] in self?.place() }
    model.finished = { [weak self] in self?.window.close() }
    keys = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak model] event in
      let flags: [(NSEvent.ModifierFlags, String)] = [(.control, "ctrl"), (.option, "option"), (.shift, "shift"), (.command, "cmd")]
      if model?.step == .shortcut { model?.held = Set(flags.filter { event.modifierFlags.contains($0.0) }.map(\.1)) }
      return event
    }
  }
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  /// Small and at the side while System Settings has the middle of the screen.
  private func place() {
    guard let area = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
    let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: model.guiding ? Self.small(model) : Self.size)).size
    let x = model.guiding ? area.maxX - size.width - 24 : area.midX - size.width / 2
    window.level = model.guiding ? .floating : .normal
    window.setFrame(
      NSRect(origin: NSPoint(x: x, y: area.midY - size.height / 2), size: size), display: true,
      animate: window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }
  func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { trialEditor(for: client) }
  func windowWillClose(_ note: Notification) {
    if let keys { NSEvent.removeMonitor(keys) }
    keys = nil
    model.end()
    // Its timer and its scene go with it
    window.contentView = nil
    closed()
  }
}
