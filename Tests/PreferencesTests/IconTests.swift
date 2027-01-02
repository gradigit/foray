import AppKit
import Catalog
import XCTest
@testable import Foray

final class IconTests: XCTestCase {
  func testEverySignExists() {
    for sign in Icons.signs.values.map(\.0) + Icons.panes.values.map(\.0) + Icons.places.values {
      XCTAssertNotNil(NSImage(systemSymbolName: sign, accessibilityDescription: nil), sign)
    }
  }
  func testEveryCommandHasASignOfItsOwn() {
    let ids = Actions.shared.rows.filter { $0.target.hasPrefix(actionTargetPrefix) }.map { String($0.target.dropFirst(actionTargetPrefix.count)) }
    XCTAssertGreaterThan(ids.count, 15)
    for id in ids where !id.hasPrefix("spotify:") && !id.hasPrefix("window:") && !id.hasPrefix("output:") && !id.hasPrefix("input:") {  // Spotify's rows wear its icon
      XCTAssertTrue(Icons.signs[id] != nil || Addons.all.contains { $0.signs[id] != nil }, id)
    }
    XCTAssertEqual(Set(Icons.signs.values.map(\.0)).count, Icons.signs.count, "no sign twice")
    for (name, id, _) in Actions.layouts where !["undo", "send_left", "send_right"].contains(id) { XCTAssertNotNil(Icons.part(id), name) }
  }
  func testForaysRowsSayForay() {
    let foray = Icons.image(for: Command("Foray Settings", settingsTarget), ext: "")
    for row in [Updates.row, FirstRun.row] {
      XCTAssertTrue(row.name.contains("Foray"), row.name)
      XCTAssertTrue(Icons.image(for: row, ext: "") === foray)
    }
    XCTAssertFalse(Icons.image(for: Command("Lock Mac", actionTargetPrefix + "lock"), ext: "") === foray)
    XCTAssertTrue(Updates.row.aliases?.contains("update") == true)
  }
  func testOneIconIsDrawnOnce() {
    let a = Command("Team", "https://a.com"), b = Command("Wiki", "https://b.com")
    XCTAssertTrue(Icons.image(for: a, ext: "") === Icons.image(for: b, ext: ""))
  }
}
