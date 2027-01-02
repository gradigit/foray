import AppKit
import Catalog
import FilesCore
import XCTest
@testable import Foray

/// A made-up home folder. The real one is never read here.
final class FilesTests: XCTestCase {
  private var top: URL!, home: URL!, file: URL!
  private var open = [Files]()
  override func setUpWithError() throws {
    top = FileManager.default.temporaryDirectory.appendingPathComponent("foray-files-\(UUID().uuidString)")
    home = top.appendingPathComponent("home").resolvingSymlinksInPath()
    file = top.appendingPathComponent("list/files.index")
    for p in [
      "Projects/garden/research/binance-rate-limits.md", "Projects/garden/research/notes.md", "Projects/web/node_modules/binance/index.js", "Projects/web/src/rateLimit.ts",
      "Documents/Tax Return 2026.pdf", "Documents/회의 보고서 최종.pdf", "Documents/plan.txt", "Downloads/IMG_2041.png", ".config/tool/settings.toml", "Library/Caches/binance.db",
      "Music/Music/Media/song.mp3", "Music/mine.wav", "Library/Mobile Documents/com~apple~CloudDocs/Cloud budget.xlsx", "Pictures/Mine.photoslibrary/inside.jpg", ".ssh/id_secret",
    ] { try make(p) }
  }
  override func tearDown() {
    open.forEach { $0.close(); for k in ["filesJournal", "filesUnread"] { UserDefaults.standard.removeObject(forKey: k + $0.root) } }
    open = []
    try? FileManager.default.removeItem(at: top)
  }
  private func make(_ path: String) throws {
    let url = home.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: url)
  }
  private func files() -> Files {
    let f = Files(root: home.path, file: file, latency: 0.05)
    open.append(f)
    f.use(true)
    wait("the list") { f.ready }
    f.settle()
    return f
  }
  private func wait(_ what: String, _ test: () -> Bool) {
    let end = Date().addingTimeInterval(15)
    while !test(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    XCTAssertTrue(test(), what)
  }
  private func names(_ f: Files, _ text: String, _ endings: [String]? = nil) -> [String] { f.now(text, endings: endings).map(\.command.name) }

  func testFindsByPartsOfNameAndFolderInAnyOrder() {
    let f = files()
    for text in ["binance rate", "limits binance", "garden limits", "RATE binance", "research/binance", "binanse", "bniance", "binancee limts", "ㅠㅑㅜ뭋ㄷ"] {
      XCTAssertEqual(names(f, text).first, "binance-rate-limits.md", text)
    }
    XCTAssertEqual(names(f, "ratelimit").first, "rateLimit.ts", "the whole word before one with a slip")
    XCTAssertEqual(names(f, "tax 2026").first, "Tax Return 2026.pdf")
    XCTAssertEqual(names(f, "garden").first, "garden", "folders too")
    XCTAssertEqual(names(f, "settings toml").first, "settings.toml", "and hidden ones")
    XCTAssertEqual(names(f, "cloud budget").first, "Cloud budget.xlsx", "iCloud Drive")
    XCTAssertEqual(names(f, "binance qqqq"), [])
    XCTAssertEqual(names(f, "a"), [], "one letter is no search")
  }
  func testKorean() {
    let f = files()
    for text in ["회의", "보고서 회의", "최종 회의", "회읭", "회의 보고ㅅ", "ghldml", "ghldml qhrhtj", "회의".decomposedStringWithCanonicalMapping] { XCTAssertEqual(names(f, text).first, "회의 보고서 최종.pdf", text) }
  }
  func testKeysToHangul() {
    for (keys, word) in [("ghldml", "회의"), ("dkssud", "안녕"), ("rkqtdl", "값이"), ("rkqtl", "갑시"), ("Qkfrk", "빨가"), ("dOrl", "얘기"), ("dlTek", "있다")] { XCTAssertEqual(Dubeolsik.hangul(keys), word, keys) }
    for keys in ["rate", "plan", "k", "", "dks1"] { XCTAssertNil(Dubeolsik.hangul(keys), keys) }
  }
  func testLeavesOutWhatNobodyLooksFor() {
    let f = files()
    XCTAssertEqual(names(f, "binance").sorted(), ["binance-rate-limits.md"], "node_modules and the Library")
    for text in ["inside", "secret", "caches", "song"] { XCTAssertEqual(names(f, text), [], text) }
    XCTAssertEqual(names(f, "node_modules"), ["node_modules"], "the folder itself is there")
  }
  func testOnlyDocuments() {
    XCTAssertEqual(names(files(), "research", ["md"]), [], "a file needs a word of its own")
    XCTAssertEqual(names(files(), "garden notes", ["md"]), ["notes.md"])
    XCTAssertEqual(names(files(), "plan", ["md"]), [])
  }
  func testNewMovedAndGone() throws {
    let f = files(), fm = FileManager.default
    try make("Documents/deep/er/Quarterly.key")
    wait("a new file in new folders") { f.settle(); return names(f, "quarterly") == ["Quarterly.key"] }
    try fm.moveItem(at: home.appendingPathComponent("Documents/deep"), to: home.appendingPathComponent("Downloads/moved"))
    wait("its folder moved") { f.settle(); return f.now("quarterly").first?.command.target.hasSuffix("Downloads/moved/er/Quarterly.key") == true }
    try fm.removeItem(at: home.appendingPathComponent("Downloads/moved"))
    wait("gone") { f.settle(); return names(f, "quarterly").isEmpty }
    // Another folder takes the place of this one under the same name
    try make("new/garden/fresh.md")
    try fm.removeItem(at: home.appendingPathComponent("Projects/garden"))
    try fm.moveItem(at: home.appendingPathComponent("new/garden"), to: home.appendingPathComponent("Projects/garden"))
    wait("replaced") { f.settle(); return names(f, "projects fresh") == ["fresh.md"] && names(f, "binance limits").isEmpty }
  }
  func testWhatChangedWhileForayWasClosed() throws {
    let f = files()
    f.close()
    let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    try make("Documents/Written meanwhile.md")
    let g = files()
    wait("found") { g.settle(); return names(g, "meanwhile") == ["Written meanwhile.md"] }
    XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, written, "without reading everything again")
  }
  func testADamagedListIsReadAgain() throws {
    files().close()
    let whole = try Data(contentsOf: file)
    for bad in [Data(), Data("no list".utf8), whole.dropLast(9), Data(repeating: 0xff, count: whole.count)] {
      try bad.write(to: file)
      XCTAssertNil(ff_open(file.path))
      let f = files()
      XCTAssertEqual(names(f, "tax return"), ["Tax Return 2026.pdf"])
      f.close()
    }
  }
  func testOnlyYouCanReadTheListAndOffDeletesIt() throws {
    let f = files()
    XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    f.use(false)
    f.close()
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }
  func testAFolderThatWontOpenIsNoFailure() throws {
    let shut = home.appendingPathComponent("Documents/shut")
    try make("Documents/shut/hidden away.txt")
    chmod(shut.path, 0)
    defer { chmod(shut.path, 0o700) }
    XCTAssertEqual(names(files(), "plan"), ["plan.txt"])
  }
  /// macOS asks about Documents and nobody answers for a while.
  func testAQuestionNobodyAnswersHoldsUpOnlyItsFolder() throws {
    let yes = DispatchSemaphore(value: 0)
    func asking() -> Files {
      let f = Files(root: home.path, file: file, latency: 0.05)
      f.tryOpen = { path in if path.hasSuffix("Documents") { yes.wait() }; return true }
      open.append(f)
      f.use(true)
      wait("the list") { f.ready }
      return f
    }
    let f = asking()
    XCTAssertEqual(names(f, "binance rate"), ["binance-rate-limits.md"])
    try make("Documents/later.txt")
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    f.settle()
    XCTAssertEqual(names(f, "later") + names(f, "tax return"), [], "not opened")
    f.close()
    let g = asking()  // Foray restarted, still no answer
    XCTAssertEqual(names(g, "tax return"), [])
    yes.signal()
    yes.signal()
    wait("read once allowed") { g.settle(); return names(g, "later") == ["later.txt"] && names(g, "tax return") == ["Tax Return 2026.pdf"] }
  }
  /// Any other folder may turn out to be one macOS asks about.
  private static let shut = NSCondition()
  private static var closed = true
  func testAFolderThatNeverAnswersIsLeftOut() throws {
    FilesTests.closed = true
    ff_opening = { path in
      guard String(cString: path!).hasSuffix("Projects/web") else { return }
      FilesTests.shut.lock()
      while FilesTests.closed { FilesTests.shut.wait() }
      FilesTests.shut.unlock()
    }
    defer { ff_opening = nil }
    let f = Files(root: home.path, file: file, latency: 0.05)
    f.tryOpen = { path in
      if path.hasSuffix("Projects/web") { FilesTests.shut.lock(); while FilesTests.closed { FilesTests.shut.wait() }; FilesTests.shut.unlock() }
      return true
    }
    open.append(f)
    f.use(true)
    wait("the list") { f.ready }
    XCTAssertEqual(names(f, "binance rate"), ["binance-rate-limits.md"])
    XCTAssertEqual(names(f, "web ratelimit"), [])
    FilesTests.shut.lock()
    FilesTests.closed = false
    FilesTests.shut.broadcast()
    FilesTests.shut.unlock()
    wait("read once it answers") { f.settle(); return names(f, "web ratelimit") == ["rateLimit.ts"] }
  }
  func testOnlyTheLastSearchAnswers() {
    let f = files()
    var answers = [String]()
    for text in ["bin", "bina", "binance"] { f.search(text) { _ in answers.append(text) } }
    wait("an answer") { !answers.isEmpty }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(answers, ["binance"])
  }
  func testPlace() {
    XCTAssertEqual(Files.place(NSHomeDirectory() + "/Documents/a.pdf"), "~/Documents")
    XCTAssertEqual(Files.place(NSHomeDirectory() + "/Projects/a long name here/another/research/a.pdf"), "…/a long name here/another/research")
  }

  // MARK: In the launcher

  private func launcher(_ settings: String = "") throws -> Palette {
    let json = #"{"toggle":"ctrl+option+space","findFiles":true,"folders":[],"commands":[]\#(settings)}"#
    let base = Catalog([Command("Tax helper", "/Applications/Tax helper.app"), Command("Slack", "/Applications/Slack.app")])
    let ui = Palette(base, [])
    ui.reload(base, try JSONDecoder().decode(Settings.self, from: Data(json.utf8)))
    return ui
  }
  func testFilesComeBelowAppsAndReturnKeepsItsMeaning() throws {
    let usual = Files.shared
    Files.shared = files()
    defer { Files.shared = usual }
    let ui = try launcher()
    ui.type("tax")
    XCTAssertEqual(ui.rowsForTests.first?.name, "Tax helper")
    wait("the file") { ui.rowsForTests.contains { $0.name == "Tax Return 2026.pdf" } }
    XCTAssertEqual(ui.rowsForTests.map(\.name), ["Tax helper", "Tax Return 2026.pdf", "Search Google for “tax”"])
    ui.type("binance rate")
    wait("the file") { ui.rowsForTests.count > 1 }
    XCTAssertEqual(ui.rowsForTests.map(\.name), ["Search Google for “binance rate”", "binance-rate-limits.md"], "nothing else matches, so Return still searches the web")
    ui.replaceApps(Catalog([Command("Slack", "/Applications/Slack.app")]))
    XCTAssertEqual(ui.rowsForTests.count, 2, "an app that changes takes no files away")
    ui.type("/binance")
    wait("only files") { ui.rowsForTests.map(\.name) == ["binance-rate-limits.md"] }
    ui.type("/binance r")
    XCTAssertEqual(ui.rowsForTests.count, 1, "still there while the next letter is looked up")
    ui.type("?limits")
    wait("documents") { ui.rowsForTests.map(\.name) == ["binance-rate-limits.md"] }
    for text in ["ta", "12*3", "timer 5m tax", ":tax", "k tax", "g tax", "theme tax"] {
      ui.type(text)
      RunLoop.main.run(until: Date().addingTimeInterval(0.06))
      XCTAssertFalse(ui.rowsForTests.contains { $0.target.contains("/foray-files-") }, text)
    }
  }
  func testNeverShownNamesStayAway() throws {
    let usual = Files.shared
    Files.shared = files()
    defer { Files.shared = usual }
    let ui = try launcher(#","ignoredFiles":["NOTES.md"]"#)
    ui.type("/garden notes")
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(ui.rowsForTests.map(\.name), [])
  }
}
