import AppKit
import Catalog
import XCTest
@testable import Foray

final class SpokenTests: XCTestCase {
  /// Rows are drawn as pictures, so their words must reach VoiceOver another way.
  @MainActor func testRowsAndTheBottomLineSayTheirWords() throws {
    _ = NSApplication.shared
    let palette = Palette(Catalog([Command("Team calendar", "https://example.com", aliases: ["cal"]), Command("Notes", "/System/Applications/Notes.app")]), [])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    let views = all(try XCTUnwrap(palette.panelForTests.contentView))
    palette.type("cal")
    let row = try XCTUnwrap(views.compactMap { $0 as? ResultRow }.first)
    XCTAssertEqual(row.accessibilityLabel(), "Team calendar, Quicklink")
    XCTAssertEqual(row.accessibilityRole(), .button)
    let foot = try XCTUnwrap(views.compactMap { $0 as? FooterLabel }.first)
    XCTAssertTrue(foot.isAccessibilityElement())
    XCTAssertFalse((foot.accessibilityLabel() ?? "").isEmpty)
    palette.type("notes")
    XCTAssertEqual(row.accessibilityLabel(), "Notes, Application")
  }
}
