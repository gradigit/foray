import AppKit
import Metal
import SwiftUI
import XCTest

@testable import Foray

/// The settings window without the window: a real folder with a local.json, changed through the same path as in the app.
final class SettingsModelTests: XCTestCase {
  private var root: URL!
  private var file: URL { root.appendingPathComponent("local.json") }
  private var applied = 0
  private let json =
    #"{"toggle":"ctrl+option+space","future":{"v":4},"agents":[{"word":"cc","name":"Claude","resume":"ccr","continue":"cc -c","mood":"keep"}],"commands":[{"name":"Docs","target":"https://example.org","note":"keep","key":"ctrl+option+d"},{"name":"GitHub","target":"https://github.com"}],"folders":[]}"#

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data(json.utf8).write(to: file)
  }
  override func tearDown() { try? FileManager.default.removeItem(at: root) }

  private func read() throws -> Configuration { try Configuration(path: "local.json", data: Data(contentsOf: file)) }
  private func object() throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
  }
  private func write(_ change: (inout [String: Any]) -> Void) throws {
    var all = try object()
    change(&all)
    try JSONSerialization.data(withJSONObject: all).write(to: file)
  }
  private func model(systemUses: @escaping (String) -> String? = { _ in nil }) throws -> PreferencesModel {
    PreferencesModel(
      try read(),
      apply: { [unowned self] base, next in
        try next.save(over: base, in: self.root)
        self.applied += 1
      }, clearHistory: {}, performance: { "" }, read: { [unowned self] in try self.read() }, systemUses: systemUses)
  }

  func testEachChangeIsWrittenAtOnceAndKeepsUnknownKeys() throws {
    let m = try model()
    XCTAssertNil(m.change("korean", "Korean off") { $0.korean = false })
    XCTAssertEqual(try object()["korean"] as? Bool, false)
    var agent = m.draft.agents[0]
    agent.word.name = "C"
    XCTAssertNil(m.keep(agent))
    let all = try object()
    XCTAssertEqual((all["future"] as? [String: Int])?["v"], 4)
    XCTAssertEqual((all["commands"] as? [[String: Any]])?[0]["note"] as? String, "keep")
    XCTAssertEqual((all["agents"] as? [[String: Any]])?[0]["mood"] as? String, "keep")
    XCTAssertEqual((all["agents"] as? [[String: Any]])?[0]["name"] as? String, "C")
    XCTAssertEqual(applied, 2)
    XCTAssertNil(m.change("korean", "Same") { $0.korean = false })
    XCTAssertEqual(applied, 2, "no change, nothing written")
  }

  func testUndoWalksBackToTheFirstFile() throws {
    let before = try Data(contentsOf: file)
    let m = try model()
    m.change(Setting.korean.id, "Korean off") { $0.korean = false }
    m.change(Setting.rows.id, "Rows 7") { $0.rows = 7 }
    m.change(Setting.rows.id, "Rows 6") { $0.rows = 6 }
    XCTAssertEqual(m.history.count, 2, "a run of clicks on a stepper is one change")
    m.undo()
    XCTAssertEqual(m.draft.rows, 8)
    XCTAssertFalse(m.draft.korean)
    m.undo()
    XCTAssertEqual(try Data(contentsOf: file), before)
    m.undo()
    XCTAssertTrue(m.history.isEmpty)
  }

  func testARefusedValueStaysInItsFieldAndWritesNothing() throws {
    let before = try Data(contentsOf: file)
    let m = try model(), url = TextSetting(.searchURL, \.searchURL)
    m.type("https://example.com/find", in: url)
    XCTAssertEqual(try Data(contentsOf: file), before, "typing alone writes nothing")
    m.commit(url)
    XCTAssertEqual(try Data(contentsOf: file), before)
    XCTAssertEqual(applied, 0)
    XCTAssertEqual(m.text(url), "https://example.com/find")
    XCTAssertEqual(m.refusals["searchURL"], "Search URLs need https:// and {query}.")
    // Another setting still works meanwhile
    XCTAssertNil(m.change("korean", "Korean off") { $0.korean = false })
    XCTAssertEqual(m.text(url), "https://example.com/find")
    m.type("https://example.com/find?q={query}", in: url)
    m.commitAll()
    XCTAssertNil(m.refusals["searchURL"])
    XCTAssertEqual(try object()["searchURL"] as? String, "https://example.com/find?q={query}")
  }

  func testOutsideChangeShowsWhatChangedKeepsTypingAndCanBeUndone() throws {
    let m = try model(), prefix = TextSetting(.prefix, \.searchPrefix), url = TextSetting(.altURL, \.altSearchURL)
    let docs = m.draft.commands[0].id
    m.type("goo", in: prefix)
    try write {
      $0["rows"] = 6
      $0["altSearchURL"] = "https://example.net/?q={query}"
      $0["commands"] = [["name": "Wiki", "target": "https://example.com/wiki"]] + ($0["commands"] as! [[String: Any]])
    }
    m.external(try read())
    XCTAssertEqual(m.outside?.changes, ["Search with ⌥↩: https://example.net/?q={query}", "Visible results: 6", "Added Wiki"])
    XCTAssertEqual(m.draft.rows, 6)
    XCTAssertEqual(m.text(url), "https://example.net/?q={query}")
    XCTAssertEqual(m.text(prefix), "goo", "the field being edited is left alone")
    XCTAssertEqual(m.draft.commands[1].id, docs, "rows keep their identity")
    XCTAssertTrue(m.canUndoOutside)
    m.undo()
    XCTAssertNil(m.outside)
    XCTAssertEqual(try object()["rows"] as? Int, nil)
    XCTAssertEqual(m.draft.commands.count, 2)
    XCTAssertEqual(m.text(prefix), "goo")
  }

  func testAChangeLandsOnTopOfAFileThatMovedOn() throws {
    let m = try model()
    try write { $0["rows"] = 5 }
    XCTAssertNil(m.change("korean", "Korean off") { $0.korean = false })
    XCTAssertEqual(try object()["rows"] as? Int, 5)
    XCTAssertEqual(try object()["korean"] as? Bool, false)
    XCTAssertEqual(m.outside?.changes, ["Visible results: 5"])
    XCTAssertFalse(m.canUndoOutside, "something came after it")
  }

  func testABrokenFileIsLeftAlone() throws {
    let m = try model()
    try Data("{\"toggle\": oops}".utf8).write(to: file)
    XCTAssertNotNil(m.change("korean", "Korean off") { $0.korean = false })
    XCTAssertNotNil(m.broken)
    XCTAssertEqual(try Data(contentsOf: file), Data("{\"toggle\": oops}".utf8))
    XCTAssertTrue(m.draft.korean)
    m.undo()
    try Data(json.utf8).write(to: file)
    m.external(try read())
    XCTAssertNil(m.broken, "repaired to what it was")
    XCTAssertNil(m.outside)
  }

  func testUndoNeverOverwritesAnOutsideChange() throws {
    let m = try model()
    m.change("korean", "Korean off") { $0.korean = false }
    try write { $0["rows"] = 5 }
    m.undo()
    XCTAssertEqual(try object()["rows"] as? Int, 5)
    XCTAssertEqual(m.outside?.changes, ["Visible results: 5"])
  }

  func testShortcutConflicts() throws {
    let m = try model(systemUses: { $0 == "cmd+space" ? "macOS also uses it." : nil })
    let docs = m.draft.commands[0].row, git = m.draft.commands[1].row
    m.record("option+ctrl+d", for: git)
    XCTAssertEqual(m.clash?.way, .move)
    XCTAssertEqual(applied, 0)
    m.settleClash()
    XCTAssertEqual(m.shortcut(git), "option+ctrl+d")
    XCTAssertEqual(m.shortcut(docs), "")
    XCTAssertEqual(applied, 1)
    m.record("ctrl+option+space", for: docs)
    XCTAssertEqual(m.clash?.way, Clash.Way.none)
    m.keepOld()
    m.record("cmd+space", for: PreferencesModel.toggleRow)
    XCTAssertEqual(m.clash?.way, .anyway)
    XCTAssertEqual(applied, 1)
    m.settleClash()
    XCTAssertEqual(try object()["toggle"] as? String, "cmd+space")
    XCTAssertEqual(try Shortcut("ctrl+option+shift+cmd+f5").text, "ctrl+option+shift+cmd+f5")
  }

  func testSearchFindsEverySetting() throws {
    let m = try model()
    for setting in Setting.all where ![Setting.glossy.id, Setting.scrim.id, Setting.animations.id].contains(setting.id) {
      XCTAssertTrue(Setting.find(setting.title, in: m.draft).contains { $0.id == setting.id }, setting.title)
    }
    XCTAssertTrue(Setting.find("glass finish", in: m.draft).contains { $0.id == "glossy" })
    XCTAssertFalse(Setting.find("black overlay", in: m.draft).contains { $0.id == "scrim" }, "only with dark gloss")
    m.query = "한글"
    m.jump(to: try XCTUnwrap(m.hits.first))
    XCTAssertEqual(m.pane, .search)
    XCTAssertEqual(m.spot, "korean")
    XCTAssertEqual(Setting.find("docs", in: m.draft).last?.id, m.draft.commands[0].row)
  }

  func testAThemeWithoutACardPictureGetsOneDrawnLater() throws {
    final class Red: ThemeScene {
      func draw(_ state: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
        XCTAssertFalse(Thread.isMainThread)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 0, blue: 0, alpha: 1)
        commands.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
      }
      func moves(_ state: SceneState) -> Bool { false }
    }
    guard SceneView.device != nil else { throw XCTSkip("no Metal here") }
    let bare = Theme(id: "somebody", name: "Somebody", line: "")
    XCTAssertNil(SceneStills.shared.image(bare, true), "no scene: the card shows its colours")
    var theme = bare
    theme.scene = { _ in Red() }
    XCTAssertNil(SceneStills.shared.image(theme, true), "never waits")
    let end = Date().addingTimeInterval(5)
    while SceneStills.shared.image(theme, true) == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    XCTAssertEqual(SceneStills.shared.image(theme, true)?.size, SceneStills.state(true).size)
    NotificationCenter.default.post(name: Theme.listChanged, object: nil)
    XCTAssertNil(SceneStills.shared.image(theme, true), "edited: drawn again")
    XCTAssertTrue(Theme.agentLine.contains("Settings/Themes/AGENTS.md"))
  }

  /// The real view in a window that is never shown: type in a field and leave it, press the arrows, press ⌘Z.
  func testKeyboardInTheWindow() throws {
    _ = NSApplication.shared
    let m = try model()
    m.pane = .web
    let window = PreferencesWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.model = m
    window.contentView = NSHostingView(rootView: PreferencesView(model: m))
    func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
    func fields(_ v: NSView) -> [NSTextField] { v.subviews.flatMap { (($0 as? NSTextField).map { [$0] } ?? []) + fields($0) } }
    func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) {
      let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
      if !flags.isEmpty, flags.contains(.command) { _ = window.performKeyEquivalent(with: e) } else { window.sendEvent(e) }
      wait()
    }
    wait()
    let prefix = try XCTUnwrap(fields(window.contentView!).first { $0.stringValue == "g" })
    window.makeFirstResponder(prefix)
    wait()
    (window.firstResponder as? NSTextView)?.insertText("goo", replacementRange: NSRange(location: 0, length: 1))
    wait()
    XCTAssertEqual(m.typed, ["searchPrefix": "goo"])
    XCTAssertEqual(applied, 0)
    press(48, "\t")
    XCTAssertEqual(try object()["searchPrefix"] as? String, "goo")
    press(6, "z", .command)
    XCTAssertEqual(m.draft.searchPrefix, "g")
    press(3, "f", .command)
    (window.firstResponder as? NSTextView)?.insertText("browser", replacementRange: NSRange(location: 0, length: 0))
    wait()
    let second = try XCTUnwrap(m.hits.dropFirst().first)
    press(125, "\u{F701}", [.function, .numericPad])
    press(36, "\r")
    XCTAssertEqual(m.pane, second.page)
    XCTAssertEqual(m.spot, second.id)
    XCTAssertEqual(m.query, "")
    window.close()
  }

  func testTextIsReadableInEveryTheme() {
    func light(_ c: NSColor) -> Double {
      let s = c.usingColorSpace(.sRGB)!
      func f(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
      return 0.2126 * f(s.redComponent) + 0.7152 * f(s.greenComponent) + 0.0722 * f(s.blueComponent)
    }
    func over(_ top: NSColor, _ under: NSColor) -> NSColor {
      let c = top.usingColorSpace(.sRGB)!
      return under.usingColorSpace(.sRGB)!.blended(withFraction: c.alphaComponent, of: c.withAlphaComponent(1))!
    }
    for theme in Theme.all {
      for dark in [true, false] {
        let d = Tones.of(theme, dark: dark)
        // The brightest corner of the ground's light, too
        let lit = over(NSColor(d.light).withAlphaComponent(dark ? 0.16 : 0.08), d.ground)
        for ground in [d.ground, lit, d.side, over(d.box, d.ground), over(d.key, over(d.box, d.ground))] {
          for (name, ink) in [("ink", d.ink), ("dim", d.dim), ("warn", d.warn)] {
            let a = light(over(ink, ground)), b = light(ground)
            let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) \(dark ? "dark" : "light") \(name)")
          }
        }
        // One lit from above is judged where its words are, not at its bright rim
        let behind = d.stops.map { stops in
          let gradient = NSGradient(colors: d.selection, atLocations: stops.map { CGFloat($0) }, colorSpace: .sRGB)!
          return [0.25, 0.5, 0.75].map { gradient.interpolatedColor(atLocation: $0) }
        } ?? d.selection
        for selection in behind {
          let ground = over(selection, d.side), a = light(over(d.selectedInk, ground)), b = light(ground)
          XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, "\(theme.id) \(dark ? "dark" : "light") selection")
        }
      }
    }
  }
}
