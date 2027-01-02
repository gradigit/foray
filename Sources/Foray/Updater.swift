import AppKit
import CryptoKit
import Security

/// Checks GitHub for a newer Foray and installs it, only when you ask. As in LiquidBar: every release is signed
/// with one certificate, so macOS takes an update for the same app and its permissions stay. An update is only
/// installed over an app signed that way.
struct Release: Decodable, Sendable {
  struct Asset: Decodable, Sendable {
    let name: String, size: Int, digest: String?, url: String
    enum CodingKeys: String, CodingKey { case name, size, digest, url = "browser_download_url" }
  }
  let tag: String, page: String, prerelease: Bool, assets: [Asset]?, body: String?
  enum CodingKeys: String, CodingKey { case tag = "tag_name", page = "html_url", prerelease, assets, body }
}

struct Update: Sendable, Equatable {
  let version: String
  let page: URL
  /// The archive and its SHA-256, if the release has one this app can check.
  let archive: URL?, sha256: String?
  /// The release's text, in Markdown.
  var notes = ""
}

enum Updater {
  static let bundleID = "com.gradigit.Foray"
  /// SHA-1 of the release certificate. scripts/build-app refuses to sign a release with another one.
  static let releaseCertificate = "7EE0AB5D27E3D2448B5DC5DCA648C0C403335483"
  static let requirement = "identifier \"\(bundleID)\" and certificate leaf = H\"\(releaseCertificate)\""
  static let maxBytes = 100_000_000
  static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

  // MARK: Looking

  static func check() async throws -> Update? {
    var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Home.repository)/releases/latest")!)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("GitHub did not answer. Try again later.") }
    return update(in: try JSONDecoder().decode(Release.self, from: data), current: current)
  }

  /// Nil if there is nothing newer. Links must be this repository's own.
  static func update(in release: Release, current: String) -> Update? {
    let version = release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag
    let site = "https://github.com/\(Home.repository)/releases/"
    guard !release.prerelease, numbers(version) != nil, isNewer(version, than: current),
      release.page == site + "tag/" + release.tag, let page = URL(string: release.page)
    else { return nil }
    let name = "Foray-\(version).zip"
    let asset = release.assets?.first {
      $0.name == name && $0.size > 0 && $0.size <= maxBytes && $0.url == site + "download/\(release.tag)/\(name)"
    }
    let digest = asset?.digest.flatMap { $0.hasPrefix("sha256:") ? $0.dropFirst(7).lowercased() : nil }
    guard let asset, let digest, digest.count == 64, digest.allSatisfy(\.isHexDigit) else {
      return Update(version: version, page: page, archive: nil, sha256: nil, notes: release.body ?? "")
    }
    return Update(version: version, page: page, archive: URL(string: asset.url), sha256: digest, notes: release.body ?? "")
  }

  private static func numbers(_ v: String) -> [Int]? {
    let parts = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    return parts.count == 3 && parts.allSatisfy { $0 != nil && $0! >= 0 } ? parts.map { $0! } : nil
  }
  static func isNewer(_ a: String, than b: String) -> Bool {
    guard let x = numbers(a) else { return false }
    return (numbers(b) ?? [0, 0, 0]).lexicographicallyPrecedes(x)
  }

  // MARK: Installing

  /// Whether this app can be swapped in place: a release, in a folder you can write to, not on the disk image.
  static func canReplace(_ app: URL, requirement: String = requirement) -> Bool {
    let files = FileManager.default
    return app.pathExtension == "app" && app.resolvingSymlinksInPath().path == app.standardizedFileURL.path
      && !app.path.contains("/AppTranslocation/") && files.isWritableFile(atPath: app.path)
      && files.isWritableFile(atPath: app.deletingLastPathComponent().path) && satisfies(app, requirement)
  }

  static func satisfies(_ app: URL, _ requirement: String) -> Bool {
    var code: SecStaticCode?, parsed: SecRequirement?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
      SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess, let parsed
    else { return false }
    let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
    return SecStaticCodeCheckValidity(code, flags, parsed) == errSecSuccess
  }

  /// Tells how much of a download is there, 0...1. The async download calls no progress methods, so it watches the task.
  private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let told: @Sendable (Double) -> Void
    private var watching: NSKeyValueObservation?
    init(_ told: @escaping @Sendable (Double) -> Void) { self.told = told }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
      watching = task.progress.observe(\.fractionCompleted) { [told] progress, _ in told(progress.fractionCompleted) }
    }
  }
  static func download(_ from: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, URLResponse) {
    try await URLSession.shared.download(from: from, delegate: Watch(progress))
  }

  static func install(_ update: Update, over app: URL = Bundle.main.bundleURL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
    guard Addons.own.isEmpty else {
      throw Failure("This Foray has add-ons of your own, and the download doesn’t. Build the new version yourself to keep them.")
    }
    guard let archive = update.archive, let sha256 = update.sha256, canReplace(app) else {
      throw Failure("Foray can’t replace this copy. Download the new version instead.")
    }
    let (file, response) = try await download(archive, progress: progress)
    defer { try? FileManager.default.removeItem(at: file) }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The download failed. Nothing was changed.") }
    try await Task.detached(priority: .userInitiated) {
      try installArchive(file, sha256: sha256, version: update.version, over: app)
    }.value
  }

  /// Checks the archive, then the signature and version of the app in it, and only then swaps the two apps in one
  /// step. The old one goes to the Trash. Any failure leaves the installed app as it was.
  static func installArchive(
    _ archive: URL, sha256: String, version: String, over app: URL, requirement: String = requirement,
    discard: (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
  ) throws {
    let bad = Failure("The download could not be verified. Nothing was changed.")
    let hash = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    guard hash == sha256.lowercased() else { throw bad }
    let files = FileManager.default
    // On the app's own volume, so the swap is a rename
    let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
    defer { try? files.removeItem(at: staging) }
    let unpack = Process()
    unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unpack.arguments = ["-x", "-k", archive.path, staging.path]
    unpack.standardOutput = FileHandle.nullDevice
    unpack.standardError = FileHandle.nullDevice
    try unpack.run()
    unpack.waitUntilExit()
    let fresh = staging.appendingPathComponent("Foray.app", isDirectory: true)
    guard unpack.terminationStatus == 0, satisfies(fresh, requirement), self.version(of: fresh) == version else { throw bad }
    func swap() -> Bool { renamex_np(fresh.path, app.path, UInt32(RENAME_SWAP)) == 0 }
    guard swap() else { throw Failure("Foray could not replace its app file. Nothing was changed.") }
    guard satisfies(app, requirement) else {
      _ = swap()
      throw bad
    }
    discard(fresh)
  }

  /// From disk: Bundle remembers the replaced app's values.
  static func version(of app: URL) -> String? {
    let plist = (try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))).flatMap {
      try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
    }
    return plist?["CFBundleShortVersionString"] as? String
  }

  /// Quits, and opens the app that is there now.
  @MainActor static func relaunch(_ app: URL = Bundle.main.bundleURL) throws {
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sh")
    // The path is an argument, never script text
    helper.arguments = [
      "-c", #"n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 150 ]; do sleep 0.2; n=$((n+1)); done; exec /usr/bin/open "$2""#,
      "foray-relaunch", String(ProcessInfo.processInfo.processIdentifier), app.path,
    ]
    guard (try? helper.run()) != nil else { throw Failure("The update is installed. Quit and reopen Foray to use it.") }
    LidAwake.shared.handOver()
    NSApp.terminate(nil)
  }
}
