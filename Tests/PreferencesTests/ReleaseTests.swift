import CryptoKit
import XCTest

@testable import Foray

final class ReleaseTests: XCTestCase {
  private var dir: URL!
  override func setUpWithError() throws {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }
  override func tearDown() { try? FileManager.default.removeItem(at: dir) }

  // MARK: The settings folder

  func testFirstLaunchMakesSettingsAndLaterOnesKeepThem() throws {
    let files = FileManager.default, here = files.currentDirectoryPath
    defer { files.changeCurrentDirectoryPath(here) }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let resources = dir.appendingPathComponent("Resources"), folder = dir.appendingPathComponent("Settings")
    try files.createDirectory(at: resources, withIntermediateDirectories: true)
    try files.copyItem(at: root.appendingPathComponent("commands.json"), to: resources.appendingPathComponent("commands.json"))
    for guide in ["foray-settings", "foray-theme"] {
      try files.copyItem(at: root.appendingPathComponent(".claude/skills/" + guide), to: resources.appendingPathComponent(guide))
    }
    try Home.prepare(folder, resources: resources)
    let config = try Configuration()
    XCTAssertEqual(config.path, "local.json")
    XCTAssertEqual(config.settings.commands.first { $0.name == "Edit launcher settings" }?.target, "local.json")
    XCTAssertTrue(files.fileExists(atPath: folder.appendingPathComponent("AGENTS.md").path))
    XCTAssertTrue(files.fileExists(atPath: folder.appendingPathComponent("Themes/AGENTS.md").path))
    // An update brings new defaults, and leaves yours alone
    let mine = Data(#"{"toggle":"cmd+space","folders":[],"commands":[]}"#.utf8)
    try mine.write(to: folder.appendingPathComponent("local.json"))
    try Data(#"{"toggle":"ctrl+option+space","folders":[],"commands":[]}"#.utf8).write(to: resources.appendingPathComponent("commands.json"))
    try Home.prepare(folder, resources: resources)
    XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("local.json")), mine)
    XCTAssertEqual(try Configuration().settings.toggle, "cmd+space")
  }

  // MARK: Updates

  private func release(_ tag: String, prerelease: Bool = false, url: String? = nil, digest: String? = "sha256:" + String(repeating: "a", count: 64)) throws -> Release {
    let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, site = "https://github.com/gradigit/foray/releases/"
    var asset: [String: Any] = ["name": "Foray-\(v).zip", "size": 5, "browser_download_url": url ?? site + "download/\(tag)/Foray-\(v).zip"]
    asset["digest"] = digest
    let json: [String: Any] = ["tag_name": tag, "html_url": site + "tag/" + tag, "prerelease": prerelease, "assets": [asset]]
    return try JSONDecoder().decode(Release.self, from: JSONSerialization.data(withJSONObject: json))
  }
  func testOnlyNewerReleasesOfThisRepository() throws {
    XCTAssertEqual(Updater.update(in: try release("v1.0.10"), current: "1.0.9")?.version, "1.0.10")
    XCTAssertNotNil(Updater.update(in: try release("v1.0.10"), current: "1.0.9")?.archive)
    for (tag, current) in [("v1.0.0", "1.0.0"), ("v1.0.0", "1.2.0"), ("v2", "1.0.0"), ("latest", "1.0.0"), ("v1.-1.0", "1.0.0")] {
      XCTAssertNil(Updater.update(in: try release(tag), current: current), tag)
    }
    XCTAssertNil(Updater.update(in: try release("v2.0.0", prerelease: true), current: "1.0.0"))
    // Not installable by itself: another address, or nothing to check it against
    XCTAssertNil(Updater.update(in: try release("v2.0.0", url: "https://evil.example/Foray-2.0.0.zip"), current: "1.0.0")?.archive)
    XCTAssertNil(Updater.update(in: try release("v2.0.0", digest: nil), current: "1.0.0")?.archive)
  }

  private func run(_ path: String, _ args: String...) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    XCTAssertEqual(p.terminationStatus, 0, path)
  }
  private func app(_ version: String, in folder: String, id: String = "test.foray") throws -> URL {
    let app = dir.appendingPathComponent(folder + "/Foray.app"), macos = app.appendingPathComponent("Contents/MacOS")
    try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macos.appendingPathComponent("Foray"))
    let plist = ["CFBundleExecutable": "Foray", "CFBundleIdentifier": id, "CFBundleShortVersionString": version]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
    try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    return app
  }
  private func zip(_ app: URL) throws -> (URL, String) {
    let to = app.deletingLastPathComponent().appendingPathComponent("app.zip")
    try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, to.path)
    return (to, SHA256.hash(data: try Data(contentsOf: to)).map { String(format: "%02x", $0) }.joined())
  }
  func testInstallsAVerifiedUpdateAndNothingElse() throws {
    let rule = "identifier \"test.foray\"", installed = try app("1.0.0", in: "installed")
    let (good, hash) = try zip(try app("1.1.0", in: "good"))
    let (other, otherHash) = try zip(try app("1.1.0", in: "other", id: "test.somebody-else"))
    var discarded = 0
    func install(_ archive: URL, _ sha: String, _ version: String) throws {
      try Updater.installArchive(archive, sha256: sha, version: version, over: installed, requirement: rule) { _ in discarded += 1 }
    }
    XCTAssertThrowsError(try install(good, String(repeating: "0", count: 64), "1.1.0"), "wrong checksum")
    XCTAssertThrowsError(try install(other, otherHash, "1.1.0"), "signed by somebody else")
    XCTAssertThrowsError(try install(good, hash, "1.2.0"), "an older version passed off as new")
    XCTAssertEqual(Updater.version(of: installed), "1.0.0")
    XCTAssertEqual(discarded, 0)
    try install(good, hash, "1.1.0")
    XCTAssertEqual(Updater.version(of: installed), "1.1.0")
    XCTAssertEqual(discarded, 1)
    XCTAssertFalse(Updater.canReplace(installed), "not signed as a release")
  }

  // MARK: Lid-closed awake

  /// The helper that outlives Foray, with stand-ins for it and for sudo.
  func testACrashTurnsLidAwakeOff() throws {
    let marker = dir.appendingPathComponent("on"), resume = dir.appendingPathComponent("resume"), log = dir.appendingPathComponent("log")
    let sudo = dir.appendingPathComponent("sudo")
    try Data("#!/bin/sh\necho \"$@\" >> '\(log.path)'\n".utf8).write(to: sudo)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sudo.path)
    XCTAssertTrue(LidAwake.guardScript.contains(LidAwake.runningCheck))
    let script = LidAwake.guardScript.replacingOccurrences(of: "sleep 5", with: "sleep 0.1").replacingOccurrences(of: "sleep 120", with: "sleep 1")
    func end(marked: Bool, updating: Bool, taken: Bool = false) throws -> String {
      try? FileManager.default.removeItem(at: log)
      if marked { try Data().write(to: marker) }
      if updating { try Data().write(to: resume) }
      let foray = Process(), helper = Process()
      foray.executableURL = URL(fileURLWithPath: "/bin/sleep")
      foray.arguments = ["0.3"]
      try foray.run()
      helper.executableURL = URL(fileURLWithPath: "/bin/sh")
      // `taken`: the updated Foray is up and has removed the request, usually before the helper looks
      let now = script.replacingOccurrences(of: LidAwake.runningCheck, with: taken ? "true" : "false")
      helper.arguments = ["-c", now, "t", String(foray.processIdentifier), marker.path, resume.path, sudo.path]
      try helper.run()
      foray.waitUntilExit()
      if taken { try? FileManager.default.removeItem(at: resume) }
      helper.waitUntilExit()
      return (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    }
    XCTAssertEqual(try end(marked: true, updating: false), "-n /usr/bin/pmset -a disablesleep 0\n", "a crash")
    XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    XCTAssertEqual(try end(marked: false, updating: false), "", "it was turned off properly")
    XCTAssertEqual(try end(marked: true, updating: true, taken: true), "", "the updated Foray goes on")
    XCTAssertEqual(try end(marked: true, updating: true), "-n /usr/bin/pmset -a disablesleep 0\n", "the update never came back")
  }

  /// What a new install starts with, from the file that ships.
  func testANewInstallStartsWithClearAndNothingInTheBackground() throws {
    let shipped = try Data(contentsOf: URL(fileURLWithPath: "commands.json"))
    let config = try Configuration(path: "commands.json", data: Home.fresh(shipped), creatingPrivateFile: true)
    XCTAssertEqual(config.settings.theme, "clear")
    XCTAssertEqual(config.settings.disabledFeatures, ["warmAgent"])
    XCTAssertEqual(config.settings.toggle, "option+space")
  }
}
