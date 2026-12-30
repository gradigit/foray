import Catalog
import AppKit
import XCTest

@testable import Foray

final class ApplicationTests: XCTestCase {
  @MainActor
  func testLiveInstallRenameAndRemoval() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let folder = root.appendingPathComponent("Applications")
    let folders = [folder.path]
    let original = folder.appendingPathComponent("OpenLogi.app")
    let renamed = folder.appendingPathComponent("NewName.app")
    var results = apps(in: folders)
    var event = expectation(description: "install")
    let observer = ApplicationWatch(results, folders: folders) { entries in
      results = entries
      event.fulfill()
    }
    defer { withExtendedLifetime(observer) {} }
    XCTAssertTrue(Catalog(results).search("OpenLogic").isEmpty)
    try fm.createDirectory(at: original, withIntermediateDirectories: true)
    wait(for: [event], timeout: 3)
    XCTAssertEqual(Catalog(results).search("OpenLogic").first?.target, original.path)
    event = expectation(description: "rename")
    try fm.moveItem(at: original, to: renamed)
    wait(for: [event], timeout: 3)
    XCTAssertTrue(Catalog(results).search("OpenLogi").isEmpty)
    XCTAssertEqual(Catalog(results).search("NewName").first?.target, renamed.path)
    event = expectation(description: "remove")
    try fm.removeItem(at: renamed)
    wait(for: [event], timeout: 3)
    XCTAssertTrue(Catalog(results).search("NewName").isEmpty)
  }
}

final class SettingsPaneTests: XCTestCase {
  func testAudioFindsSoundAndMissingPanesDropOut() {
    let panes = settingsPanes(available: ["com.apple.Sound-Settings.extension"])
    XCTAssertEqual(panes.map(\.name), ["Sound"])
    XCTAssertEqual(Catalog(panes).search("audio").first?.url?.scheme, "x-apple.systempreferences")
  }
}

final class AliasHintTests: XCTestCase {
  func testHintShownOnlyWhenNameDoesNotExplainMatch() {
    let cc = Command("Control Center", "x-apple.systempreferences:x", aliases: ["menu bar"])
    XCTAssertEqual(cc.matchedAlias(for: "menu"), "menu bar")
    XCTAssertNil(cc.matchedAlias(for: "control"))
    XCTAssertNil(cc.matchedAlias(for: "cent"))
    let sound = Command("Sound", "x", aliases: ["audio", "volume"])
    XCTAssertEqual(sound.matchedAlias(for: "vol"), "volume")
  }
}

let testWords = [
  AgentWord(word: "ccy", name: "Claude", resume: "ccyr", continueLast: "ccy --continue"),
  AgentWord(word: "cdy", name: "Codex", resume: "cdyr", continueLast: "cdyr --last"),
  AgentWord(word: "cdyw", name: "Codex · work", resume: "cdywr", continueLast: "cdywr --last"),
]

final class ProjectTests: XCTestCase {
  /// What someone else's Mac has: none of the companion apps, no ~/Projects, no Chrome.
  func testShippedSettingsNeedNothingOfOurs() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("commands.json")
    let shipped = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
    for c in shipped.commands { XCTAssertTrue(c.target.hasPrefix("https://") || c.target == "commands.json", c.target) }
    XCTAssertNil(shipped.projectFolders)
    XCTAssertNil(shipped.commandBrowser)
    XCTAssertEqual(shipped.agentWords, AgentWord.defaults)
  }
  func testMissingCompanionsHideTheirRows() {
    agents = testWords.map(Agent.init)
    defer { Companions.refresh { _ in true }; Companions.veil = true }
    Companions.refresh { _ in true }
    let all = Set(Actions.shared.rows.map(\.name))
    XCTAssertTrue(all.isSuperset(of: ["Left Half", "Spotify Next Track", "Toggle Now Playing Overlay"]))
    Companions.refresh { _ in false }
    Companions.veil = false
    let few = Set(Actions.shared.rows.map(\.name))
    XCTAssertTrue(few.isDisjoint(with: ["Left Half", "Spotify Next Track", "Toggle Now Playing Overlay"]))
    XCTAssertTrue(few.isSuperset(of: ["Lock Mac", "Stay Awake with Lid Closed", "Caffeinate", "Media Next"]))
    XCTAssertNil(agentIntent("ccy term"))
    XCTAssertNil(SpotifySearch.query("sp jazz"))
    XCTAssertNil(VeilAsk.query("veil clock"))
    Companions.refresh { $0 == "com.spotify.client" }
    XCTAssertTrue(Actions.shared.rows.contains { $0.name == "Spotify Next Track" })
    XCTAssertFalse(Actions.shared.rows.contains { $0.name == "Toggle Now Playing Overlay" })
  }
  func testLidAwakeGoesOnAfterAnUpdateOnly() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    XCTAssertEqual(LidAwake.resumed("", asked: now, now: now), .distantFuture)
    XCTAssertEqual(LidAwake.resumed("1003600", asked: now, now: now)?.timeIntervalSince1970, 1_003_600)
    XCTAssertNil(LidAwake.resumed("999999", asked: now, now: now), "its time was up")
    XCTAssertNil(LidAwake.resumed("", asked: nil, now: now), "a crash, not an update")
    XCTAssertNil(LidAwake.resumed("", asked: now - 600, now: now), "an update that never restarted it")
  }
  /// The copied command in each shell, with a stand-in for sudo: the rule file it would install.
  func testLidCommandRunsInEveryShell() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sudo = dir.appendingPathComponent("sudo")
    try Data("#!/bin/sh\nif [ \"$1\" = visudo ]; then exec /usr/sbin/visudo -cf \"$3\"; fi\necho \"$@\" > \"\(dir.path)/args\"; cat \"$8\"\n".utf8).write(to: sudo)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sudo.path)
    for shell in ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish"] where FileManager.default.isExecutableFile(atPath: shell) {
      let p = Process(), out = Pipe()
      p.executableURL = URL(fileURLWithPath: shell)
      p.arguments = ["-c", PermissionsPage.command]
      p.environment = ["PATH": dir.path + ":/usr/bin:/bin:/usr/sbin", "HOME": dir.path]
      (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
      try p.run()
      let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      p.waitUntilExit()
      XCTAssertTrue(text.contains(NSUserName() + " ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0\n"), shell + text)
      let args = (try? String(contentsOf: dir.appendingPathComponent("args"), encoding: .utf8)) ?? ""
      XCTAssertTrue(args.hasPrefix("install -m 0440 -o root -g wheel ") && args.hasSuffix("/etc/sudoers.d/foray-pmset\n"), args)
    }
  }
  func testAgentCommands() {
    let claude = Agent(AgentWord.defaults[0]), mine = Agent(testWords[0])
    XCTAssertEqual([claude.command(.new), claude.command(.resume), claude.command(.continueLast)], ["claude", "claude --resume", "claude --continue"])
    XCTAssertEqual([mine.command(.new), mine.command(.resume)], ["ccy", "ccyr"])
  }
  func testAgentPrefixAndProjectListing() throws {
    agents = testWords.map(Agent.init)
    XCTAssertNil(agentPrefix("ccy"))
    XCTAssertEqual(agentSuffix("term ccyr")?.rest, "term")
    XCTAssertEqual(agentSuffix("term ccyr")?.resume, true)
    XCTAssertEqual(agentSuffix("term ㅊ쵸")?.agent.alias, "ccy")
    XCTAssertNil(agentSuffix("ccy"))
    XCTAssertNil(agentSuffix("my notes"))
    XCTAssertEqual(agentPrefix("ㅊ쵸 ㅅㄷ느")?.agent.alias, "ccy")
    XCTAssertEqual(agentPrefix("ㅊ쵹 term")?.resume, true)
    XCTAssertEqual(Ranking.prefixes("ㅅㄷ"), ["t", "te"])
    XCTAssertEqual(agentPrefix("ccy term")?.agent.alias, "ccy")
    XCTAssertEqual(agentPrefix("ccy term")?.resume, false)
    XCTAssertEqual(agentPrefix("CDYWR  quick")?.resume, true)
    XCTAssertEqual(agentPrefix("cdywr quick")?.rest, "quick")
    XCTAssertEqual(agents[1].command(.continueLast), "cdyr --last")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root.appendingPathComponent("repo-b"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
    fm.createFile(atPath: root.appendingPathComponent("notes.txt").path, contents: Data())
    defer { try? fm.removeItem(at: root) }
    let found = projects(in: [root.path], suffix: "")
    XCTAssertEqual(found.map(\.name), ["repo-b"])
    XCTAssertTrue(isProject(found[0], roots: [root.path]))
  }
}

final class RankingTests: XCTestCase {
  func testSinglePickLeadsForTwoWeeks() {
    let r = Ranking(url: nil)
    r.record(target: "tailscale", query: "ta", now: 0)
    let day = 86_400.0
    XCTAssertGreaterThanOrEqual(r.learned("ta", now: 13.9 * day)["tailscale"] ?? 0, Catalog.leadCutoff)
    XCTAssertLessThan(r.learned("ta", now: 15 * day)["tailscale"] ?? 0, Catalog.leadCutoff)
  }

  let day = 86_400.0
  func testDecayQueryMemoryAndAliasPriority() {
    let r = Ranking(url: nil)
    let now = 1_000_000_000.0
    // Old habit: Telegram used 6 times a month ago. New: TerminalKit twice today.
    for _ in 0..<6 { r.record(target: "/tg", query: "", now: now - 30 * day) }
    for _ in 0..<2 { r.record(target: "/kit", query: "te", now: now) }
    let b = r.boosts(now: now)
    XCTAssertGreaterThan(b["/kit"] ?? 0, b["/tg"] ?? 0)
    // Query memory uses the longest remembered prefix: "ter" falls back to "te".
    XCTAssertNotNil(r.learned("terminal", now: now)["/kit"])
    XCTAssertTrue(r.learned("x", now: now).isEmpty)
    // Modes are separate.
    XCTAssertTrue(r.boosts(mode: "agent", now: now).isEmpty)

    let items = [
      Command("Telegram", "/tg"), Command("TerminalKit", "/kit"),
      Command("Tester", "/tester", aliases: ["te"]),
    ]
    var catalog = Catalog(items)
    catalog.setBoosts(["/kit": 99, "/tg": 0])
    // An explicit alias always wins, whatever the learning.
    XCTAssertEqual(catalog.search("te", learned: ["/kit": 99]).first?.target, "/tester")
    // Among equal prefix matches, the learned pick wins.
    var plain = Catalog(Array(items.prefix(2)))
    XCTAssertEqual(plain.search("t").first?.target, "/tg")
    XCTAssertEqual(plain.search("t", learned: ["/kit": 99]).first?.target, "/kit")
    plain.setBoosts(["/kit": 40])
    XCTAssertEqual(plain.search("t").first?.target, "/kit")
    XCTAssertEqual(catalog.byUsage.first?.target, "/kit")
  }
}

final class WebTests: XCTestCase {
  func testURLDetectionEnginesAndTempFolders() throws {
    XCTAssertEqual(typedURL("youtube.com")?.absoluteString, "https://youtube.com")
    XCTAssertEqual(typedURL("github.com/foo?x=1")?.host, "github.com")
    XCTAssertEqual(typedURL("localhost:3000")?.absoluteString, "http://localhost:3000")
    XCTAssertEqual(typedURL("https://wiki.example.com/x")?.host, "wiki.example.com")
    XCTAssertNil(typedURL("node.js tutorial"))
    XCTAssertNil(typedURL("README.md"))
    XCTAssertNil(typedURL("slack"))
    XCTAssertEqual(engineName("https://www.google.com/search?q={query}"), "Google")
    XCTAssertEqual(engineName("https://duckduckgo.com/?q={query}"), "Duckduckgo")
    XCTAssertEqual(
      searchURL("https://duckduckgo.com/?q={query}", "a&b 한글")?.absoluteString,
      "https://duckduckgo.com/?q=a%26b%20%ED%95%9C%EA%B8%80")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root.appendingPathComponent("repo"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    // Temp folders come from the real home folder; ~/ai-temp exists on this Mac.
    let found = projects(in: [root.path], suffix: "-temp").map(\.name)
    XCTAssertTrue(found.contains("repo"))
    if fm.fileExists(atPath: NSHomeDirectory() + "/ai-temp") { XCTAssertTrue(found.contains("ai-temp")) }
  }
}

final class ExtrasTests: XCTestCase {
  func testTimersEmoji() {
    XCTAssertEqual(Timers.shared.typedRow("timer 25m tea")?.name, "Start 25 min timer — tea")
    XCTAssertEqual(Timers.shared.typedRow("timer 2h")?.name, "Start 2 h timer")
    XCTAssertNil(Timers.shared.typedRow("timer soon"))
    XCTAssertTrue(Emoji.all.count > 1000)
    XCTAssertTrue(Emoji.catalog.search("thumbs up").first?.name.hasPrefix("👍") == true)
  }

  func testRowIconIsSmallAndDrawn() {
    let icon = rowIcon(NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app"))
    XCTAssertEqual(icon.size, NSSize(width: 22, height: 22))
    XCTAssertEqual(icon.representations.map(\.pixelsWide), [22, 44])
    let rep = icon.representations[1] as! NSBitmapImageRep
    XCTAssertGreaterThan(rep.colorAt(x: 22, y: 22)!.alphaComponent, 0.9)
    XCTAssertEqual(rep.colorAt(x: 0, y: 0)!.alphaComponent, 0, accuracy: 0.1)
  }
}
