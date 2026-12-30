import AppKit
import XCTest

@testable import Foray

final class PlacementTests: XCTestCase {
  private let screen = NSRect(x: -1440, y: 40, width: 1440, height: 860)
  private let full = NSSize(width: 750, height: 492)

  func testDefaultReferencePosition() {
    let visible = NSRect(x: 0, y: 0, width: 1710, height: 1074)
    let point = Placement().origin(
      display: 1, visible: visible, size: NSSize(width: 750, height: 474))
    XCTAssertEqual(point, NSPoint(x: 480, y: 466))
  }

  func testResizeKeepsTopAndRespectsDisplay() {
    var placement = Placement()
    let original = placement.origin(display: 1, visible: screen, size: full)
    placement.remember(NSRect(x: -1300, y: 250, width: 750, height: 492), display: 1)
    let small = NSSize(width: 750, height: 178)
    XCTAssertEqual(
      placement.origin(display: 1, visible: screen, size: small), NSPoint(x: -1300, y: 564))
    XCTAssertEqual(
      placement.origin(display: 1, visible: screen, size: full), NSPoint(x: -1300, y: 250))
    XCTAssertEqual(placement.origin(display: 2, visible: screen, size: full), original)
    placement.reset(1)
    XCTAssertEqual(placement.origin(display: 1, visible: screen, size: full), original)
  }

  func testClampsAtDockAndAfterMonitorChanges() {
    var placement = Placement()
    placement.remember(NSRect(x: -300, y: 45, width: 750, height: 178), display: 1)
    XCTAssertEqual(
      placement.origin(display: 1, visible: screen, size: full), NSPoint(x: -750, y: 40))
    placement.remember(NSRect(x: -2000, y: 650, width: 750, height: 492), display: 1)
    XCTAssertEqual(
      placement.origin(display: 1, visible: screen, size: full), NSPoint(x: -1440, y: 408))
  }
}

final class SnapTests: XCTestCase {
  func testPreviewCaptureReleaseAndOption() {
    var axis = SnapAxis()
    func drag(_ delta: CGFloat, bypass: Bool = false) -> CGFloat {
      axis.align(-1095 + delta, length: 750, min: -1440, max: 0, bypass: bypass)
    }
    XCTAssertEqual(drag(29), -1066)
    XCTAssertNil(axis.guide)
    XCTAssertEqual(drag(22), -1073)
    XCTAssertEqual(axis.guide, -720)
    XCTAssertFalse(axis.locked)
    XCTAssertEqual(drag(8), -1095)
    XCTAssertTrue(axis.locked)
    XCTAssertEqual(drag(-14), -1095)
    XCTAssertEqual(drag(-17), -1112)
    XCTAssertEqual(drag(4), -1095)
    XCTAssertEqual(drag(4, bypass: true), -1091)
    XCTAssertNil(axis.guide)
    XCTAssertEqual(drag(12), -1083)
  }

  func testEdgeTargetsRespectVisibleFrame() {
    var axis = SnapAxis()
    XCTAssertEqual(axis.align(62, length: 492, min: 40, max: 900, bypass: false), 56)
    XCTAssertEqual(axis.guide, 56)
    XCTAssertEqual(axis.align(391, length: 492, min: 40, max: 900, bypass: false), 392)
    XCTAssertEqual(axis.guide, 884)
    XCTAssertEqual(axis.align(14, length: 750, min: 0, max: 740, bypass: false), 14)
    XCTAssertNil(axis.guide)
  }
}
