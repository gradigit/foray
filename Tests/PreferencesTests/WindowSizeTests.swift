import AppKit
import Catalog
import XCTest
@testable import Foray

/// The windows keep the size they were given. With 1.0.0 the update window grew to the height of the display as soon as
/// there was a release to describe, and could not be made smaller.
final class WindowSizeTests: XCTestCase {
  @MainActor func testTheUpdateWindowKeepsItsSizeWhateverItSays() throws {
    _ = NSApplication.shared
    let news = Updates.News(version: "9.9.9", notes: String(repeating: "• Something changed in this version, and here is what.\n", count: 60), page: URL(string: "https://github.com")!)
    let short = Updates.News(version: "9.9.9", notes: "• One thing.", page: news.page)
    let updates = Updates(defaults: UserDefaults(suiteName: "foray-window-test")!, current: "1.0.0") { nil }
    defer { UserDefaults().removePersistentDomain(forName: "foray-window-test") }
    let made = UpdateWindow(updates), window = made.window
    XCTAssertTrue(window.styleMask.contains(.resizable))
    let states: [(String, Updates.Phase, Updates.News?)] = [
      ("looking", .looking, nil), ("offer", .idle, news), ("short offer", .idle, short), ("getting", .getting(0.4), news), ("newest", .newest, nil),
      ("failed", .failed("No connection.", looking: true), nil),
    ]
    for (name, phase, what) in states {
      updates.pose(phase, news: what)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      window.layoutIfNeeded()
      XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, UpdateWindow.size, name)
    }
    window.setContentSize(NSSize(width: 640, height: 700))
    updates.pose(.idle, news: news)
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, NSSize(width: 640, height: 700), "a size the person chose stays")
  }

  @MainActor func testTheWelcomeWindowKeepsItsSizeOnEveryStep() throws {
    _ = NSApplication.shared
    let host = FirstRun.Host(catalog: { Catalog([Command("Calendar", "/System/Applications/Calendar.app")]) }, shortcut: { "option+space" }, use: { _ in }, openLauncher: {})
    defer { UserDefaults().removePersistentDomain(forName: "foray-window-test") }
    let model = FirstRunModel(host, defaults: UserDefaults(suiteName: "foray-window-test")!), made = FirstRunWindow(model) {}
    for step in FirstRunModel.Step.allCases {
      model.pose(step)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      made.window.layoutIfNeeded()
      XCTAssertEqual(made.window.contentRect(forFrameRect: made.window.frame).size, FirstRunWindow.size, "\(step)")
    }
  }
}
