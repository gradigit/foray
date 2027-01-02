import Foundation

/// What Foray did and why something didn't work, so a failure can be explained afterwards: log.txt beside the settings
/// folder. It survives restarts, stays under 256 KB and never holds what was typed or the name of a device or timer.
enum Record {
  static let usual = Home.settings.deletingLastPathComponent().appendingPathComponent("log.txt")
  /// Only the app writes to the usual file. Tests name another.
  static var file: URL? = Home.bundle.bundlePath.hasSuffix(".app") ? usual : nil
  static let limit = 256 * 1024
  private static let queue = DispatchQueue(label: "local.foray.record", qos: .utility)
  private static let stamp: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.timeZone = .current; return f }()

  static func note(_ what: String) {
    guard let file else { return }
    let now = Date()
    queue.async {
      let line = Data("\(stamp.string(from: now)) [\(getpid())] \(what.replacingOccurrences(of: "\n", with: " "))\n".utf8)
      do {
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        if size + UInt64(line.count) > limit {  // keep the newer half, from a whole line on
          try handle.seek(toOffset: size / 2)
          let rest = try handle.readToEnd() ?? Data()
          let kept = rest.firstIndex(of: 10).map { Data(rest[rest.index(after: $0)...]) } ?? Data()
          try handle.truncate(atOffset: 0)
          try handle.seek(toOffset: 0)
          try handle.write(contentsOf: kept)
        }
        try handle.write(contentsOf: line)
      } catch { fputs("Foray: log: \(error)\n", stderr) }
    }
  }
  static func flush() { queue.sync {} }
}
