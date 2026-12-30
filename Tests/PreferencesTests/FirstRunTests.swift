import AppKit
import Carbon
import Catalog
import XCTest

@testable import Foray

final class FirstRunTests: XCTestCase {
  private let suite = "foray-first-run-tests"
  private var defaults: UserDefaults!
  override func setUp() { defaults = UserDefaults(suiteName: suite); defaults.removePersistentDomain(forName: suite) }
  override func tearDown() { defaults.removePersistentDomain(forName: suite) }

  // MARK: Shortcuts macOS already uses

  private func entry(_ on: Bool, _ code: Int = 49, _ flags: Int) -> [String: Any] {
    ["enabled": on, "value": ["type": "standard", "parameters": [32, code, flags]] as [String: Any]]
  }
  private func use(_ name: String, _ hotkeys: [String: Any], sources: Int = 2) throws -> MacShortcuts.Use? {
    MacShortcuts.use(of: try Shortcut(name), hotkeys: hotkeys, sources: sources)
  }
  func testKnowsMacOSDefaultsWhenNothingIsWritten() throws {
    XCTAssertEqual(try use("ctrl+option+space", [:]), .nextSource)
    XCTAssertEqual(try use("ctrl+space", [:]), .lastSource)
    XCTAssertEqual(try use("cmd+space", [:]), .spotlight)
    XCTAssertEqual(try use("cmd+option+space", [:]), .finderSearch)
    XCTAssertNil(try use("option+space", [:]))
    // Nothing to switch between
    XCTAssertNil(try use("ctrl+option+space", [:], sources: 1))
    XCTAssertEqual(try use("cmd+space", [:], sources: 1), .spotlight)
  }
  func testFollowsWhatSomeoneChanged() throws {
    let control = 1 << 18, option = 1 << 19, command = 1 << 20, fn = 1 << 23
    XCTAssertNil(try use("ctrl+option+space", ["61": entry(false, 49, control | option)]))
    XCTAssertNil(try use("ctrl+option+space", ["61": ["enabled": 0]]))
    // Moved to fn-F17, as some people have it, and Spotlight to option-space
    let moved = ["61": entry(true, 64, fn), "64": entry(true, 49, option)]
    XCTAssertNil(try use("ctrl+option+space", moved))
    XCTAssertEqual(try use("option+space", moved), .spotlight)
    XCTAssertNil(try use("cmd+space", moved))
    XCTAssertEqual(try use("cmd+space", ["64": entry(true, 49, command)]), .spotlight)
  }
  func testSaysOnlyWhatItCanTell() throws {
    let keys = try Shortcut("ctrl+option+space"), other = try Shortcut("cmd+1")
    XCTAssertEqual(
      MacShortcuts.note("ctrl+option+space", hotkeys: [:], sources: 2, taken: [keys, other]),
      "macOS also uses ⌃⌥Space, to switch to the next input source.")
    // macOS's own list of what is on wins over the preferences
    XCTAssertNil(MacShortcuts.note("ctrl+option+space", hotkeys: [:], sources: 2, taken: [other]))
    XCTAssertNil(MacShortcuts.note("ctrl+option+space", hotkeys: [:], sources: 1, taken: [keys]))
    XCTAssertEqual(MacShortcuts.note("cmd+1", hotkeys: [:], sources: 2, taken: [other]), "macOS also uses ⌘1, for a shortcut of its own.")
    XCTAssertNil(MacShortcuts.note("option+space", hotkeys: [:], sources: 2, taken: []))
    let refused = FirstRunModel.trouble("option+space", Failure("Shortcut unavailable: option+space"), keeping: "ctrl+option+space")
    XCTAssertEqual(refused, "macOS refused ⌥Space. Another app probably has it. Still ⌃⌥Space.")
  }

  // MARK: The permission's name

  func testPermissionNames() {
    func v(_ a: Int, _ b: Int) -> OperatingSystemVersion { OperatingSystemVersion(majorVersion: a, minorVersion: b, patchVersion: 1) }
    for mid in [v(27, 0), v(27, 2)] { XCTAssertEqual(Permission.name(mid), "Device Control and Data Access") }
    for new in [v(27, 3), v(27, 9), v(28, 0)] {
      XCTAssertEqual(Permission.name(new), "System & App Protection Override")
      XCTAssertEqual(Permission.steps(new).count, 5)
    }
    XCTAssertEqual(Permission.steps(v(27, 2)), ["In Privacy & Security, open Device Control and Data Access", "Turn on Foray in the list"])
  }

  // MARK: When it appears

  func testOnlyForSomeoneNewAndOnlyOnce() {
    XCTAssertTrue(FirstRun.due(defaults, untouched: true, used: false))
    XCTAssertFalse(FirstRun.due(defaults, untouched: false, used: false), "edited settings")
    XCTAssertFalse(FirstRun.due(defaults, untouched: true, used: true), "opened things before")
    // In the middle of it, having changed the shortcut
    defaults.set(2, forKey: FirstRun.stepKey)
    XCTAssertTrue(FirstRun.due(defaults, untouched: false, used: true))
    defaults.set(true, forKey: FirstRun.doneKey)
    XCTAssertFalse(FirstRun.due(defaults, untouched: true, used: false))
  }
  private func model(_ use: @escaping (String) throws -> Void = { _ in }) -> FirstRunModel {
    let catalog = Catalog([Command("Safari", "/Applications/Safari.app"), Command("Ghostty", "/Applications/Ghostty.app")])
    return FirstRunModel(FirstRun.Host(catalog: { catalog }, shortcut: { "ctrl+option+space" }, use: use, openLauncher: {}), defaults: defaults)
  }
  func testWalksThroughAndRemembersWhere() {
    let m = model()
    m.press()
    XCTAssertTrue(m.hit)
    m.next()
    m.next()
    XCTAssertEqual(m.step, .permission)
    m.back()
    XCTAssertEqual(m.step, .trial)
    XCTAssertEqual(model().step, .trial, "back where it was after a relaunch")
    m.end()
    XCTAssertEqual(model().step, .shortcut)
    XCTAssertFalse(FirstRun.due(defaults, untouched: true, used: false))
  }
  func testARefusedShortcutChangesNothing() {
    let m = model { if $0 == "option+space" { throw Failure("Shortcut unavailable: option+space") } }
    m.choose("option+space")
    XCTAssertEqual(m.shortcut, "ctrl+option+space")
    XCTAssertEqual(m.note?.hasPrefix("macOS refused ⌥Space"), true)
    m.choose("ctrl+option+shift+j")
    XCTAssertEqual(m.shortcut, "ctrl+option+shift+j")
  }

  // MARK: Trying it

  func testSuggestsATypoTheSearchForgives() {
    let trial = model().trial
    XCTAssertEqual(trial.typo?.typed, "sfaari")
    trial.query = "ghostty"
    XCTAssertFalse(trial.forgave, "spelled right")
    trial.query = "gohstty"
    XCTAssertTrue(trial.forgave)
    XCTAssertFalse(trial.both)
    trial.query = trial.sum
    XCTAssertTrue(trial.both)
    XCTAssertEqual(trial.rows.first?.name, "= 1536")
    // Nothing to misspell: the sum is enough
    let bare = Trial(Catalog([Command("Notes", "/System/Applications/Notes.app")]))
    bare.query = "2+2"
    XCTAssertTrue(bare.both)
  }

  // MARK: Colours

  func testTextReadsOnEveryTheme() {
    for theme in Theme.all {
      for dark in [true, false] {
        Theme.choose(theme.id)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
          let d = Dress(dark: dark), card = Dress.over(d.key, d.ground)
          XCTAssertGreaterThanOrEqual(Dress.contrast(d.mainText, d.main), 4.5, "\(theme.id) \(dark) button")
          for (text, below) in [(d.text, d.ground), (d.dim, d.ground), (d.text, card), (d.dim, card), (d.selected, Dress.over(d.selection, card))] {
            XCTAssertGreaterThanOrEqual(Dress.contrast(Dress.over(text, below), below), 4.5, "\(theme.id) dark \(dark)")
          }
        }
      }
    }
    Theme.choose(nil)
  }
}

final class UpdatesTests: XCTestCase {
  private let suite = "foray-updates-tests"
  private var defaults: UserDefaults!
  override func setUp() { defaults = UserDefaults(suiteName: suite); defaults.removePersistentDomain(forName: suite) }
  override func tearDown() { defaults.removePersistentDomain(forName: suite) }
  private let page = URL(string: "https://github.com/gradigit/foray/releases/tag/v1.2.0")!

  func testLooksOnceADayAndOnlyWithAYes() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    func due(_ consent: Bool, answered: TimeInterval?, tried: TimeInterval?) -> Bool {
      Updates.due(consent: consent, now: now, answered: answered.map { now - $0 }, tried: tried.map { now - $0 })
    }
    XCTAssertFalse(due(false, answered: nil, tried: nil))
    XCTAssertTrue(due(true, answered: nil, tried: nil))
    XCTAssertFalse(due(true, answered: 86_399, tried: 86_399))
    XCTAssertTrue(due(true, answered: 86_400, tried: 86_400))
    // No answer last time: again after an hour
    XCTAssertFalse(due(true, answered: 90_000, tried: 600))
    XCTAssertTrue(due(true, answered: 90_000, tried: 3_600))
    XCTAssertTrue(due(true, answered: -500, tried: -500), "the clock was set back")
  }
  @MainActor func testClosingTheLauncherAsksOnlyWithConsent() async throws {
    var asked = 0
    let update = Update(version: "1.2.0", page: page, archive: nil, sha256: nil, notes: "## New\n- **Faster**")
    let updates = Updates(defaults: defaults, current: "1.1.0") { asked += 1; return update }
    XCTAssertFalse(updates.consent)
    updates.launcherClosed()
    try await Task.sleep(nanoseconds: 50_000_000)
    XCTAssertEqual(asked, 0)
    XCTAssertNil(updates.line)
    updates.consent = true
    updates.launcherClosed()
    updates.launcherClosed()
    try await Task.sleep(nanoseconds: 50_000_000)
    XCTAssertEqual(asked, 1)
    XCTAssertEqual(updates.line?.text, "Foray 1.2.0 is ready")
    XCTAssertEqual(updates.phase, .idle)
    // Kept over a relaunch, and gone once that version runs
    XCTAssertEqual(Updates(defaults: defaults, current: "1.1.0") { nil }.news?.notes, "New\n• Faster")
    XCTAssertNil(Updates(defaults: defaults, current: "1.2.0") { nil }.line)
  }
  func testSaysUpdatedOnce() {
    defaults.set("1.2.0", forKey: "updateArrived")
    defaults.set(false, forKey: "updateReopen")
    let updates = Updates(defaults: defaults, current: "1.2.0") { nil }
    XCTAssertEqual(updates.line?.text, "Updated to 1.2.0")
    XCTAssertTrue(updates.quietStart())
    updates.launcherClosed()
    XCTAssertNil(updates.line)
    XCTAssertNil(Updates(defaults: defaults, current: "1.2.0") { nil }.line)
    // The old version came back up: nothing to say
    defaults.set("1.3.0", forKey: "updateArrived")
    XCTAssertNil(Updates(defaults: defaults, current: "1.2.0") { nil }.line)
  }
  func testNotesArePlain() {
    let text = "<!-- made by a script -->\n## What’s new\r\n* Finds [more tabs](https://example.com) with `k`\n- __Quiet__ footer\n\n\n\n**Full Changelog**: https://github.com/x\nFull Changelog: https://github.com/x"
    XCTAssertEqual(ReleaseNotes.plain(text), "What’s new\n• Finds more tabs with k\n• Quiet footer")
  }
}
