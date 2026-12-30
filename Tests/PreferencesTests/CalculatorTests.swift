import AppKit
import Catalog
import XCTest

@testable import Foray

final class CalculatorTests: XCTestCase {
  private func check(_ cases: [(String, String)], line: UInt = #line) {
    for (text, answer) in cases {
      let row = Calculator.row(text)
      XCTAssertEqual(row?.name, "= " + answer, text, line: line)
      XCTAssertEqual(row?.target, "foray-copy:" + answer, text, line: line)
    }
  }
  func testArithmetic() {
    check([
      ("2+2", "4"), (" 2 + 2 = ", "4"), ("=2+2", "4"), ("2+3*4", "14"), ("(2+3)*4", "20"),
      ("0.1+0.2", "0.3"), ("10/4", "2.5"), ("1/3", "0.333333333333"), ("2/3*3", "2"),
      ("1/3*3-1", "0"), ("5-8", "-3"), ("-5+3", "-2"), ("3--2", "5"), ("5x3", "15"), ("5 x 3", "15"),
      ("6×7", "42"), ("8÷2", "4"), ("7−2", "5"), ("1,234+1", "1235"), ("1,234,567.5*2", "2469135"),
      ("2^10", "1024"), ("2**10", "1024"), ("5²", "25"), ("-2^2", "-4"), ("2^3^2", "512"),
      ("2^-2", "0.25"), ("2^64", "18446744073709551616"), ("0^0", "1"), ("2^0.5", "1.41421356237"),
      ("123456789012345.67+0.01", "123456789012345.68"), ("100000000000000/3", "33333333333333.33"),
      ("10^20/3", "3.33333333333e19"), ("10^50", "1e50"), ("1e3+1", "1001"), (".5+.5", "1"),
      ("10%3", "1"), ("10 mod 3", "1"), ("-7 mod 3", "2"), ("5!", "120"), ("6/2(1+2)", "9"),
      ("0xff+1", "256"), ("24/7", "3.42857142857"), ("1-1", "0"), ("2024-12", "2012"),
      ("５＋３", "8"),
    ])
  }
  func testLargeNumbersAreExactOrShownRounded() {
    check([
      ("10^15 mod 7", "6"), ("9999999999999999 mod 7", "3"), ("2^64 mod 7", "2"), ("10^50 mod 7", "2"),
      ("-(2^64) mod 7", "5"), ("7 mod -3", "-2"), ("5.5 mod 0.1", "0"), ("2 mod 10^30", "2"),
      ("sqrt(2) mod 1", "0.414213562373"), ("2^100", "1267650600228229401496703205376"),
      ("2^128", "3.40282366921e38"), ("3^81", "4.43426488243e38"), ("100!", "9.33262154439e157"),
      ("33!", "8683317618811886495518194401280000000"),
    ])
    // 3^100 has already lost its last digits, so there is no honest remainder.
    XCTAssertNil(Calculator.row("3^100 mod 7"))
  }
  func testShortcutsPeopleType() {
    check([
      ("1 cup to oz", "8 fl oz"), ("350 ml to oz", "11.8349079456 fl oz"), ("100 g to oz", "3.52739619496 oz"),
      ("5'11 in cm", "180.34 cm"), ("5 ft 11 to cm", "180.34 cm"), ("5' 10 1/2\" to cm", "179.07 cm"),
      ("2 1/2 cups to ml", "591.47059125 mL"), ("5 1/2 in to cm", "13.97 cm"), ("2 1/2 * 2", "5"),
      ("1 year to months", "12 months"), ("18 months to years", "1.5 years"),
      ("1h 30m to min", "90 min"), ("90m to h", "1.5 h"), ("2h to m", "120 min"), ("90 m to km", "0.09 km"),
    ])
    for text in ["5 ft 30 to cm", "7 24/7", "5 ft in"] { XCTAssertNil(Calculator.row(text), text) }
  }
  func testPercentages() {
    check([
      ("200 + 10%", "220"), ("200-15%", "170"), ("20% of 50", "10"), ("20% off 50", "40"),
      ("50*10%", "5"), ("5%", "0.05"), ("10%+5%", "0.15"), ("100+10%+5", "115"),
      ("100+10%*5", "100.5"),
    ])
  }
  func testFunctionsAndConstants() {
    check([
      ("sqrt(144)", "12"), ("sqrt 16 + 9", "13"), ("√2", "1.41421356237"), ("√4^2", "4"),
      ("sqrt(2)^2", "2"), ("sqrt(2)^2-2", "0"), ("2pi", "6.28318530718"), ("sin(pi)", "0"),
      ("sin(30°)", "0.5"), ("cos(60 deg)", "0.5"), ("log(1000)", "3"), ("log2(8)", "3"),
      ("log10(100)", "2"), ("ln(e)", "1"), ("cbrt(27)", "3"), ("round(2.5)", "3"),
      ("floor(-1.5)", "-2"), ("ceil(1.2)", "2"), ("abs(-3)", "3"),
    ])
  }
  func testConversions() {
    check([
      ("5 mi to km", "8.04672 km"), ("5mi in km", "8.04672 km"), ("10 km to miles", "6.21371192237 mi"),
      ("convert 5 KM to MI", "3.10685596119 mi"), ("5 km -> m", "5000 m"), ("1,000 m to km", "1 km"),
      ("72f to c", "22.2222222222 °C"), ("100 c in f", "212 °F"), ("-40 °C to °F", "-40 °F"),
      ("0 k to c", "-273.15 °C"), ("37℃ to f", "98.6 °F"),
      ("10 in in cm", "25.4 cm"), ("5 cm in in", "1.96850393701 in"), ("12 in to ft", "1 ft"),
      ("5 ft 10 in to cm", "177.8 cm"), ("5'10\" to cm", "177.8 cm"), ("6 lb 3 oz to kg", "2.806602789375 kg"),
      ("1 h 30 min to min", "90 min"), ("2*3 ft in in", "72 in"), ("1/2 cup to ml", "118.29411825 mL"),
      ("5 lb to g", "2267.96185 g"), ("500 mg to g", "0.5 g"), ("8 oz to ml", "236.5882365 mL"),
      ("100 sq ft to m2", "9.290304 m²"), ("10 m² to ft²", "107.639104167 ft²"),
      ("30평 to m2", "99.173553719 m²"), ("100 km/h to mph", "62.1371192237 mph"),
      ("10 m/s to km/h", "36 km/h"), ("90 min to hours", "1.5 h"), ("1 gb to mb", "1000 MB"),
      ("1 GiB to MiB", "1024 MiB"), ("100 Mbps to MB/s", "12.5 MB/s"), ("8 Mb to MB", "1 MB"),
      ("180 deg to rad", "3.14159265359 rad"), ("1 kwh to kj", "3600 kJ"), ("1 atm to kpa", "101.325 kPa"),
    ])
  }
  func testKoreanLayout() {
    check([("5 ㅡㅑ 새 ㅏㅡ", "8.04672 km"), ("ㄴㅂㄱㅅ(16)", "4")])
  }
  func testOrdinarySearchesHaveNoAnswer() {
    for text in [
      "", " ", "=", "slack", "한글", "님", "42", "-5", "(5)", "1.5", "0.5.1", "1password", "7 zip", "3d",
      "e", "pi", "x", "c++", "2+", "2+(3", "2+3)", "5 5", "1/0", "0^-1", "5 mod 0", "sqrt(-1)",
      "tan(90°)", "/5+3", "?5+3", "k 5+3", "g 5+3", "gh 2+2", "caf 30m", "slack g", "100 g", "5 km",
      "5 km to", "5 km to kg", "9 to 5", "2 in 1", "5 ft in", "2026-12-27",
      "2026/12/27", "010-1234-5678", "192.168.0.1", "1,5+2", "notes 2+2", "9^9^9", "101!",
      "logitech", "sin city", "youtube.com", "90°", "10% battery",
      String(repeating: "(", count: 5000),
    ] {
      XCTAssertNil(Calculator.row(text), "\(text) → \(Calculator.row(text)?.name ?? "")")
    }
  }
  func testDisabledFeature() {
    Actions.shared.disabled = [.calculator]
    defer { Actions.shared.disabled = [] }
    XCTAssertNil(Calculator.row("2+2"))
  }
  /// A tab, song or app that changes in the background reloads the app list. "sp " and "veil " lost their rows to it.
  @MainActor
  func testModesKeepTheirRowsWhenAppsReload() throws {
    _ = NSApplication.shared
    let catalog = Catalog([Command("Veil", "/Applications/Veil.app"), Command("Spotify", "/Applications/Spotify.app"), Command("Kit", "/tmp")])
    let palette = Palette(catalog, [])
    func member<T>(_ name: String) throws -> T {
      try XCTUnwrap(Mirror(reflecting: palette).children.first { $0.label == name }?.value as? T)
    }
    let field: NSTextField = try member("field")
    for text in ["sp ", "veil ", "veil clock", "k ", ": smile", "g slack"] {
      field.stringValue = text
      palette.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
      let before: [Command] = try member("matches")
      palette.replaceApps(catalog)
      let after: [Command] = try member("matches")
      XCTAssertEqual(after.map(\.target), before.map(\.target), text)
    }
    field.stringValue = "kit"
    palette.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    palette.replaceApps(Catalog([Command("Kitchen", "/tmp/k")]))
    let apps: [Command] = try member("matches")
    XCTAssertEqual(apps.first?.name, "Kitchen", "an app search does follow the new list")
  }
  func testKeyHints() {
    XCTAssertEqual(KeyHints.spoken("↩ Play · ⌘↩ Queue · ⇥ Open · esc Back"), "Play: ↩, Queue: ⌘ ↩, Open: Tab, Back: Esc")
    XCTAssertTrue(KeyHints.text("↩ Play · ⇥ Open").string.hasSuffix("Play"), "next to the panel's own ↩ key")
  }
  /// The real palette, never shown: type, reload apps.
  @MainActor
  func testAnswerIsFirstAndSurvivesReload() throws {
    _ = NSApplication.shared
    // An app named like the query must not outrank the answer.
    let catalog = Catalog([Command("2+2", "/tmp"), Command("Slack", "/Applications/Slack.app")])
    let palette = Palette(catalog, [])
    func member<T>(_ name: String) throws -> T {
      try XCTUnwrap(Mirror(reflecting: palette).children.first { $0.label == name }?.value as? T)
    }
    let field: NSTextField = try member("field")
    // "5 lb to g" also ends in the web search word.
    for (text, answer) in [("2+2", "4"), ("5 lb to g", "2267.96185 g")] {
      field.stringValue = text
      palette.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
      var rows: [Command] = try member("matches")
      XCTAssertEqual(rows.first?.name, "= " + answer)
      palette.replaceApps(catalog)
      rows = try member("matches")
      XCTAssertEqual(rows.first?.name, "= " + answer)
      XCTAssertEqual(rows.filter { $0.target.hasPrefix(copyTargetPrefix) }.count, 1)
    }
    for (text, target) in [("g 5+3", searchTargetPrefix + "5+3"), ("slack g", searchTargetPrefix + "slack")] {
      field.stringValue = text
      palette.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
      let rows: [Command] = try member("matches")
      XCTAssertEqual(rows.first?.target, target)
    }
  }
}
