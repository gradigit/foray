import AppKit
import Catalog

/// Something of your own in the launcher: a prefix with rows, commands, or a player it can ask. Foray's Spotify is made the same way
/// (SpotifySearch.swift), to read as an example. Put Swift files into
/// Sources/Foray/Own, which git ignores, with an `@objc(ForayOwnAddons)` class among them that is an `OwnAddons`, and build: they are part of your Foray.
/// A release is never built with them (scripts/build-app). Everything here runs while someone types: no disk, network or subprocess in the
/// calls marked quick.
protocol Addon: AnyObject {
  /// New rows for what is on screen: call it on the main thread.
  var changed: (() -> Void)? { get set }
  /// Which apps are there. At launch, and when one is installed or removed.
  func refresh(_ installed: (String) -> Bool)
  /// It can play music, so the player's commands show without the Spotify app.
  var plays: Bool { get }
  /// Apps that "Quit All Apps" leaves running.
  var keeps: Set<String> { get }

  // What is typed. Quick, for every letter.
  func takes(_ text: String) -> Bool
  /// `more`: others are on their way.
  func rows(_ text: String) -> (rows: [Command], more: Bool)
  func title(_ text: String) -> String?
  var waiting: String { get }
  /// The row to start on, when it isn't the first.
  func start(_ text: String) -> String?
  /// What is typed isn't for this one any more.
  func left()
  func closed()
  /// The selection is near the last row.
  func more()

  // A row. Quick.
  func owns(_ target: String) -> Bool
  func detail(_ target: String) -> String
  /// Its detail can change while the row stays.
  var restless: Bool { get }
  func icon(_ target: String) -> (sign: String, color: NSColor)?
  func hint(_ row: Command, gallery: Bool) -> String?
  func verb(_ target: String) -> String?
  func run(_ row: Command, from text: String, _ modifier: NSEvent.ModifierFlags?) -> AddonDoes
  /// Tab on a row, and Escape: what to type instead.
  func enter(_ row: Command, from text: String) -> String?
  func back() -> String?
  /// The row under the selection, whoever's it is.
  func selected(_ target: String?)
  /// Tab opens a preview this high under the launcher. nil: it has none.
  func gallery(_ target: String) -> CGFloat?
  func preview(_ target: String, under frame: NSRect)

  // Commands of its own.
  var commands: [AddonCommand] { get }
  var signs: [String: (String, NSColor)] { get }
  /// The command types this into the launcher.
  func types(_ id: String) -> String?
  func act(_ id: String) -> Bool

  /// It is signed in to Spotify and answers for "sp " instead of SpotifyAccount, whose `answer` says what is asked. Not on the main thread.
  var hasSpotify: Bool { get }
  func spotify(_ request: [String: Any]) -> [String: Any]

  // The player. Not on the main thread.
  func press(_ key: String) -> Bool
  func song() -> (row: String, uri: String?)?
  /// What plays was looked up. What comes back runs on the main thread and says whether its rows changed.
  func heard(_ uri: String?) -> () -> Bool
}
struct AddonCommand { var feature: Feature, name, id: String, aliases: [String] }
enum AddonDoes { case close(() -> Void), stay, redraw, type(String), no }

extension Addon {
  func refresh(_ installed: (String) -> Bool) {}
  var plays: Bool { false }
  var keeps: Set<String> { [] }
  func takes(_ text: String) -> Bool { false }
  func rows(_ text: String) -> (rows: [Command], more: Bool) { ([], false) }
  func title(_ text: String) -> String? { nil }
  var waiting: String { "Looking…" }
  func start(_ text: String) -> String? { nil }
  func left() {}
  func closed() {}
  func more() {}
  func owns(_ target: String) -> Bool { false }
  func detail(_ target: String) -> String { "" }
  var restless: Bool { false }
  func icon(_ target: String) -> (sign: String, color: NSColor)? { nil }
  func hint(_ row: Command, gallery: Bool) -> String? { nil }
  func verb(_ target: String) -> String? { nil }
  func run(_ row: Command, from text: String, _ modifier: NSEvent.ModifierFlags?) -> AddonDoes { .no }
  func enter(_ row: Command, from text: String) -> String? { nil }
  func back() -> String? { nil }
  func selected(_ target: String?) {}
  func gallery(_ target: String) -> CGFloat? { nil }
  func preview(_ target: String, under frame: NSRect) {}
  var commands: [AddonCommand] { [] }
  var signs: [String: (String, NSColor)] { [:] }
  func types(_ id: String) -> String? { nil }
  func act(_ id: String) -> Bool { false }
  var hasSpotify: Bool { false }
  func spotify(_ request: [String: Any]) -> [String: Any] { ["error": "unknown request"] }
  func press(_ key: String) -> Bool { false }
  func song() -> (row: String, uri: String?)? { nil }
  func heard(_ uri: String?) -> () -> Bool { { false } }
}

class OwnAddons: NSObject {
  override required init() {}
  var all: [Addon] { [] }
}
enum Addons {
  /// Looked for by name, so that nothing here has to know whether there are any.
  static let own: [Addon] = (NSClassFromString("ForayOwnAddons") as? OwnAddons.Type)?.init().all ?? []
  static var all: [Addon] = [SpotifyRows()] + own
  static func taking(_ text: String) -> Addon? { all.first { $0.takes(text) } }
  static func of(_ target: String) -> Addon? { all.first { $0.owns(target) } }
}
