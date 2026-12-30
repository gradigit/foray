import AppKit
import XCTest

@testable import Foray

final class GlassTests: XCTestCase {
  @MainActor
  func testClippingFollowsFinishAndResize() throws {
    _ = NSApplication.shared
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 750, height: 474),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let content = surface(panel, glossy: false)
    let root = try XCTUnwrap(panel.contentView as? LauncherSurface)
    for glossy in [false, true, false] {
      applyFinish(panel, glossy: glossy)
      let material = try XCTUnwrap(root.backdrop)
      XCTAssertEqual(root.subviews.count, 2)
      XCTAssertTrue(root.subviews.last === content)
      let useGloss =
        glossy && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
      if useGloss {
        XCTAssertEqual((material as? NSGlassEffectView)?.style, .clear)
      } else {
        let frost = try XCTUnwrap(material as? NSVisualEffectView)
        XCTAssertEqual(frost.material, .sidebar)
        XCTAssertEqual(frost.blendingMode, .behindWindow)
        XCTAssertEqual(content.layer?.borderWidth, 0)
      }
      for height in [172, 474] {
        panel.setContentSize(NSSize(width: 750, height: height))
        for view in [root, material, content] {
          XCTAssertEqual(view.frame.size, panel.contentView?.bounds.size)
          let layer = try XCTUnwrap(view.layer)
          XCTAssertTrue(layer.masksToBounds)
          XCTAssertEqual(layer.cornerCurve, .continuous)
          XCTAssertEqual(layer.cornerRadius, useGloss ? 28 : 16)
          XCTAssertGreaterThan(layer.cornerRadius, 0)
        }
      }
    }
  }
}
