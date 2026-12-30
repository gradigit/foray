import AppKit
import Catalog
import XCTest

@testable import Foray

final class SettingsTests: XCTestCase {
  let json =
    #"{"toggle":"ctrl+option+space","agent":{"v":4},"commands":[{"name":"Docs","target":"https://example.org","note":"preserve"},{"name":"GitHub","target":"https://github.com"}],"folders":[]}"#
  func testRoundTrip() throws {
    let base = try Configuration(path: "commands.json", data: Data(json.utf8))
    var edit = SettingsDraft(base)
    edit.korean = false
    edit.rows = 5
    edit.commands.swapAt(0, 1)
    edit.commands[1].name = "Reference"
    edit.commands[0].key = "ctrl+option+g"
    edit.commands.append(
      CommandEdit(name: "Search", target: "https://example.org/?q={query}", aliases: "ex, query"))
    let result = try edit.proposal(from: base)
    XCTAssertEqual(result.path, "local.json")
    XCTAssertEqual(result.settings.rows, 5)
    XCTAssertEqual(result.settings.korean, false)
    XCTAssertEqual(result.bound.first?.name, "GitHub")
    XCTAssertEqual(result.settings.commands.last?.aliases, ["ex", "query"])
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: result.data) as? [String: Any])
    XCTAssertEqual((object["agent"] as? [String: Int])?["v"], 4)
    XCTAssertEqual((object["commands"] as? [[String: Any]])?[1]["note"] as? String, "preserve")
  }
  func testAgentWords() throws {
    let base = try Configuration(path: "commands.json", data: Data(json.utf8))
    XCTAssertEqual(base.settings.agentWords, AgentWord.defaults)
    var edit = SettingsDraft(base)
    let same = try JSONSerialization.jsonObject(with: edit.proposal(from: base).data) as? [String: Any]
    XCTAssertNil(same?["agents"], "unchanged defaults stay out of the file")
    var renamed = edit
    renamed.agents[0].word.name = "C"
    XCTAssertEqual(try renamed.proposal(from: base).settings.agentWords[0].resumeCommand, "claude --resume")
    edit.agents.removeLast()
    edit.agents.append(
      AgentEdit(word: AgentWord(word: " gem ", name: "Gemini", resume: "gemr", continueLast: "gem --last")))
    let result = try edit.proposal(from: base)
    XCTAssertEqual(result.settings.agentWords.count, AgentWord.defaults.count)
    XCTAssertEqual(result.settings.agentWords.last?.word, "gem")
    configureProjects(result.settings)
    defer { configureProjects(base.settings) }
    XCTAssertEqual(agentIntent("gem quick")?.agent.label, "Gemini")
    XCTAssertEqual(agentIntent("quick gemr")?.resume, true)
    XCTAssertNil(agentIntent("codex quick"))
    for bad in ["claude", "two words", "", "g"] {
      edit.agents[edit.agents.count - 1].word.word = bad
      XCTAssertThrowsError(try edit.proposal(from: base), bad)
    }
  }
  func testPrivateSaveAndConflict() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let shipped = root.appendingPathComponent("commands.json")
    let personal = root.appendingPathComponent("local.json")
    let base = try Configuration(path: "commands.json", data: Data(json.utf8))
    try base.data.write(to: shipped)
    var draft = SettingsDraft(base)
    draft.rows = 6
    let first = try draft.proposal(from: base)
    try first.save(over: base, in: root)
    XCTAssertEqual(try Data(contentsOf: shipped), base.data)
    XCTAssertEqual(try Data(contentsOf: personal), first.data)
    XCTAssertThrowsError(try first.save(over: base, in: root))
    draft.rows = 5
    let changed = try draft.proposal(from: first)
    try changed.save(over: first, in: root)
    XCTAssertThrowsError(try first.save(over: first, in: root))
    XCTAssertEqual(try Data(contentsOf: personal), changed.data)
  }

  func testInvalidChanges() throws {
    let base = try Configuration(path: "local.json", data: Data(json.utf8))
    var edit = SettingsDraft(base)
    edit.commands[0].key = "option+ctrl+space"
    XCTAssertThrowsError(try edit.proposal(from: base))
    edit.commands[0].key = ""
    edit.commands[0].aliases = "dupe"
    edit.commands[1].aliases = "DUPE"
    XCTAssertThrowsError(try edit.proposal(from: base))
    edit.commands[1].aliases = ""
    edit.rows = 0
    XCTAssertThrowsError(try edit.proposal(from: base))
  }
  func testFilters() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["keep.txt", "ignore.TXT", "other.md"] {
      try Data().write(to: root.appendingPathComponent(name))
    }
    XCTAssertEqual(
      files(in: [root.path], documents: true, extensions: ["txt"], ignoring: ["ignore.txt"]).map(
        \.name), ["keep.txt"])
    let c = Catalog([Command("Slack", "a"), Command("한글", "b")], matchLayouts: false)
    XCTAssertTrue(c.search("님").isEmpty)
    XCTAssertTrue(c.search("gksrmf").isEmpty)
    XCTAssertEqual(c.search("한글").first?.name, "한글")
  }
}

extension SettingsTests {
  func testPrimaryActionUsesCapturedResult() {
    _ = NSApplication.shared
    var target: String?
    let actions = ResultActions(
      Command("Selected", "https://example.org"), open: { target = $0.target }, hide: { XCTFail() })
    withExtendedLifetime(actions) { actions.makeMenu().performActionForItem(at: 0) }
    XCTAssertEqual(target, "https://example.org")
  }
  func testResultMenus() {
    func titles(_ target: String) -> [String] {
      let actions = ResultActions(
        Command("Item", target), open: { _ in XCTFail() }, hide: { XCTFail() })
      return actions.makeMenu().items.map(\.title)
    }
    XCTAssertEqual(
      titles("/Applications/Slack.app"),
      ["Open Application", "Reveal in Finder", "Copy Path", "Copy Name"])
    XCTAssertEqual(titles("https://example.org"), ["Open Link", "Copy Link", "Copy Name"])
    XCTAssertEqual(titles("https://example.org?q={query}"), ["Add Search Terms", "Copy Name"])
    XCTAssertEqual(titles(settingsTarget), ["Open Settings", "Copy Name"])
  }
}
