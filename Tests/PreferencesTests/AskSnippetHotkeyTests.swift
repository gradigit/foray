import AppKit
import Catalog
import XCTest
@testable import Foray

final class AskSnippetHotkeyTests: XCTestCase {
  private func config(_ extra: String) throws -> Configuration {
    try Configuration(path: "local.json", data: Data(#"{"toggle":"ctrl+option+space","folders":[],"commands":[{"name":"Docs","aliases":["docs"],"target":"https://example.com","key":"ctrl+option+d"}]\#(extra)}"#.utf8))
  }

  /// The question reaches the program as it was typed, whatever is in it, in each shell.
  func testAQuestionIsOneWordInEveryShell() throws {
    let agent = Agent(AgentWord(word: "x", name: "X", resume: "xr", continueLast: "x c", command: "/usr/bin/printf %s", ask: "ask"))
    let long = String(repeating: "길고 'long' \"$HOME\" ", count: 80)
    for question in [
      "what's the best monitor?", "it's \"quoted\" and 'single'", "$(touch /tmp/foray-pwned) `id` $HOME ${x}", "a; rm -rf x && echo b | cat > c", "back\\slash \\' \\\\ end\\", "100% of !! #hash *glob* ~ {a,b} (c)", "바이낸스 rate limit 알려줘", "{query}", long,
    ] {
      let line = try XCTUnwrap(Ask.command(agent, question))
      for shell in ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish"] where FileManager.default.isExecutableFile(atPath: shell) {
        let p = Process(), out = Pipe()
        (p.executableURL, p.arguments, p.standardOutput) = (URL(fileURLWithPath: shell), ["-c", line], out)
        try p.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertEqual(said.trimmingCharacters(in: .whitespaces), question.trimmingCharacters(in: .whitespaces), shell)
      }
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/foray-pwned"))
    XCTAssertEqual(Ask.quoted("-p x"), "' -p x'", "not an option")
    XCTAssertEqual(Ask.quoted("a\u{3}b\nc\u{1b}[0m"), "'a b c [0m'", "no key can be typed into the terminal")
    XCTAssertLessThan(try XCTUnwrap(Ask.command(agent, long)).utf8.count, 900, "a terminal takes 1024 bytes")
  }
  @MainActor func testAskingHasRowsOfItsOwn() {
    _ = NSApplication.shared
    let old = agents, ghostty = Companions.ghostty
    defer { (agents, Companions.ghostty) = (old, ghostty) }
    Companions.ghostty = true
    agents = [Agent(AgentWord(word: "ccy", name: "Claude", resume: "ccyr", continueLast: "ccy --continue", ask: "ccs"))]
    let palette = Palette(Catalog([Command("Other", "/tmp")]), [])
    for text in ["ccs best price of monitors", "ccs search for cats g", "ccs fix it ccy", "ccs 2+2", "ㅊㅊㄴ hello"] {
      palette.type(text)
      XCTAssertEqual(palette.firstForTests?.target.hasPrefix(askTargetPrefix + "ccy:"), true, text)
      palette.replaceApps(Catalog([Command("Other", "/tmp")]))
      XCTAssertEqual(palette.firstForTests?.target.hasPrefix(askTargetPrefix), true, text)
    }
    palette.type("ccs ")
    XCTAssertNil(palette.firstForTests)
    XCTAssertNil(Ask.query("ccs"))
    XCTAssertNil(Ask.query("ccsx hello"))
  }
  func testHotkeysOpenAnything() throws {
    let c = try config(#","hotkeys":{"mute":"ctrl+option+m","snippet:Address":"ctrl+option+a","/System/Applications/Notes.app":"ctrl+option+n"}"#)
    XCTAssertEqual(c.keys.map(\.0), ["ctrl+option+space", "ctrl+option+d", "ctrl+option+n", "ctrl+option+m", "ctrl+option+a"])
    XCTAssertEqual(c.bound.map(\.target), ["https://example.com", "/System/Applications/Notes.app", actionTargetPrefix + "mute", snippetTargetPrefix + "Address"], "the same order as the keys")
    XCTAssertThrowsError(try config(#","hotkeys":{"mute":"ctrl+option+d"}"#))
    XCTAssertNoThrow(try config(#","hotkeys":{"window:left_half":"ctrl+option+l"}"#), "a command whose app is gone doesn't stop Foray")
    for c in Hotkeys.commands { XCTAssertEqual(Hotkeys.target(Hotkeys.id(c.target)), c.target) }
  }
  func testRecordingAndTaking() throws {
    var now = try config("")
    let model = PreferencesModel(now, apply: { _, next in now = next }, clearHistory: {}, performance: { "" }, read: { now }, systemUses: { _ in nil })
    let mute = PreferencesModel.hotkeyRow("mute")
    model.record("ctrl+option+m", for: mute)
    XCTAssertEqual(now.settings.hotkeys, ["mute": "ctrl+option+m"])
    model.record("ctrl+option+d", for: mute)
    XCTAssertEqual(model.clash?.way, .move)
    model.settleClash()
    XCTAssertEqual(now.settings.hotkeys, ["mute": "ctrl+option+d"])
    XCTAssertNil(now.settings.commands[0].key, "moved, not doubled")
    model.record("ctrl+option+d", for: model.draft.commands[0].row)
    model.settleClash()
    XCTAssertNil(now.settings.hotkeys)
    // A snippet keeps its hotkey when renamed and loses it when removed
    XCTAssertNil(model.keep(SnippetEdit(name: "Address", alias: "addr", text: "1 Street\nSeoul")))
    model.record("ctrl+option+a", for: PreferencesModel.hotkeyRow("snippet:Address"))
    var item = model.draft.snippets[0]
    item.name = "Home address"
    XCTAssertNil(model.keep(item))
    XCTAssertEqual(now.settings.hotkeys, ["snippet:Home address": "ctrl+option+a"])
    XCTAssertEqual(now.settings.snippets, [Snippet(name: "Home address", alias: "addr", text: "1 Street\nSeoul")])
    XCTAssertNotNil(model.keep(SnippetEdit(name: "Other", alias: "docs", text: "x")), "docs is a quicklink")
    model.remove(model.draft.snippets[0])
    XCTAssertNil(now.settings.hotkeys)
  }
  func testSnippets() throws {
    defer { Snippets.all = [] }
    Snippets.all = [Snippet(name: "Address", alias: "addr", text: "1 Street"), Snippet(name: "Today", text: "{date} at {time}")]
    XCTAssertEqual(Catalog(Snippets.rows).search("addr").first?.name, "Address")
    XCTAssertEqual(Catalog(Snippets.rows).search("snippet").count, 2)
    XCTAssertEqual(Snippets.text(snippetTargetPrefix + "Address"), "1 Street")
    XCTAssertEqual(Snippets.text(snippetTargetPrefix + "Today", now: Date(timeIntervalSince1970: 0))?.contains("{"), false)
    XCTAssertNil(Snippets.text(snippetTargetPrefix + "Gone"))
    for bad in [#"{"name":"","text":"x"}"#, #"{"name":"a","text":""}"#, #"{"name":"a","alias":"two words","text":"x"}"#, #"{"name":"a","alias":"claude","text":"x"}"#] {
      XCTAssertThrowsError(try config(#","snippets":[\#(bad)]"#), bad)
    }
  }
  func testScreenshotsFolder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root); Actions.screenshots = nil }
    XCTAssertEqual(Actions.screenshots(in: root + "/"), (root as NSString).standardizingPath)
    try FileManager.default.createDirectory(atPath: root + "/Screenshots", withIntermediateDirectories: true)
    XCTAssertTrue(Actions.screenshots(in: root + "/").hasSuffix("/Screenshots"))
    Actions.screenshots = root
    XCTAssertEqual(Actions.folders.first { $0.name == "Screenshots" }?.target, root)
  }
  func testTheNewPhrases() {
    for (text, id) in [("go to sleep", "sleep"), ("시끄러워", "volumedown"), ("너무 시끄러워", "volumedown"), ("잠깐 멈춰", "media:play"), ("noisy", "volumedown")] { XCTAssertEqual(Phrases.row(text)?.target, actionTargetPrefix + id, text) }
  }
}
