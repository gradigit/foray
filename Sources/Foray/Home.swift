import Foundation

/// Where Foray keeps its settings: ~/Library/Application Support/Foray/Settings.
///   local.json      yours. Made at the first launch, never overwritten
///   commands.json   the defaults this version came with, for comparison
///   AGENTS.md       how a coding agent changes local.json
/// Run from a terminal without the app bundle (tests, `swift run`), it uses the current folder instead.
enum Home {
  static let settings = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Foray/Settings", isDirectory: true)
  /// The checkout, when run from there without the app bundle.
  /// The app's own files, also while its drawing commands run from outside it (`stepOutside`).
  static let bundle: Bundle = getenv(outside).flatMap { Bundle(path: String(cString: $0)) } ?? .main
  private static let outside = "FORAY_BUNDLE"
  /// A command that draws makes macOS count it as the app being open: opening Foray then fails with error -600 until it
  /// ends. So it goes on under a name outside the bundle. If that can't be, it goes on as it is.
  static func stepOutside() {
    if getenv(outside) != nil {  // here already: the name has done its work
      if !Bundle.main.bundlePath.hasSuffix(".app"), let me = Bundle.main.executablePath, me.contains("/foray-command-") { unlink(me) }
      return
    }
    guard Bundle.main.bundlePath.hasSuffix(".app"), let me = Bundle.main.executablePath else { return }
    let name = NSTemporaryDirectory() + "foray-command-\(getpid())"
    guard link(me, name) == 0 else { return }
    setenv(outside, Bundle.main.bundlePath, 1)
    var arguments = ([name] + CommandLine.arguments.dropFirst()).map { strdup($0) } + [nil]
    execv(name, &arguments)
    unsetenv(outside)
    unlink(name)
  }
  static let source: URL? = bundle.bundlePath.hasSuffix(".app") ? nil : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  static let repository = "gradigit/foray"
  /// What to paste to a coding agent. The person finishes the sentence.
  static var agentLine: String { "Change my Foray settings. Read \(settings.appendingPathComponent("AGENTS.md").path) first. I want: " }
  /// The settings a new install starts with: the shipped ones, with the shortcut to edit them pointing at your own file.
  static func fresh(_ shipped: Data) -> Data {
    Data(String(decoding: shipped, as: UTF8.self).replacingOccurrences(of: "\"commands.json\"", with: "\"local.json\"").utf8)
  }

  /// Puts the files in place and makes that folder the current one.
  static func prepare(_ folder: URL = settings, resources: URL? = Home.bundle.resourceURL) throws {
    let files = FileManager.default
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let resources else { throw Failure("Foray is incomplete. Download it again.") }
    let shipped = try Data(contentsOf: resources.appendingPathComponent("commands.json"))
    let local = folder.appendingPathComponent("local.json")
    if !files.fileExists(atPath: local.path) {
      try fresh(shipped).write(to: local, options: .withoutOverwriting)
    }
    for (name, data) in [
      ("commands.json", shipped),
      ("AGENTS.md", try Data(contentsOf: resources.appendingPathComponent("foray-settings/SKILL.md"))),
    ] {
      let to = folder.appendingPathComponent(name)
      if (try? Data(contentsOf: to)) != data { try data.write(to: to, options: .atomic) }
    }
    let themes = folder.appendingPathComponent("Themes", isDirectory: true), guide = themes.appendingPathComponent("AGENTS.md")
    try files.createDirectory(at: themes, withIntermediateDirectories: true)
    let text = try Data(contentsOf: resources.appendingPathComponent("foray-theme/SKILL.md"))
    if (try? Data(contentsOf: guide)) != text { try text.write(to: guide, options: .atomic) }
    guard files.changeCurrentDirectoryPath(folder.path) else { throw Failure("Cannot open " + folder.path) }
  }
}
