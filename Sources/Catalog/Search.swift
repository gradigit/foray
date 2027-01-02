import CatalogCore
import Foundation

private typealias Letters = [UInt32]

// Keep symbols like "+" and "#" searchable. Fold separators so e.g. "chat gpt"
// and "ChatGPT" share a key. Lowercase after recording camel-case boundaries.
private struct Term {
  let letters: Letters
  let starts: [Int]
  let mask: UInt64

  init(_ text: String) {
    var key = Letters()
    var boundaries = [Int]()
    var start = true
    var lower = false
    var bits: UInt64 = 0
    let folded = text.precomposedStringWithCanonicalMapping.folding(
      options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    for s in folded.unicodeScalars {
      if s.properties.isWhitespace || "-_./".unicodeScalars.contains(s) {
        start = true
        continue
      }
      if start || (lower && s.properties.isUppercase) { boundaries.append(key.count) }
      start = false
      lower = s.properties.isLowercase
      for unit in s.properties.lowercaseMapping.unicodeScalars {
        key.append(unit.value)
        bits |= 1 &<< UInt64(unit.value & 63)
      }
    }
    letters = key
    starts = boundaries
    mask = bits
  }
}

private struct Query {
  let key: Letters
  let mask: UInt64
  let parts: [Letters]
  let alternate: String?
  init(_ text: String) {
    // Common case for a launcher. Skip Unicode folding and token arrays
    // only when every input byte is an ASCII letter or digit.
    var fast = Letters()
    var bits: UInt64 = 0
    for byte in text.utf8 {
      let value = byte >= 65 && byte <= 90 ? byte + 32 : byte
      guard (97...122).contains(value) || (48...57).contains(value) else {
        fast.removeAll()
        break
      }
      fast.append(UInt32(value))
      bits |= 1 &<< UInt64(value & 63)
    }
    if !fast.isEmpty {
      alternate = nil
      key = fast
      mask = bits
      parts = []
      return
    }
    alternate = Dubeolsik.keys(text)
    let term = Term(text)
    key = term.letters
    mask = term.mask
    parts = text.split(whereSeparator: { $0.isWhitespace }).map { Term(String($0)).letters }.filter
    { !$0.isEmpty }
  }
}

private struct Entry {
  let title: Term
  let aliases: [Letters]

  #if DEBUG
  func cost(_ query: Query) -> Int? {
    let q = query.key
    let t = title.letters
    if !aliases.isEmpty {
      if aliases.contains(q) { return 0 }
      if aliases.contains(where: { $0.starts(with: q) }) { return 100 }
    }
    let missing = query.mask & ~title.mask
    // One edit can supply at most one distinct missing scalar.
    if missing != 0 && (q.count < 4 || missing.nonzeroBitCount > 1) { return nil }
    let length = min(49, t.count)
    if missing == 0 && t.count >= q.count {
      if t == q { return 200 }
      if t.starts(with: q) { return 300 + length }
      if q.count > 1 && q.count <= title.starts.count
        && q.indices.allSatisfy({ q[$0] == t[title.starts[$0]] })
      {
        return 400 + length
      }
      if q.count > 1 {
        for i in title.starts.dropFirst() where t[i...].starts(with: q) { return 500 + length }
        if query.parts.count > 1
          && query.parts.allSatisfy({ part in
            title.starts.contains(where: { t[$0...].starts(with: part) })
          })
        {
          return 600 + length
        }
      }
      var first = -1
      var j = 0
      for i in t.indices where t[i] == q[j] {
        if j == 0 { first = i }
        j += 1
        if j == q.count {
          let gap = i - first + 1 - j
          if gap == 0 { return 700 + min(first, 49) + length }
          if q.count < 3 && gap > 3 { return nil }
          return 1000 + gap * 4 + first + length
        }
      }
    }
    if q.count >= 4 && abs(t.count - q.count) <= 1 && oneEdit(q, t) { return 900 + length }
    return nil
  }
  #endif
}

// A single insert, deletion, substitution or adjacent swap, with no edit matrix.
public func oneEdit(_ a: [UInt32], _ b: [UInt32]) -> Bool {
  if a.count > b.count { return oneEdit(b, a) }
  for i in a.indices where a[i] != b[i] {
    if b.count > a.count { return a[i...] == b[(i + 1)...] }
    if a[(i + 1)...] == b[(i + 1)...] { return true }
    return i + 1 < a.count && a[i] == b[i + 1] && b[i] == a[i + 1] && a[(i + 2)...] == b[(i + 2)...]
  }
  return true
}

public struct Catalog {
  public let items: [Command]
  private let core: Core
  #if DEBUG
    private let entries: [Entry]
    private let korean: [(index: Int, entry: Entry, named: Bool)]
    private let initials: [Entry]
  #endif
  private let matchLayouts: Bool
  private let shortcuts: [String: Command]
  private var boosts: [Int32]
  /// Rows can share a target (Screenshots saved in Documents); each one learns from its picks.
  private let targetIndex: [String: [Int]]

  public init(_ items: [Command], counts: [String: Int] = [:], matchLayouts: Bool = true) {
    self.matchLayouts = matchLayouts
    shortcuts = Dictionary(
      items.filter(\.template).flatMap { command in
        (command.aliases ?? []).map { ($0.lowercased(), command) }
      }, uniquingKeysWith: { first, _ in first })
    boosts = counts.isEmpty ? [] : items.map { Self.boost(counts[$0.name] ?? 0) }
    targetIndex = Dictionary(grouping: items.indices, by: { items[$0].target })
    self.items = items
    let korean: [(index: Int, entry: Entry, named: Bool)] =
      !matchLayouts
      ? []
      : items.enumerated().compactMap { i, command in
        let name = Dubeolsik.keys(command.name)
        let aliases = command.aliases ?? []
        guard name != nil || aliases.contains(where: { Dubeolsik.keys($0) != nil }) else {
          return nil
        }
        return (
          i,
          Entry(
            title: Term(name ?? command.name),
            aliases: aliases.map { Term(Dubeolsik.keys($0) ?? $0).letters }),
          name != nil
        )
      }
    let entries = items.map {
      Entry(title: Term($0.name), aliases: ($0.aliases ?? []).map { Term($0).letters })
    }
    let initials = korean.map { k in
      let c = items[k.index]
      return Entry(title: Term(""), aliases: ([c.name] + (c.aliases ?? [])).flatMap(Dubeolsik.initials).map { Term($0).letters })
    }
    core = Core(entries, korean, initials)
    #if DEBUG
      self.entries = entries
      self.korean = korean
      self.initials = initials
    #endif
  }

  /// Learned value a remembered pick needs to lead. One pick is worth 24 and halves
  /// every 7 days (Ranking.swift), so a single pick leads for two weeks.
  public static let leadCutoff = 6

  private static func boost(_ count: Int) -> Int32 { Int32(max(0, min(8, count)) * 5) }

  public mutating func learn(_ name: String, count: Int) {
    if boosts.isEmpty { boosts = Array(repeating: 0, count: items.count) }
    for i in items.indices where items[i].name == name { boosts[i] = Self.boost(count) }
  }

  /// Replace usage boosts (0...99) keyed by target. Empty clears learning.
  public mutating func setBoosts(_ byTarget: [String: Int]) {
    guard !byTarget.isEmpty else {
      boosts = []
      return
    }
    var next = [Int32](repeating: 0, count: items.count)
    for (target, value) in byTarget {
      for i in targetIndex[target] ?? [] { next[i] = Int32(max(0, min(99, value))) }
    }
    boosts = next
  }
  public mutating func setBoost(_ target: String, _ value: Int) {
    guard let rows = targetIndex[target] else { return }
    if boosts.isEmpty { boosts = Array(repeating: 0, count: items.count) }
    for i in rows { boosts[i] = Int32(max(0, min(99, value))) }
  }
  /// Items ordered by boost, stable; for browsing an empty query.
  public var byUsage: [Command] {
    guard !boosts.isEmpty else { return items }
    return items.indices.sorted { boosts[$0] != boosts[$1] ? boosts[$0] > boosts[$1] : $0 < $1 }
      .map { items[$0] }
  }

  /// `learned`: target → extra boost from picks after this query's prefix.
  /// Boosts reorder results only inside a match class.
  public func search(_ text: String, limit: Int = 8, learned: [String: Int] = [:]) -> [Command] {
    guard limit > 0 else { return [] }
    if text.isEmpty { return Array(items.prefix(limit)) }
    if !shortcuts.isEmpty, let space = text.utf8.firstIndex(of: 32),
      let command = shortcuts[text[..<space].lowercased()]
    {
      return [command.resolve(String(text[space...])) ?? command]
    }
    let most = min(limit, items.count)
    return withUnsafeTemporaryAllocation(of: fc_hit.self, capacity: most + 1) { best in
      guard most > 0, let found = ranked(text, limit: most, learned: learned, into: best.baseAddress!)
      else { return Array(items.prefix(limit)) }
      return (0..<found).map { items[Int(best[$0].i)] }
    }
  }

  #if DEBUG
  /// The rules in Swift. CoreTests compares the C search with this on random catalogs.
  func reference(_ text: String, limit: Int = 8, learned: [String: Int] = [:]) -> [Command] {
    guard limit > 0 else { return [] }
    if text.isEmpty { return Array(items.prefix(limit)) }
    if !shortcuts.isEmpty, let space = text.utf8.firstIndex(of: 32),
      let command = shortcuts[text[..<space].lowercased()]
    {
      return [command.resolve(String(text[space...])) ?? command]
    }
    let query = Query(text)
    if query.key.isEmpty { return Array(items.prefix(limit)) }
    var best = [(Int, Int)]()
    best.reserveCapacity(min(limit, items.count))
    // Compare usage only inside a match class. Explicit aliases and
    // exact names never lose to weaker matches, regardless of frequency.
    var extra = [Int: Int]()
    for (target, value) in learned {
      for i in targetIndex[target] ?? [] { extra[i] = value }
    }
    let adaptive = !boosts.isEmpty || !extra.isEmpty
    @inline(__always) func insert(_ raw: Int, _ i: Int) {
      // Query memory (Raycast style): anything picked after typing this
      // prefix ranks first, strongest habit first. Only an exact alias wins.
      if raw == 0 || (raw < 1000 && (extra[i] ?? 0) >= Self.leadCutoff) {
        let cost = raw == 0 ? Int.min / 2 : -(extra[i] ?? 0) * 10_000 + raw
        if best.count == limit && best[limit - 1].0 <= cost { return }
        var low = 0
        var high = best.count
        while low < high {
          let mid = (low + high) / 2
          if best[mid].0 <= cost { low = mid + 1 } else { high = mid }
        }
        if best.count == limit { best.removeLast() }
        best.insert((cost, i), at: low)
        return
      }
      var cost = adaptive ? raw * 100 + 40 : raw
      if adaptive {
        var b = boosts.isEmpty ? 0 : Int(boosts[i])
        if !extra.isEmpty, let e = extra[i] { b = min(99, b + min(99, e)) }
        if raw >= 300 {
          let floor = raw < 350 ? 300 : raw < 400 ? 350 : (raw / 100) * 100
          cost = max(floor * 100, raw * 100 - b * 100) - b + 40
        } else {
          cost -= b
        }
      }
      if best.count == limit && best[limit - 1].0 <= cost { return }
      var low = 0
      var high = best.count
      while low < high {
        let mid = (low + high) / 2
        if best[mid].0 <= cost { low = mid + 1 } else { high = mid }
      }
      if best.count == limit { best.removeLast() }
      best.insert((cost, i), at: low)
    }
    let alternate = matchLayouts ? query.alternate.map(Query.init) : nil
    let consonants = alternate == nil ? nil : Dubeolsik.consonants(text).map(Query.init)
    // A short Hangul query cannot literally match a non-Korean catalog
    // and is ineligible for typo repair. Scan once in that common case.
    if let alternate, korean.isEmpty && query.key.count < 4 {
      for i in entries.indices {
        if let score = entries[i].cost(alternate), score < 1000 {
          insert(score < 400 ? 350 + score / 10 : score + 50, i)
        }
      }
      return best.map { items[$0.1] }
    }
    var next = 0
    for i in entries.indices {
      if korean.isEmpty && alternate == nil {
        guard let cost = entries[i].cost(query) else { continue }
        insert(cost, i)
        continue
      }
      var match = entries[i].cost(query)
      let translated = next < korean.count && korean[next].index == i
      defer { if translated { next += 1 } }
      // Literal aliases, names and prefixes win. Physical-key prefixes beat
      // incidental substring matches. Never insert the same item twice.
      if (match ?? Int.max) >= 400 {
        let physical: Int?
        if translated {
          physical = korean[next].entry.cost(alternate ?? query)
        } else if let alternate {
          physical = entries[i].cost(alternate)
        } else {
          physical = nil
        }
        if let score = physical, score < (translated ? 700 : 1000) {
          // One or two Latin keys fit too many Korean words to come before names that hold them.
          match = min(match ?? Int.max, translated && alternate == nil && query.key.count < 3 ? 980 : score < 400 ? 350 + score / 10 : score + 50)
        }
      }
      if translated, let consonants, (match ?? Int.max) > 395, (initials[next].cost(consonants) ?? Int.max) <= 100 { match = 395 }
      guard let cost = match else { continue }
      insert(cost, i)
    }
    return best.map { items[$0.1] }
  }
  #endif
}

/// The entries in flat memory, for the search in CatalogCore/core.c.
private final class Core {
  final class Table {
    let mask: UnsafeMutablePointer<UInt64>, e: UnsafeMutablePointer<fc_entry>, letters: UnsafeMutablePointer<UInt32>
    let starts: UnsafeMutablePointer<UInt32>, alias: UnsafeMutablePointer<fc_span>, first: UnsafeMutablePointer<UInt64>
    var index = fc_index()
    init(_ list: [Entry], whole: [Bool] = []) {
      var l = [UInt32](), s = [UInt32](), a = [fc_span](), es = [fc_entry]()
      for x in list {
        let e = fc_entry(title: UInt32(l.count), len: UInt32(x.title.letters.count), starts: UInt32(s.count), nstarts: UInt32(x.title.starts.count), alias: UInt32(a.count), naliases: UInt32(x.aliases.count))
        l += x.title.letters; s += x.title.starts.map(UInt32.init)
        for y in x.aliases { a.append(fc_span(at: UInt32(l.count), len: UInt32(y.count))); l += y }
        es.append(e)
      }
      func copy<T>(_ v: [T]) -> UnsafeMutablePointer<T> { let p = UnsafeMutablePointer<T>.allocate(capacity: max(1, v.count)); p.initialize(from: v, count: v.count); return p }
      mask = copy(list.map(\.title.mask)); e = copy(es); letters = copy(l); starts = copy(s); alias = copy(a); first = copy(list.enumerated().map { i, x in !whole.isEmpty && whole[i] ? ~0 : x.aliases.reduce(0) { $0 | ($1.first.map { 1 &<< UInt64($0 & 63) } ?? 0) } })
      index = fc_index(n: UInt32(list.count), mask: mask, e: e, letters: letters, starts: starts, alias: alias, first: first)
    }
    deinit { mask.deallocate(); e.deallocate(); letters.deallocate(); starts.deallocate(); alias.deallocate(); first.deallocate() }
  }
  let main: Table, korean: Table, initials: Table, item: [UInt32]
  init(_ entries: [Entry], _ korean: [(index: Int, entry: Entry, named: Bool)], _ initials: [Entry]) { main = Table(entries); self.initials = Table(initials); self.korean = Table(korean.map(\.entry), whole: korean.map(\.named)); item = korean.map { UInt32($0.index) } }
}
private func with<R>(_ q: Query, _ body: (UnsafePointer<fc_query>) -> R) -> R {
  var spans = [fc_span](), flat = [UInt32]()
  for p in q.parts { spans.append(fc_span(at: UInt32(flat.count), len: UInt32(p.count))); flat += p }
  return q.key.withUnsafeBufferPointer { k in spans.withUnsafeBufferPointer { s in flat.withUnsafeBufferPointer { f in
    var c = fc_query(key: k.baseAddress, len: UInt32(k.count), mask: q.mask, parts: s.baseAddress, nparts: UInt32(s.count), part_letters: f.baseAddress)
    return body(&c)
  } } }
}
extension Catalog {
  /// Fills `best` with item numbers, best first, and says how many. Nil: nothing to search for.
  func ranked(_ text: String, limit: Int, learned: [String: Int] = [:], into best: UnsafeMutablePointer<fc_hit>) -> Int? {
    var x: [Int32]?
    if !learned.isEmpty {
      var any = false; var e = [Int32](repeating: .min, count: items.count)
      for (t, v) in learned { for i in targetIndex[t] ?? [] { e[i] = Int32(clamping: v); any = true } }
      if any { x = e }
    }
    func go(_ q: UnsafePointer<fc_query>, _ alt: UnsafePointer<fc_query>?, _ consonants: UnsafePointer<fc_query>? = nil) -> Int {
      boosts.withUnsafeBufferPointer { b in
        (x ?? []).withUnsafeBufferPointer { e in
          Int(fc_search(
            &core.main.index, &core.korean.index, core.item, q, alt, &core.initials.index, consonants, b.isEmpty ? nil : b.baseAddress,
            e.isEmpty ? nil : e.baseAddress, Int32(Self.leadCutoff), UInt32(limit), best))
        }
      }
    }
    let quick: Int? = withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 64) { key in
      var mask: UInt64 = 0, t = text
      let n = t.withUTF8 { p in p.count == 0 ? 0 : (fc_ascii(UnsafeRawPointer(p.baseAddress!).assumingMemoryBound(to: CChar.self), p.count, key.baseAddress, &mask) != 0 ? p.count : 0) }
      guard n > 0 else { return nil }
      var q = fc_query(key: key.baseAddress, len: UInt32(n), mask: mask, parts: nil, nparts: 0, part_letters: nil)
      return go(&q, nil)
    }
    if let quick { return quick }
    let q = Query(text)
    guard !q.key.isEmpty else { return nil }
    if matchLayouts, let a = q.alternate { 
      let alt = Query(a)
      guard let c = Dubeolsik.consonants(text).map(Query.init) else { return with(q) { p in with(alt) { go(p, $0) } } }
      return with(q) { p in with(alt) { a in with(c) { go(p, a, $0) } } }
    }
    return with(q) { go($0, nil) }
  }
}
