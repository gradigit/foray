import Catalog
import XCTest

final class Tests: XCTestCase {
  func testPriorities() throws {
    let settings = try JSONDecoder().decode(
      Settings.self,
      from: Data(
        #"{"toggle":"ctrl+space","folders":[],"commands":[{"name":"GitHub","target":"https://github.com","aliases":["gh"]}]}"#
          .utf8))
    let c = Catalog([Command("Gigantic Hotel", "a"), Command("GHQ", "b")] + settings.commands)
    XCTAssertEqual(c.search("GH").map(\.name), ["GitHub", "GHQ", "Gigantic Hotel"])
    XCTAssertTrue(c.search("xyz").isEmpty)
    XCTAssertEqual(Catalog(Array(repeating: Command("a", "a"), count: 30)).search("a").count, 8)
    XCTAssertNil(Command("script", "javascript://bad").url)
  }
  func testScopes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["AGENTS.md", "report.HTML", "budget.pdf", ".hidden", "README.MDX"] {
      try Data().write(to: root.appendingPathComponent(name))
    }
    XCTAssertEqual(files(in: [root.path], documents: false).map(\.name), ["budget.pdf"])
    XCTAssertEqual(files(in: [root.path], documents: true).count, 3)
  }
}

extension Tests {
  func testNaturalQueries() {
    let names = [
      "Advanced Metrics", "Activity Monitor", "Ghostty", "Ghostty Here", "ChatGPT",
      "Visual Studio Code", "TerminalKit", "Résumé.pdf", "한글 문서",
    ]
    let c = Catalog(names.map { Command($0, $0) })
    for (q, want) in [
      ("monitor activity", "Activity Monitor"), ("mon act", "Activity Monitor"),
      ("gohstty", "Ghostty"), ("ghossty", "Ghostty"), ("ghosttyy", "Ghostty"),
      ("ghosty", "Ghostty"),
      ("  CHAT  gpt ", "ChatGPT"), ("vs code", "Visual Studio Code"), ("term-kit", "TerminalKit"),
      ("résume", "Résumé.pdf"), ("문서 한글", "한글 문서"), ("한글문서", "한글 문서"),
    ] {
      XCTAssertEqual(c.search(q).first?.name, want, q)
    }
    XCTAssertTrue(c.search("ghzztty").isEmpty)
    XCTAssertTrue(c.search("zz").isEmpty)
    XCTAssertEqual(c.search(" ", limit: 12).count, names.count)
  }
  func testOrderAndLimits() {
    let c = Catalog([
      Command("GH", "app"), Command("GitHub", "url", aliases: ["gh"]),
      Command("Gothic House", "a"), Command("Graph", "b"),
    ])
    XCTAssertEqual(c.search("gh").map(\.name).prefix(3), ["GitHub", "GH", "Gothic House"])
    XCTAssertEqual(c.search("gh", limit: 1).first?.target, "url")
    XCTAssertTrue(c.search("gh", limit: 0).isEmpty)
    XCTAssertFalse(c.search("ph").contains { $0.name == "GitHub" })
  }
}

extension Tests {
  func testTwoSetKeyboard() {
    let c = Catalog([
      Command("Slack", "a"), Command("카카오톡", "b"), Command("한글 문서.pdf", "c"),
      Command("Work", "d", aliases: ["업무", "codex"]), Command("값", "e"),
      Command("과일", "f"), Command("까치", "g"),
    ])
    for (q, want) in [
      ("ㄴ", "Slack"), ("니", "Slack"), ("님", "Slack"), ("님ㅊ", "Slack"),
      ("님차", "Slack"), ("ㄴㅣㅁㅊㅏ", "Slack"), ("님ck", "Slack"),
      ("님차".decomposedStringWithCanonicalMapping, "Slack"),
      ("zkzkdhxhr", "카카오톡"), ("카카오", "카카오톡"), ("한ㄱ", "한글 문서.pdf"),
      ("gksrmf", "한글 문서.pdf"), ("djqan", "Work"), ("채ㅇㄷㅌ", "Work"),
      ("rkqt", "값"), ("rhkdlf", "과일"), ("Rkcl", "까치"),
    ] {
      XCTAssertEqual(c.search(q).first?.name, want, q)
    }
  }

  func testLiteralBeforeLayout() {
    let c = Catalog([Command("Slack", "a"), Command("님차", "b"), Command("님", "c")])
    XCTAssertEqual(c.search("님").map(\.name), ["님", "님차", "Slack"])
    XCTAssertEqual(c.search("slack").map(\.name), ["Slack", "님차"])
    XCTAssertEqual(c.search("님차", limit: 1).first?.name, "님차")
  }
}

extension Tests {
  func testAdaptiveBoundaries() {
    var catalog = Catalog([
      Command("Calendar", "a"), Command("Calculator", "b"),
      Command("Settings", "c", aliases: ["ca"]),
    ])
    XCTAssertEqual(catalog.search("cal").first?.name, "Calendar")
    catalog.learn("Calculator", count: 1)
    XCTAssertEqual(catalog.search("cal").first?.name, "Calculator")
    XCTAssertEqual(catalog.search("ca").first?.name, "Settings")
    XCTAssertEqual(catalog.search("calendar").first?.name, "Calendar")
    XCTAssertEqual(
      Catalog(catalog.items, counts: ["Calculator": 8]).search("cal").first?.name, "Calculator")
  }

  func testLiteralPrefixSurvivesLearning() {
    let long = "님" + String(repeating: "a", count: 60)
    let c = Catalog(
      [Command("Slack", "a", aliases: ["sla"]), Command(long, "b")], counts: ["Slack": 8])
    XCTAssertEqual(c.search("님").first?.name, long)
  }

  func testQuicklinkArguments() {
    let link = Command("Find", "https://example.org/search?q={query}", aliases: ["gh"])
    let catalog = Catalog([link, Command("GH Test", "local")])
    XCTAssertNil(catalog.search("gh ").first?.url)
    XCTAssertEqual(
      catalog.search("GH 한 & +#?").first?.url?.absoluteString,
      "https://example.org/search?q=%ED%95%9C%20%26%20%2B%23%3F")
    XCTAssertNil(Command("Invalid", "https://{query}.example.org").resolve("a"))
    XCTAssertNil(Command("Invalid", "file:///tmp/?q={query}").resolve("a"))
    XCTAssertNil(Command("Invalid", "https://x/?q={query}&b={query}").resolve("a"))
  }

  func testRowsSharingATargetAllLearn() {
    var c = Catalog([
      Command("Documents", "/docs"), Command("Screen Sharing", "/share"), Command("Screenshots", "/docs"),
    ])
    XCTAssertEqual(c.search("scr", learned: ["/docs": 72, "/share": 28]).first?.name, "Screenshots")
    XCTAssertEqual(c.search("do", learned: ["/docs": 72]).first?.name, "Documents")
    c.setBoosts(["/docs": 60])
    XCTAssertEqual(c.byUsage.map(\.name), ["Documents", "Screenshots", "Screen Sharing"])
    c.setBoosts([:])
    c.setBoost("/docs", 60)
    XCTAssertEqual(c.byUsage.map(\.name), ["Documents", "Screenshots", "Screen Sharing"])
  }

  func testLearnedPrefixLiftsWordMatch() {
    let c = Catalog([
      Command("Chess", "chess"), Command("ChatGPT", "gpt"), Command("Google Chrome", "chrome"),
      Command("ch", "exact"),
    ])
    XCTAssertEqual(c.search("ch").first?.name, "ch")
    XCTAssertEqual(c.search("ch", learned: ["chrome": 24]).first?.name, "Google Chrome")
    XCTAssertEqual(c.search("ch", learned: ["chrome": 50, "gpt": 300]).map(\.name).prefix(2), ["ChatGPT", "Google Chrome"])
    XCTAssertEqual(c.search("ch", learned: ["chrome": Catalog.leadCutoff - 1]).first?.name, "ch")
    XCTAssertEqual(c.search("ch", learned: ["chrome": Catalog.leadCutoff]).first?.name, "Google Chrome")
    let exact = Catalog([Command("1Password", "1p", aliases: ["op"]), Command("OpenLogi", "ol")])
    XCTAssertEqual(exact.search("op", learned: ["ol": 99]).first?.name, "1Password")
    let noExact = Catalog(Array(c.items.prefix(3)))
    XCTAssertEqual(noExact.search("ch", learned: ["chrome": 99]).first?.name, "Google Chrome")
    let alias = Catalog([Command("Caffeinate", "caf", aliases: ["caffeine"]), Command("Google Chrome", "chrome")])
    XCTAssertEqual(alias.search("c").first?.name, "Caffeinate")
    XCTAssertEqual(alias.search("c", learned: ["chrome": 99]).first?.name, "Google Chrome")
    XCTAssertEqual(alias.search("caffeine", learned: ["chrome": 99]).first?.name, "Caffeinate")
  }
}
