import Catalog
import Foundation

/// Frecency plus per-query memory. Scores decay with a 7-day half-life and are
/// stored as (value, timestamp) so decay is applied lazily on read. Typing never
/// touches this: boosts are computed when the palette opens or after a launch,
/// and a query lookup is a single dictionary read of at most 8 entries.
final class Ranking {
  struct Entry: Codable {
    var s: Double
    var t: Double
  }
  struct Store: Codable {
    var items: [String: Entry] = [:]
    var queries: [String: [String: Entry]] = [:]
  }
  static let halfLife: Double = 7 * 86_400
  static let maxPrefix = 4
  private(set) var store = Store()
  private let url: URL?
  private var saveScheduled = false
  private let io = DispatchQueue(label: "local.foray.ranking", qos: .utility)

  init(url: URL?) {
    self.url = url
    if let url, let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(Store.self, from: data)
    {
      store = decoded
    }
  }

  static var defaultURL: URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Foray", isDirectory: true)
    return dir.appendingPathComponent("ranking.json")
  }

  var isEmpty: Bool { store.items.isEmpty }

  @inline(__always) private static func decayed(_ e: Entry, _ now: Double) -> Double {
    e.s * exp2(-(now - e.t) / halfLife)
  }
  /// One use ≈ 12 points, so about 8 recent uses saturate the 99 cap.
  @inline(__always) private static func points(_ score: Double) -> Int {
    min(99, Int(score * 12))
  }

  /// Short normalized prefixes of a query: "Term x" → t, te, ter, term.
  static func prefixes(_ query: String) -> [String] {
    // Hangul typed on the wrong layout shares memory with its physical keys.
    let folded = (Dubeolsik.keys(query) ?? query).trimmingCharacters(in: .whitespaces).folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    var out = [String]()
    var current = ""
    for ch in folded.prefix(maxPrefix) {
      current.append(ch)
      out.append(current)
    }
    return out
  }

  private static func key(_ mode: String, _ s: String) -> String { mode + "\u{1}" + s }

  func record(target: String, query: String, mode: String = "", now: Double = Date().timeIntervalSince1970) {
    let k = Self.key(mode, target)
    let old = store.items[k].map { Self.decayed($0, now) } ?? 0
    store.items[k] = Entry(s: old + 1, t: now)
    for p in Self.prefixes(query) {
      let qk = Self.key(mode, p)
      var picks = store.queries[qk] ?? [:]
      let prev = picks[target].map { Self.decayed($0, now) } ?? 0
      picks[target] = Entry(s: prev + 1, t: now)
      if picks.count > 8 {
        // Keep the strongest eight per prefix.
        let kept = picks.sorted { Self.decayed($0.value, now) > Self.decayed($1.value, now) }
          .prefix(8)
        picks = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
      }
      store.queries[qk] = picks
    }
    scheduleSave()
  }

  /// Target → boost (1...99) for every remembered item in a mode.
  func boosts(mode: String = "", now: Double = Date().timeIntervalSince1970) -> [String: Int] {
    let marker = mode + "\u{1}"
    var out = [String: Int]()
    for (k, e) in store.items where k.hasPrefix(marker) {
      let p = Self.points(Self.decayed(e, now))
      if p > 0 { out[String(k.dropFirst(marker.count))] = p }
    }
    return out
  }

  func boost(_ target: String, mode: String = "") -> Int {
    store.items[Self.key(mode, target)].map { Self.points(Self.decayed($0, Date().timeIntervalSince1970)) } ?? 0
  }

  /// Target → boost for picks previously made after typing this query's prefix.
  /// Uses the longest remembered prefix.
  func learned(_ query: String, mode: String = "", now: Double = Date().timeIntervalSince1970)
    -> [String: Int]
  {
    for p in Self.prefixes(query).reversed() {
      guard let picks = store.queries[Self.key(mode, p)] else { continue }
      var out = [String: Int]()
      for (target, e) in picks {
        let v = Int(Self.decayed(e, now) * 24)  // uncapped, so habits keep their order
        if v > 0 { out[target] = v }
      }
      if !out.isEmpty { return out }
    }
    return [:]
  }

  /// Seed from the old per-name counts the first time.
  func migrate(counts: [String: Int], targets: [(name: String, target: String)]) {
    guard store.items.isEmpty, !counts.isEmpty else { return }
    let now = Date().timeIntervalSince1970
    for (name, target) in targets {
      if let c = counts[name], c > 0 { store.items[Self.key("", target)] = Entry(s: Double(c), t: now) }
    }
    scheduleSave()
  }

  func reset() {
    store = Store()
    if let url { try? FileManager.default.removeItem(at: url) }
  }

  /// Drop entries that have decayed to nothing; done on save, off the main thread.
  private static func pruned(_ s: Store, _ now: Double) -> Store {
    var out = Store()
    out.items = s.items.filter { decayed($0.value, now) >= 0.02 }
    for (k, picks) in s.queries {
      let kept = picks.filter { decayed($0.value, now) >= 0.02 }
      if !kept.isEmpty { out.queries[k] = kept }
    }
    return out
  }

  private func scheduleSave() {
    guard let url, !saveScheduled else { return }
    saveScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      guard let self else { return }
      self.saveScheduled = false
      let snapshot = self.store
      self.io.async {
        let clean = Self.pruned(snapshot, Date().timeIntervalSince1970)
        try? FileManager.default.createDirectory(
          at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(clean) { try? data.write(to: url, options: .atomic) }
      }
    }
  }
}
