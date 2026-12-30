import XCTest

@testable import Foray

final class GhosttyTabTests: XCTestCase {
  func testSaysWhetherTheTabJoined() {
    XCTAssertTrue(ghosttyTabJoined("tab 17 18"))
    XCTAssertFalse(ghosttyTabJoined("tab 17 17"))
    XCTAssertTrue(ghosttyTabJoined("window"))
  }

  func testScriptCompiles() throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
    p.arguments = ["-o", NSTemporaryDirectory() + "foray-tab-\(UUID().uuidString).scpt", "-e", ghosttyTabScript]
    try p.run()
    p.waitUntilExit()
    XCTAssertEqual(p.terminationStatus, 0)
    try? FileManager.default.removeItem(atPath: p.arguments![1])
  }

  func testSkipsTheReadyAgentsWindow() {
    XCTAssertTrue(ghosttyTabScript.contains(SpareAgent.title))
    XCTAssertFalse(ghosttyTabScript.contains("front window"))
  }

  func testFullWindowsGetNoMoreTabs() {
    XCTAssertTrue(ghosttyTabScript.contains("(count of tabs of w) < 10 then"))
  }
}
