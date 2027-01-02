import AppKit
import Catalog
import XCTest
@testable import Foray

final class AddonTests: XCTestCase {
  private final class Pretend: Addon {
    var changed: (() -> Void)?, lefts = 0, chosen: [String?] = [], shown: [String] = []
    func takes(_ text: String) -> Bool { text.hasPrefix("zz ") }
    func rows(_ text: String) -> (rows: [Command], more: Bool) { ([Command("One", "zz:1"), Command("Two", "zz:2")].filter { text == "zz " || $0.name.lowercased().hasPrefix(text.dropFirst(3)) }, false) }
    func title(_ text: String) -> String? { "Pretend" }
    func start(_ text: String) -> String? { text == "zz " ? "zz:2" : nil }
    func left() { lefts += 1 }
    func owns(_ target: String) -> Bool { target.hasPrefix("zz:") }
    func detail(_ target: String) -> String { "Made up" }
    func gallery(_ target: String) -> CGFloat? { 100 }
    func run(_ row: Command, from text: String, _ modifier: NSEvent.ModifierFlags?) -> AddonDoes { .type("zz two") }
    func selected(_ target: String?) { chosen.append(target) }
    var commands: [AddonCommand] { [AddonCommand(feature: .system, name: "Do Zz", id: "zz", aliases: ["zed"])] }
    func types(_ id: String) -> String? { id == "zz" ? "zz " : nil }
    func heard(_ uri: String?) -> () -> Bool { { uri == "new" } }
  }
  @MainActor func testAnAddonHasItsRowsCommandsAndPreview() throws {
    _ = NSApplication.shared
    let old = Addons.all, own = Pretend()
    Addons.all = [own]
    defer { Addons.all = old }
    let palette = Palette(Catalog([Command("Zz Top", "/tmp")]), [])
    func see<T>(_ name: String, as: T.Type) throws -> T { try XCTUnwrap(Mirror(reflecting: palette).children.first { $0.label == name }?.value as? T) }
    func press(_ key: Selector) -> Bool { palette.control(NSTextField(), textView: NSTextView(), doCommandBy: key) }
    palette.type("zz ")
    let before = own.lefts
    XCTAssertEqual(try see("matches", as: [Command].self).map(\.target), ["zz:1", "zz:2"])
    XCTAssertEqual(try see("selected", as: Int.self), 1, "starts where it says")
    XCTAssertFalse(palette.showsApps("zz "))
    XCTAssertTrue(press(#selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(palette.addonGallery)
    XCTAssertTrue(press(#selector(NSResponder.cancelOperation(_:))))
    XCTAssertFalse(palette.addonGallery, "Escape closes only the preview")
    palette.open(Command("One", "zz:1"))
    XCTAssertEqual(try see("matches", as: [Command].self).map(\.target), ["zz:2"], "it typed for you")
    XCTAssertEqual(own.lefts, before, "not while its own words stand there")
    palette.type("top")
    XCTAssertEqual(own.lefts, before + 1)
    XCTAssertTrue(Actions.shared.rows.contains { $0.name == "Do Zz" })
    Actions.shared.disabled = [.system]
    defer { Actions.shared.disabled = [] }
    XCTAssertFalse(Actions.shared.rows.contains { $0.name == "Do Zz" })
  }
}
