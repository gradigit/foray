import AppKit
import Catalog

/// "sp " browses and searches Spotify. SpotifyAccount, or an add-on that is signed in already, does the asking and playing.
///
/// Your playlists come from memory, so they show and filter while you type; Spotify's own results follow below them. Nothing is kept here
/// once the panel has been closed for a minute.
final class SpotifySearch {
  static let shared = SpotifySearch()
  static let target = actionTargetPrefix + "spotify:track-or-list:"
  /// New rows for what is on screen.
  var changed: (() -> Void)?

  enum Place: Equatable {
    case home
    case list(uri: String, name: String)  // inside a playlist, album, Liked Songs or recent plays
    case add(uri: String, name: String)  // choosing a playlist for this song
  }
  private(set) var place = Place.home
  private var back: [(place: Place, text: String)] = []

  private struct Item { let command: Command, mine: Bool }
  private var library: [Item]? { didSet { (homeIndex, mineIndex) = (nil, nil) } }
  /// The first page and your own playlists, indexed once and not for every letter.
  private var homeIndex: Catalog?, mineIndex: Catalog?
  private var libraryAt = Date.distantPast
  private var known: [String: (rows: [Command], at: Date)] = [:]
  private var songs: (uri: String, rows: [Command], filter: Catalog, done: Bool, next: Int?)?
  private var details: [String: String] = [:]
  /// Spotify's latest answer. What still fits stays on screen until the next one.
  private var latest: [Command] = []
  private var wanted: String?, asking = Set<String>(), problem: Command?
  private var forget: DispatchWorkItem?
  private let queue = DispatchQueue(label: "local.foray.spotify", qos: .userInitiated, attributes: .concurrent)
  /// The word is a quicklink's or an agent's: theirs wins.
  static var taken = false

  static func query(_ text: String) -> String? {
    Companions.spotify && !taken ? Korean.after(["sp", "스포티파이"], in: text) : nil
  }
  static func uri(_ c: Command) -> String { String(c.target.dropFirst(target.count)) }
  static func isList(_ uri: String) -> Bool {
    uri == "liked" || uri == "recent" || uri.hasPrefix("spotify:playlist:") || uri.hasPrefix("spotify:album:")
  }
  func detail(_ target: String) -> String? { details[target] }

  var title: String {
    switch place {
    case .home: return "Spotify"
    case .list(_, let name): return name + (songs.map { !$0.done && $0.next == nil } == true ? " · loading more" : "")
    case .add(_, let name): return "Add \(name) to"
    }
  }
  func hint(_ c: Command) -> String? {
    if c.target == Self.trouble { return place == .home ? "" : "esc Back" }
    if case .add = place { return "↩ Add · esc Back" }
    let uri = Self.uri(c)
    let back = place == .home ? "" : " · esc Back"
    if uri == "recent" { return "↩ Open" + back }
    if uri == "shuffle" { return shuffle?.on == true ? "↩ Turn Off" : "↩ Turn On" }
    if Self.isList(uri) { return "↩ Play · ⇥ Open" + back }
    return "↩ Play · ⌘↩ Queue · ⌥↩ Add to Playlist" + back
  }

  // MARK: What to show

  /// Rows for the query, and whether more are on their way.
  func show(_ query: String) -> (rows: [Command], more: Bool) {
    forget?.cancel()
    loadLibrary()
    loadShuffle()
    lastQuery = query
    switch place {
    case .add:
      let mine = (library ?? []).filter(\.mine).map(\.command)
      if query.isEmpty { return (mine, library == nil) }
      let index = mineIndex ?? Catalog(mine)
      mineIndex = index
      return (index.search(query, limit: 60), library == nil)
    case .list(let uri, _):
      if songs?.uri != uri { songs = (uri, [], Catalog([]), false, nil); load(uri, from: 0) }
      if !query.isEmpty { loadRest() }
      guard let songs else { return ([], true) }
      if let problem, songs.rows.isEmpty { return ([problem], false) }
      return (query.isEmpty ? songs.rows : songs.filter.search(query, limit: 128), !songs.done && songs.next == nil)
    case .home:
      let fixed = [Command("Liked Songs", Self.target + "liked"), Command("Recently Played", Self.target + "recent")]
        + (shuffle.map { [Self.shuffleRow($0)] } ?? [])
      let lists = (library ?? []).map(\.command)
      if let problem, library == nil { return ([problem], false) }
      if query.isEmpty { return (fixed + lists, library == nil) }
      let index = homeIndex ?? Catalog(fixed + lists)
      homeIndex = index
      let own = index.search(query, limit: 4)
      let found = search(query)
      if let found, found.allSatisfy({ $0.target.hasPrefix(Self.target) && $0.target != Self.trouble }) { latest = found }
      return (Self.ordered(own, found ?? Self.fitting(latest, query, details), query), found == nil)
    }
  }

  /// Your own first if their name starts with what was typed. The rest of yours only resemble it, and come after Spotify's songs.
  static func ordered(_ own: [Command], _ found: [Command], _ query: String) -> [Command] {
    func starts(_ name: String, _ typed: String) -> Bool { name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .anchored]) != nil }
    let keys = Dubeolsik.keys(query)
    func sure(_ c: Command) -> Bool {
      ([c.name] + (c.aliases ?? [])).contains { name in
        if starts(name, query) { return true }
        // Also when typed with the keyboard on the other language
        if let keys, starts(name, keys) { return true }
        return Dubeolsik.keys(name).map { starts($0, query) } ?? false
      }
    }
    let have = Set(own.map(\.target)), rest = found.filter { !have.contains($0.target) }
    let songs = rest.prefix { uri($0).hasPrefix("spotify:track:") }
    return own.filter(sure) + songs + own.filter { !sure($0) } + rest.dropFirst(songs.count)
  }
  /// The rows with every typed word in their name or in the line beside it (the artist), in the order they had.
  static func fitting(_ rows: [Command], _ query: String, _ details: [String: String]) -> [Command] {
    let words = query.split(separator: " ")
    return rows.filter { row in
      let text = row.name + " " + (details[row.target] ?? "")
      return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
    }
  }

  private func loadLibrary() {
    guard libraryAt.timeIntervalSinceNow < -30, asking.insert("library").inserted else { return }
    queue.async {
      let reply = Self.ask(["do": "library"])
      DispatchQueue.main.async {
        self.asking.remove("library")
        self.problem = Self.problem(reply)
        guard self.problem == nil, let rows = reply?["rows"] as? [[String: String]] else {
          self.libraryAt = Date(timeIntervalSinceNow: -27)  // again in three seconds, not at once and forever
          self.changed?()
          return
        }
        self.libraryAt = Date()
        let new = rows.compactMap { r in self.command(r).map { Item(command: $0, mine: r["mine"] == "1") } }
        let same = new.map(\.command.target) == self.library?.map(\.command.target) && new.map(\.command.name) == self.library?.map(\.command.name)
        self.library = new
        if !same { self.changed?() }
      }
    }
  }

  // MARK: Shuffle

  struct Shuffle: Equatable { var on: Bool, smart: Bool }
  /// Nil when nothing plays that could be shuffled.
  private var shuffle: Shuffle? { didSet { homeIndex = nil } }
  private var shuffleAt = Date.distantPast
  /// Smart Shuffle is only shown: Spotify lets nothing but its own apps switch it on.
  static func shuffleRow(_ s: Shuffle) -> Command {
    Command(!s.on ? "Shuffle: Off" : s.smart ? "Shuffle: Smart Shuffle" : "Shuffle: On", target + "shuffle", aliases: ["shuffle", "smart shuffle"])
  }
  static func shuffle(_ reply: [String: Any]?) -> Shuffle? {
    guard let on = reply?["on"] as? Bool else { return nil }
    return Shuffle(on: on, smart: on && reply?["smart"] as? Bool == true)
  }
  /// Reads it, or sets it to what the row said Enter would do.
  private func loadShuffle(set: Bool? = nil) {
    guard set != nil || shuffleAt.timeIntervalSinceNow < -3 else { return }
    shuffleAt = Date()
    queue.async {
      var request: [String: Any] = ["do": "shuffle"]
      if let set { request["to"] = set }
      let new = Self.shuffle(Self.ask(request))
      DispatchQueue.main.async {
        if set != nil {
          if new == nil { NSSound.beep() }
          // Then what the player made of it
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.shuffleAt = .distantPast; self.loadShuffle() }
        }
        guard new != self.shuffle else { return }
        self.shuffle = new
        self.changed?()
      }
    }
  }

  /// Nil while the answer is on its way.
  private func search(_ query: String) -> [Command]? {
    let key = query.lowercased()
    if let k = known[key], k.at.timeIntervalSinceNow > -300 { return k.rows }
    guard wanted != key else { return nil }
    wanted = key
    // Wait for a pause in typing: each search counts toward Spotify's quota.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
      guard let self, self.wanted == key else { return }
      self.queue.async {
        let reply = Self.ask(["do": "search", "q": query])
        DispatchQueue.main.async {
          let bad = Self.problem(reply)
          if self.known.count >= 30 { self.known = [:] }
          // An error is asked again soon
          self.known[key] = (bad.map { [$0] } ?? self.commands(reply), bad == nil ? Date() : Date(timeIntervalSinceNow: -297))
          if self.wanted == key { self.wanted = nil; self.changed?() }
        }
      }
    }
    return nil
  }

  /// The selection came near the end of what is loaded, or there is something to look for.
  func loadRest() {
    guard case .list(let uri, _) = place, let s = songs, s.uri == uri, !s.done, let next = s.next else { return }
    songs?.next = nil
    load(uri, from: next)
  }
  private var filtering: Bool { lastQuery.isEmpty == false }
  private var lastQuery = ""

  /// The first page at once, then up to 200 songs. More only when wanted (`loadRest`), a thousand at most:
  /// all of a long list would be 20 requests just to look at its top.
  private func load(_ uri: String, from offset: Int) {
    queue.async {
      let reply = Self.ask(["do": "open", "uri": uri, "from": offset])
      DispatchQueue.main.async {
        guard self.songs?.uri == uri, case .list(uri, _) = self.place else { return }
        self.problem = Self.problem(reply)
        let next = self.problem == nil ? reply?["next"] as? Int : nil
        let rows = (self.songs?.rows ?? []) + self.commands(reply)
        let end = next == nil || rows.count >= 1000, on = !end && (rows.count < 200 || self.filtering)
        self.songs = (uri, rows, Catalog(rows), end, on ? nil : next)
        self.changed?()
        if on, let next { self.load(uri, from: next) }
      }
    }
  }

  private func command(_ r: [String: String]) -> Command? {
    guard let name = r["name"], let uri = r["uri"] else { return nil }
    details[Self.target + uri] = r["detail"]
    return Command(name, Self.target + uri)
  }
  private func commands(_ reply: [String: Any]?) -> [Command] { (reply?["rows"] as? [[String: String]] ?? []).compactMap(command) }

  static let trouble = target + "trouble"
  /// A row that says what is wrong, and opens what helps if something does.
  static func problem(_ reply: [String: Any]?) -> Command? {
    guard let reply else { return Command("Spotify can’t be asked right now", trouble) }
    return (reply["error"] as? String).map { Command($0, (reply["fix"] as? String).map { actionTargetPrefix + $0 } ?? trouble) }
  }

  // MARK: Moving around

  /// Each returns the text the search field should get.
  func open(_ c: Command, from text: String) -> String? {
    let uri = Self.uri(c)
    guard c.target.hasPrefix(Self.target), Self.isList(uri) else { return nil }
    return go(.list(uri: uri, name: c.name), text)
  }
  func pickPlaylist(for c: Command, from text: String) -> String? {
    let uri = Self.uri(c)
    guard c.target.hasPrefix(Self.target), uri.hasPrefix("spotify:track:") else { return nil }
    return go(.add(uri: uri, name: c.name), text)
  }
  private func go(_ next: Place, _ text: String) -> String {
    back.append((place, text))
    place = next
    problem = nil
    return "sp "
  }
  func goBack() -> String? {
    guard let last = back.popLast() else { return nil }
    place = last.place
    return last.text
  }
  func goHome() {
    guard place != .home || !back.isEmpty else { return }
    place = .home
    back = []
  }
  /// The panel closed: start at the top next time, and give the memory back unless it opens again soon.
  func closed() {
    goHome()
    shuffleAt = .distantPast
    forget?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.forgetAll() }
    forget = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
  }

  /// Also when someone else signs in.
  func forgetAll() {
    (known, latest, songs, library) = ([:], [], nil, nil)
    (shuffle, details, wanted, problem) = (nil, [:], nil, nil)
    (libraryAt, shuffleAt) = (.distantPast, .distantPast)
  }

  /// Return on a row. True when the panel should close.
  func run(_ c: Command, queue later: Bool) -> Bool {
    let uri = Self.uri(c)
    if c.target == Self.trouble {
      NSSound.beep()
      return false
    }
    if uri == "shuffle" {  // Stays open, to show the change
      if let shuffle { loadShuffle(set: !shuffle.on) }
      return false
    }
    var request: [String: Any] = ["do": later ? "queue" : "play", "uri": uri]
    switch place {
    case .add(let song, _): request = ["do": "add", "uri": song, "to": uri]
    case .list(let list, _) where !later:
      // Go on through the list from here
      if Self.isList(list), list.hasPrefix("spotify:") { request["in"] = list } else {
        let rows = songs?.rows ?? [], i = rows.firstIndex { $0.target == c.target } ?? 0
        request["then"] = rows.dropFirst(i + 1).prefix(99).map(Self.uri)
      }
    default: break
    }
    if uri == "liked" { request = ["do": "liked"] }
    queue.async {
      var request = request
      if uri == "liked" {
        // Spotify can't be told to play Liked Songs as such: hand it the newest hundred
        var all: [String] = []
        for from in [0, 50] { all += (Self.ask(["do": "open", "uri": "liked", "from": from])?["rows"] as? [[String: String]] ?? []).compactMap { $0["uri"] } }
        guard let first = all.first else { return DispatchQueue.main.async { NSSound.beep() } }
        request = ["do": "play", "uri": first, "then": Array(all.dropFirst())]
      }
      if Self.ask(request)?["ok"] == nil { DispatchQueue.main.async { NSSound.beep() } }
    }
    return !later
  }

  /// Not on the main thread.
  static func ask(_ request: [String: Any]) -> [String: Any]? {
    Addons.own.first { $0.hasSpotify }.map { $0.spotify(request) } ?? SpotifyAccount.shared.answer(request)
  }
}

/// The list as Foray shows it.
final class SpotifyRows: Addon {
  private let search = SpotifySearch.shared
  var changed: (() -> Void)? { get { search.changed } set { search.changed = newValue } }
  /// At launch and after each change of the settings.
  static func use(_ settings: Settings) {
    SpotifySearch.taken = settings.commands.contains { ($0.aliases ?? []).contains { Korean.typed($0, ["sp"]) } }
      || settings.agentWords.contains { [$0.word, $0.resume, $0.ask].contains("sp") }
    SpotifyAccount.shared.changed = {
      SpotifySearch.shared.forgetAll()
      SpotifySearch.shared.changed?()
    }
    SpotifyAccount.shared.use(clientID: settings.spotifyClientID ?? "")
  }
  func takes(_ text: String) -> Bool { SpotifySearch.query(text) != nil && Actions.shared.on(.spotify) }
  func rows(_ text: String) -> (rows: [Command], more: Bool) { search.show(SpotifySearch.query(text) ?? "") }
  func title(_ text: String) -> String? { search.title }
  let waiting = "Asking Spotify…"
  func left() { search.goHome() }
  func closed() { search.closed() }
  func more() { search.loadRest() }
  func owns(_ target: String) -> Bool { target.hasPrefix(SpotifySearch.target) }
  func detail(_ target: String) -> String { search.detail(target) ?? "Spotify" }
  func hint(_ row: Command, gallery: Bool) -> String? { search.hint(row) }
  func run(_ row: Command, from text: String, _ modifier: NSEvent.ModifierFlags?) -> AddonDoes {
    if modifier == .option { return (search.pickPlaylist(for: row, from: text) ?? search.open(row, from: text)).map { .type($0) } ?? .stay }
    if SpotifySearch.uri(row) == "recent", let next = search.open(row, from: text) { return .type(next) }
    // Queueing keeps the panel open, to add several. Lists can't be queued.
    if modifier == .command, SpotifySearch.isList(SpotifySearch.uri(row)) { return .no }
    return search.run(row, queue: modifier == .command) ? .close({}) : .stay
  }
  func enter(_ row: Command, from text: String) -> String? { search.open(row, from: text) }
  func back() -> String? { search.goBack() }

  let signs: [String: (String, NSColor)] = [SpotifyAccount.settingsID: ("music.note.list", .systemGreen)]
  var commands: [AddonCommand] {
    guard Companions.spotify, !Addons.own.contains(where: { $0.hasSpotify }) else { return [] }
    return [AddonCommand(feature: .spotify, name: "Spotify Settings", id: SpotifyAccount.settingsID, aliases: ["connect spotify", "spotify sign in", "스포티파이 설정", "스포티파이 연결"])]
  }
  func act(_ id: String) -> Bool {
    guard id == SpotifyAccount.settingsID else { return false }
    SettingsWindow.open?(.spotify)
    return true
  }
}
