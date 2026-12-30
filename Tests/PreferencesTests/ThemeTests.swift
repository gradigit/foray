import AppKit
import Catalog
import XCTest
@testable import Foray

final class ThemeTests: XCTestCase {
  override func tearDown() { Theme.choose(nil) }

  func testTryingIsNotChoosing() {
    var changes = 0
    let seen = NotificationCenter.default.addObserver(forName: Theme.changed, object: nil, queue: nil) { _ in changes += 1 }
    defer { NotificationCenter.default.removeObserver(seen) }
    Theme.choose("glass")
    Theme.try("condense")
    XCTAssertEqual([Theme.chosen.id, Theme.current.id], ["glass", "condense"])
    Theme.try("condense")
    Theme.try(nil)
    XCTAssertEqual(Theme.current.id, "glass")
    XCTAssertEqual(changes, 3, "the same theme again redraws nothing")
    Theme.choose("no such theme")
    XCTAssertEqual(Theme.current.id, "classic")
  }

  @MainActor func testTypingThemeListsThemAndKeepsItsRows() throws {
    _ = NSApplication.shared
    let palette = Palette(Catalog([Command("Theme Park", "/tmp")]), [])
    Theme.choose("last-light")
    palette.type("theme")
    let rows = try XCTUnwrap(Mirror(reflecting: palette).children.first { $0.label == "matches" }?.value as? [Command])
    XCTAssertEqual(rows.map(\.target), Theme.all.map { themeTargetPrefix + $0.id })
    XCTAssertEqual(Mirror(reflecting: palette).children.first { $0.label == "selected" }?.value as? Int, Theme.all.firstIndex { $0.id == "last-light" }, "starts on the one in use")
    XCTAssertFalse(palette.showsApps("theme"))
    XCTAssertTrue(palette.showsApps("themes park"))
    XCTAssertEqual(Theme.current.id, "last-light", "a hidden launcher tries nothing")
  }

  @MainActor func testTabOpensAThemesGalleryAndEscapeClosesIt() throws {
    _ = NSApplication.shared
    let palette = Palette(Catalog([Command("Theme Park", "/tmp")]), [])
    func press(_ key: Selector) -> Bool { palette.control(NSTextField(), textView: NSTextView(), doCommandBy: key) }
    func selected() -> Int? { Mirror(reflecting: palette).children.first { $0.label == "selected" }?.value as? Int }
    let tab = #selector(NSResponder.insertTab(_:)), escape = #selector(NSResponder.cancelOperation(_:))
    Theme.choose("glass")
    palette.type("theme")
    XCTAssertTrue(press(tab))
    XCTAssertNotNil(palette.gallery)
    let before = try XCTUnwrap(selected())
    XCTAssertTrue(press(#selector(NSResponder.moveDown(_:))))
    XCTAssertEqual(selected(), before + 1)
    XCTAssertNotNil(palette.gallery, "the arrows go on to the next theme")
    XCTAssertTrue(press(escape))
    XCTAssertNil(palette.gallery)
    XCTAssertEqual(selected(), before + 1, "Escape closes only the gallery")
    XCTAssertTrue(press(tab))
    XCTAssertTrue(press(tab))
    XCTAssertNil(palette.gallery, "Tab closes it too")
    XCTAssertTrue(press(tab))
    palette.type("themes park")
    XCTAssertNil(palette.gallery, "typing something else closes it")
    XCTAssertEqual(Theme.chosen.id, "glass", "looking is not choosing")
  }

  @MainActor func testClearShowsOnlyItsFieldUntilAsked() throws {
    _ = NSApplication.shared
    let palette = Palette(Catalog([Command("Theme Park", "/tmp/a"), Command("Other", "/tmp/b")]), [])
    func height() -> CGFloat? { (Mirror(reflecting: palette).children.first { $0.label == "panel" }?.value as? NSPanel)?.frame.height }
    func selected() -> Int? { Mirror(reflecting: palette).children.first { $0.label == "selected" }?.value as? Int }
    func press(_ key: Selector) { _ = palette.control(NSTextField(), textView: NSTextView(), doCommandBy: key) }
    palette.type("")
    let list = try XCTUnwrap(height())
    XCTAssertGreaterThan(list, 100, "Classic starts with its list")
    Theme.choose("clear")
    XCTAssertEqual(height(), 56)
    press(#selector(NSResponder.insertNewline(_:)))
    XCTAssertEqual(height(), list, "Return shows the list, and opens nothing that couldn't be seen")
    XCTAssertEqual(selected(), 0)
    palette.type("park")
    XCTAssertGreaterThan(try XCTUnwrap(height()), 56)
    Theme.choose("classic")
    palette.type("")
    XCTAssertEqual(height(), list)
    Theme.choose("clear")
    Theme.choose("glass")
    XCTAssertEqual(height(), list, "every other theme keeps its list")
  }

  /// The field's own editor, typed into as the input method does: Korean is composed letter by letter.
  @MainActor func testTypingThroughTheEditorAndComposingKorean() throws {
    _ = NSApplication.shared
    let palette = Palette(Catalog([Command("Slack", "/tmp/a"), Command("한글", "/tmp/b"), Command("Notes", "/tmp/c")]), []), panel = palette.panelForTests
    func find(_ v: NSView) -> NSTextField? { (v as? NSTextField)?.isEditable == true ? v as? NSTextField : v.subviews.lazy.compactMap(find).first }
    let field = try XCTUnwrap(panel.contentView.flatMap(find))
    XCTAssertTrue(panel.makeFirstResponder(field))
    let editor = try XCTUnwrap(panel.firstResponder as? SearchEditor)
    func first() -> String? { (Mirror(reflecting: palette).children.first { $0.label == "matches" }?.value as? [Command])?.first?.name }
    for theme in ["classic", "clear"] {
      Theme.choose(theme)
      for text in ["ㅎ", "하", "한", "한ㄱ", "한그", "한글"] {
        editor.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(field.stringValue, text)
      }
      XCTAssertEqual(first(), "한글")
      editor.insertText("slack", replacementRange: editor.markedRange())
      XCTAssertFalse(editor.hasMarkedText())
      XCTAssertEqual([field.stringValue, first()], ["slack", "Slack"])
      editor.insertText("x", replacementRange: NSRange(location: 5, length: 0))
      XCTAssertEqual(field.stringValue, "slackx")
      editor.deleteBackward(nil)
      XCTAssertEqual([editor.string, first()], ["slack", "Slack"])
      editor.insertText("", replacementRange: NSRange(location: 0, length: 5))
      XCTAssertEqual(field.stringValue, "")
    }
  }

  func testTheFileNamesATheme() throws {
    let text = try String(contentsOfFile: "commands.json", encoding: .utf8)
    let i = try XCTUnwrap(text.firstIndex(of: "{"))
    func config(_ theme: String) throws -> Configuration {
      try Configuration(path: "commands.json", data: Data((text[...i] + "\"theme\": \"\(theme)\"," + text[text.index(after: i)...]).utf8), creatingPrivateFile: true)
    }
    XCTAssertEqual(try config("glass").settings.theme, "glass")
    XCTAssertEqual(try config("gone").settings.theme, "gone", "a theme that was deleted must not cost you your settings")
    Theme.choose("gone")
    XCTAssertEqual(Theme.current.id, "classic")
  }

  // MARK: Themes made of files

  private func home() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("foray-themes-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url); Theme.reload(url) }
    return url
  }
  private func starter(_ home: URL, _ id: String = "rainy-day") throws -> URL {
    let to = home.appendingPathComponent(id)
    try FileManager.default.copyItem(at: XCTUnwrap(Theme.resource("ThemeStarter")), to: to)
    return to
  }
  private func edit(_ folder: URL, _ file: String, _ change: (String) -> String) throws {
    let url = folder.appendingPathComponent(file)
    try change(String(contentsOf: url, encoding: .utf8)).write(to: url, atomically: true, encoding: .utf8)
  }

  func testTheStarterPassesItsOwnCheck() throws {
    let (theme, said) = ThemeCheck.run(try starter(try home()))
    XCTAssertEqual(theme?.name, "Tide")
    // Not its speed: that is the machine's, and a shared one such as GitHub's can be many times slower
    XCTAssertEqual(said.filter { !$0.hasPrefix("Scene:") && !$0.hasPrefix("Advice: keep the scene under") }, [])
    XCTAssertNotNil(theme?.icon)
    XCTAssertNotNil(theme?.mark)
  }

  func testMistakesAreSaidInWords() throws {
    let home = try home()
    func said(_ id: String, _ file: String, _ change: (String) -> String) throws -> String {
      let folder = try starter(home, id)
      try edit(folder, file, change)
      return ThemeCheck.run(folder).said.joined(separator: "\n")
    }
    XCTAssertTrue(try said("a", "theme.json") { $0.replacingOccurrences(of: "#eef8f6", with: "white") }.contains("\"dark.ink\": \"white\" is not a colour"))
    XCTAssertTrue(try said("b", "theme.json") { $0.replacingOccurrences(of: "\"accent\": \"#ffcf7a\",", with: "") }.contains("\"dark.accent\" is missing"))
    XCTAssertTrue(try said("c", "theme.json") { $0.replacingOccurrences(of: "\"radius\"", with: "\"raduis\"") }.contains("\"raduis\" means nothing"))
    XCTAssertTrue(try said("d", "theme.json") { $0.replacingOccurrences(of: "#a9c6c4", with: "#2a3a3a") }.contains("dark dim has a contrast"))
    XCTAssertTrue(try said("e", "theme.json") { String($0.dropLast(3)) }.contains("not valid JSON"))
    XCTAssertTrue(ThemeCheck.run(try starter(home, "Bad Name")).said.joined().contains("use a-z"))
    let shader = try said("f", "scene.metal") { $0.replacingOccurrences(of: "return s.place", with: "return colour + s.place") }
    XCTAssertTrue(shader.contains("does not compile") && shader.contains("colour"), shader)
    let line = try XCTUnwrap(String(contentsOf: home.appendingPathComponent("f/scene.metal"), encoding: .utf8).components(separatedBy: "\n").firstIndex { $0.contains("return colour") }) + 1
    XCTAssertTrue(shader.contains(":\(line):"), "names the line in their file: " + shader)
  }

  func testSavingAThemeShowsItAndABrokenOneKeepsTheLastGood() throws {
    let home = try home()
    Theme.choose("rainy-day")
    XCTAssertEqual(Theme.current.id, "classic")
    let folder = try starter(home)
    var changes = 0
    let seen = NotificationCenter.default.addObserver(forName: Theme.changed, object: nil, queue: nil) { _ in changes += 1 }
    defer { NotificationCenter.default.removeObserver(seen) }
    Theme.reload(home)
    XCTAssertEqual([Theme.current.id, Theme.all.last?.id], ["rainy-day", "rainy-day"], "the one in the settings appears once it is there")
    Theme.reload(home)
    XCTAssertEqual(changes, 1, "nothing new, nothing drawn")
    try edit(folder, "theme.json") { $0.replacingOccurrences(of: "Tide", with: "Rainy Day!") }
    Theme.reload(home)
    XCTAssertEqual([Theme.current.name, "\(changes)"], ["Rainy Day!", "2"])
    try edit(folder, "theme.json") { _ in "{" }
    Theme.reload(home)
    XCTAssertEqual(Theme.current.name, "Rainy Day!")
    try FileManager.default.removeItem(at: folder)
    Theme.reload(home)
    XCTAssertEqual(Theme.current.id, "classic")
  }

  func testAThemeCantReplaceOneOfForays() throws {
    let home = try home()
    _ = try starter(home, "glass")
    Theme.reload(home)
    XCTAssertEqual(Theme.all.filter { $0.id == "glass" }.map(\.name), ["Glass"])
  }

  /// Classic is what most people see first, so its scene is held to what the guide asks of others.
  func testTheSystemThemesScenesMoveWithProgressAndRest() throws { try ["classic", "clear"].forEach(checkScene) }
  private func checkScene(_ id: String) throws {
    let device = try graphics(), theme = try XCTUnwrap(Theme.named(id)), scene = try XCTUnwrap(try theme.scene?(device) as? CustomScene)
    XCTAssertNil(theme.dark, "its launcher keeps the system's own colours")
    func pixels(_ change: (inout SceneState) -> Void) throws -> Data {
      var s = SceneState()
      (s.place, s.time, s.size) = (.firstRun, 30, CGSize(width: 760, height: 320))
      change(&s)
      return try XCTUnwrap(SceneView.picture(theme, s, scene: scene)?.dataProvider?.data as Data?)
    }
    let start = try pixels { _ in }
    XCTAssertEqual(start, try pixels { _ in }, "the same state is the same picture")
    XCTAssertNotEqual(start, try pixels { $0.progress = 1 })
    XCTAssertNotEqual(start, try pixels { ($0.text, $0.event) = ("Calendar", 5) })
    XCTAssertNotEqual(start, try pixels { $0.dark = false })
    XCTAssertLessThan(scene.lastMilliseconds, 12, "above this Foray switches a scene off")
    print("Scene of \(id):", scene.lastMilliseconds, "ms")
    var s = SceneState()
    s.time = 30
    XCTAssertFalse(scene.moves(s))
  }

  func testAnySceneRests() throws {
    let device = try graphics()
    let scene = try CustomScene(device, "float3 scene(float2 p, constant Scene &s, texture2d<float> t) { return float3(s.time); }", rest: 5, font: nil, ground: [.black, .white])
    var s = SceneState()
    s.time = 1
    XCTAssertTrue(scene.moves(s))
    s.time = 100
    XCTAssertFalse(scene.moves(s))
    s.event = 1
    XCTAssertTrue(scene.moves(s))
  }
}
