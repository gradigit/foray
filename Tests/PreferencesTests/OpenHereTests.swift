import XCTest

@testable import Foray

final class OpenHereTests: XCTestCase {
  func testKeepsRelativePlaceAndFits() {
    let source = CGRect(x: 0, y: 25, width: 1000, height: 800)
    let target = CGRect(x: -2000, y: -500, width: 2000, height: 1200)
    XCTAssertEqual(
      OpenHere.placed(CGRect(x: 250, y: 225, width: 500, height: 400), from: source, to: target),
      CGRect(x: -1250, y: -100, width: 500, height: 400))
    let big = OpenHere.placed(CGRect(x: 0, y: 0, width: 3000, height: 1400), from: source, to: target)
    XCTAssertEqual(big, target)
    let off = OpenHere.placed(CGRect(x: 900, y: 25, width: 500, height: 400), from: source, to: target)
    XCTAssertTrue(target.contains(off))
  }

  func testNewFolderWindowIsCenteredAndDoesNotCoverAnother() {
    let target = CGRect(x: 2560, y: -695, width: 3840, height: 2135)
    let size = CGSize(width: 920, height: 492)
    let first = OpenHere.placed(CGRect(origin: target.origin, size: size), from: .zero, to: target)
    XCTAssertEqual(first.size, size)
    XCTAssertEqual(first.midX, target.midX, accuracy: 1)
    XCTAssertEqual(first.midY, target.midY, accuracy: 1)
    XCTAssertEqual(FolderWindows.free(first, []), first)
    let taken = [first.origin, first.offsetBy(dx: 24, dy: 24).origin]
    XCTAssertEqual(FolderWindows.free(first, taken), first.offsetBy(dx: 48, dy: 48))
  }

  func testReadsFinderBounds() {
    var corners: [Int16] = [-280, 4020, 212, 4940]  // Top, left, bottom, right.
    let bounds = NSAppleEventDescriptor(descriptorType: AE.code("qdrt"), bytes: &corners, length: 8)!
    XCTAssertEqual(FolderWindows.rect(bounds), CGRect(x: 4020, y: -280, width: 920, height: 492))
  }
}
