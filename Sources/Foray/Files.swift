import AppKit
import Catalog
import CoreServices
import FilesCore
import os

/// Every file and folder in the home folder by name. The list is one file that macOS keeps in memory only while there is
/// room; the search is C++ (Sources/FilesCore) on a queue of its own, 5 ms for 2.9 million files. macOS says which folders
/// changed, and they are read again when the launcher opens. Contents are never read.
final class Files {
  static var shared = Files()  // tests put one over a made-up folder here
  static let offer = actionTargetPrefix + "findfiles"
  struct Row { let command: Command; let score: Int }
  enum State: Equatable { case off, reading, ready(Int), failed(String) }

  private(set) var state = State.off { didSet { if state != oldValue { stateChanged?(); NotificationCenter.default.post(name: Self.changed, object: nil) } } }
  static let changed = Notification.Name("FilesChanged")
  /// The list became ready or a file came or went: ask again.
  var stateChanged: (() -> Void)?
  var ready: Bool { if case .ready = state { true } else { false } }

  let root: String
  private let file: URL, latency: Double
  private let queue = DispatchQueue(label: "local.foray.files", qos: .userInteractive)
  private let builder = DispatchQueue(label: "local.foray.files.build", qos: .utility)
  /// Only read by the search to see whether a newer one has begun, and by the walk to see whether to stop.
  private let turn = UnsafeMutablePointer<Int32>.allocate(capacity: 1), stop = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
  // On `queue`
  private var index: OpaquePointer?, stream: FSEventStreamRef?, seen: UInt64 = 0, left = false, working = false, building = false, wanted = false, packed = Date.distantPast
  private var open = false

  init(root: String = NSHomeDirectory(), file: URL = Home.settings.deletingLastPathComponent().appendingPathComponent("files.index"), latency: Double = 20) {
    // As macOS names it when it tells of changes: /private/var, not /var
    let real = realpath(root, nil)
    defer { free(real) }
    (self.root, self.file, self.latency) = (real.map { String(cString: $0) } ?? root, file, latency)
    (turn.pointee, stop.pointee) = (0, 0)
  }

  // MARK: Folders macOS asks about

  /// Opening one of these waits until the person has answered macOS, which may take days. So each is tried on a thread of
  /// its own, and the rest goes on without it.
  private static let guarded = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents/com~apple~CloudDocs"]
  var tryOpen: (String) -> Bool = { path in
    let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY)
    if fd >= 0 { Darwin.close(fd) }
    return fd >= 0
  }
  /// On `queue`: not answered yet, and those the list was made without.
  private var held = Set<String>()
  private var unread: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "filesUnread" + root) ?? []) }
    set { newValue.isEmpty ? UserDefaults.standard.removeObject(forKey: "filesUnread" + root) : UserDefaults.standard.set(newValue.sorted(), forKey: "filesUnread" + root) }
  }
  /// Tries them all and waits a moment for those that answer at once, as all do once they are allowed or refused.
  private func knock() {
    guard held.isEmpty else { return }
    let all = Set(Self.guarded.map { root + "/" + $0 }).union(unread), answered = DispatchGroup()
    all.forEach { ask($0, answered) }
    _ = answered.wait(timeout: .now() + 0.5)
    held.subtract(answers.withLock { $0 })
    if !held.isEmpty { Record.note("files: macOS asks about \(held.count) folders; the rest goes on") }
  }
  private func ask(_ path: String, _ answered: DispatchGroup? = nil) {
    guard held.insert(path).inserted else { return }
    answered?.enter()
    let once = Thread { [weak self, tryOpen] in
      let ok = tryOpen(path)
      self?.answers.withLock { _ = $0.insert(path) }
      answered?.leave()
      self?.queue.async { self?.answered(path, ok) }
    }
    once.qualityOfService = .userInitiated
    once.start()
  }
  private let answers = OSAllocatedUnfairLock(initialState: Set<String>())
  private func answered(_ path: String, _ ok: Bool) {
    answers.withLock { _ = $0.remove(path) }
    let late = held.remove(path) != nil
    if late { Record.note("files: a folder macOS asked about was \(ok ? "allowed" : "refused")") }
    guard let index, !building else { return }  // a list being made is looked after in `take`
    let missed = ff_hold(index, path, 0) != 0
    if missed || unread.contains(path) { readLate(path) }
  }
  private func readLate(_ path: String) {
    guard let index else { return }
    unread.remove(path)
    ff_changed(index, path, 1)
    left = true
    work()
  }

  // MARK: On and off

  /// Turning it off deletes the list.
  func use(_ on: Bool) {
    guard on != (state != .off) else { return }
    state = on ? .reading : .off
    turn.pointee &+= 1
    stop.pointee = on ? 0 : 1
    queue.async { [self] in
      wanted = on
      if on { begin() } else { end(); unlink(file.path); Record.note("files: off, the list is deleted") }
    }
  }
  /// Stops and keeps the list, for the tests and the command line.
  func close() { stop.pointee = 1; turn.pointee &+= 1; queue.sync { wanted = false; end() } }
  private func end() {
    if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
    stream = nil
    ff_close(index)
    index = nil
  }
  private static let journal = "filesJournal"
  /// macOS numbers its changes; the numbers start over when the disk's journal does.
  private func journal() -> String? {
    var s = stat()
    guard stat(root, &s) == 0, let id = FSEventsCopyUUIDForDevice(s.st_dev) else { return nil }
    return CFUUIDCreateString(nil, id) as String?
  }
  private final class Paths { var all = Set<String>() }
  private func begin() {
    knock()
    guard let x = ff_open(file.path) else {
      return read(errno == ENOENT ? "first time" : "the list could not be used: \(String(cString: strerror(errno)))")
    }
    let same = String(cString: ff_root(x)) == root, id = journal()
    guard same, let id, UserDefaults.standard.string(forKey: Self.journal + root) == id, ff_event(x) <= FSEventsGetCurrentEventId() else {
      ff_close(x)
      return read(same ? "macOS began a new journal of changes" : "the home folder moved")
    }
    take(x)
  }
  private func take(_ x: OpaquePointer) {
    end()
    index = x
    seen = ff_event(x)
    for path in held { _ = ff_hold(x, path, 1) }
    listen()
    for path in unread where !held.contains(path) { readLate(path) }
    tell()
  }
  private func tell() {
    guard let index else { return }
    let n = ff_count(index)
    let now = State.ready(Int(n.files))
    DispatchQueue.main.async { if self.state != .off { self.state = now } }
  }
  /// The whole folder from the start, without getting in the way.
  private func read(_ why: String) {
    guard !building else { return }
    building = true
    Record.note("files: reading everything, \(why)")
    let begun = Date(), event = FSEventsGetCurrentEventId(), id = journal(), without = held
    builder.async { [self] in
      var n = ff_stats()
      let stuck = Paths()
      try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      let bad = ff_build(root, without.map { $0 + "\n" }.joined(), file.path, event, 4, stop, &n, Unmanaged.passUnretained(stuck).toOpaque()) { to, path in Unmanaged<Paths>.fromOpaque(to!).takeUnretainedValue().all.insert(String(cString: path!)) }
      malloc_zone_pressure_relief(nil, 0)
      queue.async { [self] in
        building = false
        guard wanted else { unlink(file.path); return }
        if bad == ECANCELED { return begin() }  // turned off and on again meanwhile
        let why = bad == 0 ? nil : String(cString: strerror(bad))
        Record.note("files: " + (why.map { "not read: \($0)" } ?? "read \(n.files) files in \(n.folders) folders, \(n.names) names, \(n.bytes / 1_000_000) MB, \(Int(Date().timeIntervalSince(begun))) s; \(n.closed) folders would not open, \(n.skipped) left out"))
        if why == nil, let x = ff_open(file.path) {
          UserDefaults.standard.set(id, forKey: Self.journal + root)
          unread = without.union(stuck.all)
          if !stuck.all.isEmpty { Record.note("files: \(stuck.all.count) folders did not answer, so they wait") }
          stuck.all.forEach { ask($0) }
          take(x)
        } else {
          let text = why ?? "the new list does not open"
          if why == nil { Record.note("files: \(text)") }
          DispatchQueue.main.async { if self.state != .off, !self.ready { self.state = .failed(text) } }
        }
      }
    }
  }

  // MARK: Changes

  private func listen() {
    var about = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let heard: FSEventStreamCallback = { _, info, count, paths, flags, ids in
      let me = Unmanaged<Files>.fromOpaque(info!).takeUnretainedValue()
      me.heard(UnsafeBufferPointer(start: paths.assumingMemoryBound(to: UnsafePointer<CChar>.self), count: count), flags, ids)
    }
    stream = FSEventStreamCreate(nil, heard, &about, [root] as CFArray, seen, latency, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
    guard let stream else { return Record.note("files: macOS gives no word of changes, so the list stays as it is") }
    FSEventStreamSetDispatchQueue(stream, queue)
    if !FSEventStreamStart(stream) { Record.note("files: macOS would not start telling of changes, so the list stays as it is") }
  }
  private func heard(_ paths: UnsafeBufferPointer<UnsafePointer<CChar>>, _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>) {
    guard let index else { return }
    for i in paths.indices {
      let f = Int(flags[i])
      if f & kFSEventStreamEventFlagEventIdsWrapped != 0 { return read("macOS began counting changes anew") }
      seen = max(seen, ids[i])
      if f & kFSEventStreamEventFlagHistoryDone != 0 { left = true; continue }
      ff_changed(index, paths[i], f & kFSEventStreamEventFlagMustScanSubDirs != 0 ? 1 : 0)
      left = true
    }
    if open || ff_waiting(index) > 400 { work() }
  }
  /// A little at a time, so that a search never waits long.
  private func work() {
    guard let index, left, !working else { return }
    working = true
    step(index)
  }
  private func step(_ x: OpaquePointer) {
    guard x == index else { working = false; return }
    if ff_work(x, 6) > 0 { return queue.async { self.step(x) } }
    (working, left) = (false, false)
    tell()
    if open { DispatchQueue.main.async { self.stateChanged?() } }
    pack()
  }
  /// Writes the file again once much of it is out of date: at most twice a day, and not while the launcher is open.
  private func pack() {
    guard let index, !open, !building, ff_loose(index) > 200_000, packed.timeIntervalSinceNow < -43_200, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
    packed = Date()
    var n = ff_stats()
    let loose = ff_loose(index), bad = ff_compact(index, file.path, seen, &n)
    guard bad == 0, let x = ff_open(file.path) else { return Record.note("files: the list was not written again: \(String(cString: strerror(bad == 0 ? errno : bad)))") }
    Record.note("files: written again, \(loose) entries were out of date, \(n.files) files, \(Int(-packed.timeIntervalSinceNow * 1000)) ms")
    ff_close(self.index)
    self.index = x
    for path in held { _ = ff_hold(x, path, 1) }
    malloc_zone_pressure_relief(nil, 0)
  }
  /// The launcher opened or closed.
  func launcher(_ on: Bool) {
    guard state != .off else { return }
    queue.async { [self] in
      open = on
      if on {
        if let stream { FSEventStreamFlushAsync(stream) }
        work()
      } else {
        if let index { ff_rest(index) }
        pack()
      }
    }
  }
  /// It was listed but would not open.
  func gone(_ path: String) { queue.async { [self] in if let index { ff_changed(index, (path as NSString).deletingLastPathComponent, 0); left = true; work() } } }
  /// Waits until everything heard of is in the list. For the tests.
  func settle() {
    for _ in 0..<200 {
      queue.sync { if let stream { FSEventStreamFlushAsync(stream) } }
      usleep(20_000)
      queue.sync { work() }
      if queue.sync(execute: { !left && !working && index != nil && !building }) { return }
    }
  }

  // MARK: Searching

  struct Spelling: Equatable { let text: String; let word: Int; let best: Int }
  /// The typed words in every way they may be meant: as typed, on the other keyboard layout, with accents written apart,
  /// and without the syllable that is still being typed.
  static func spellings(_ text: String, layouts: Bool) -> [Spelling] {
    var words = text.split { $0.isWhitespace || $0 == "/" }.map(String.init)
    if words.count > 1 { words = words.filter { $0.utf8.count > 1 } }
    var out = [Spelling]()
    for (i, typed) in words.prefix(8).enumerated() {
      let word = typed.lowercased().precomposedStringWithCanonicalMapping
      func add(_ s: String, _ best: Int) { if s.utf8.count > 1, s.utf8.count < 200, !out.contains(where: { $0.word == i && $0.text == s }) { out.append(Spelling(text: s, word: i, best: best)) } }
      add(word, 3)
      let korean = word.unicodeScalars.contains { (0xac00...0xd7a3).contains($0.value) || (0x3131...0x3163).contains($0.value) }
      if korean {
        if i == min(words.count, 8) - 1, word.count > 1 { add(String(word.dropLast()), 2) }
        if layouts, let keys = Dubeolsik.keys(word) { add(keys, 2) }
      } else {
        add(word.decomposedStringWithCanonicalMapping, 3)
        if layouts, let hangul = Dubeolsik.hangul(typed), hangul.count > 1 { add(hangul, 2) }
      }
    }
    return Set(out.map(\.word)).count == min(words.count, 8) ? out : []
  }
  /// The best first. `done` comes on the main queue, and not at all once another search has begun.
  func search(_ text: String, endings: [String]? = nil, layouts: Bool = true, limit: Int = 128, done: @escaping ([Row]) -> Void) {
    turn.pointee &+= 1
    let mine = turn.pointee, asked = Date()
    queue.async { [self] in
      guard turn.pointee == mine else { return }
      let rows = find(text, endings, layouts, limit, mine)
      guard turn.pointee == mine else { return }
      let ms = Int(-asked.timeIntervalSinceNow * 1000)
      if ms > 250 { Record.note("files: a search took \(ms) ms") }
      DispatchQueue.main.async { if self.turn.pointee == mine { done(rows) } }
    }
  }
  /// No answer is wanted any more.
  func forget() { turn.pointee &+= 1 }
  func now(_ text: String, endings: [String]? = nil, layouts: Bool = true) -> [Row] { queue.sync { find(text, endings, layouts, 128, turn.pointee) } }

  private func find(_ text: String, _ endings: [String]?, _ layouts: Bool, _ limit: Int, _ mine: Int32) -> [Row] {
    let typed = Self.spellings(text, layouts: layouts)
    guard let index, !typed.isEmpty else { return [] }
    let held = typed.map { strdup($0.text)! }
    defer { held.forEach { free($0) } }
    let list = zip(typed, held).map { ff_spelling(text: $1, len: UInt32($0.text.utf8.count), word: UInt8($0.word), best: UInt8($0.best)) }
    var hits = [ff_hit](repeating: ff_hit(), count: limit)
    let n = ff_search(index, list, UInt32(list.count), UInt32(typed.last!.word + 1), endings.map { $0.map { $0 + "\n" }.joined() }, UInt32(Date().timeIntervalSince1970 / 86_400), turn, mine, UInt32(limit), &hits, nil)
    var path = [CChar](repeating: 0, count: 4096)
    return hits.prefix(Int(n)).compactMap { h in
      guard ff_path(index, h.dir, h.name, &path, path.count) > 0 else { return nil }
      let full = String(cString: path)
      return Row(command: Command((full as NSString).lastPathComponent, full), score: Int(h.score))
    }
  }

  /// For the command line: reads the list as it is on disk.
  func look(_ text: String) -> String? {
    guard let x = ff_open(file.path) else { return nil }
    return queue.sync {
      index = x
      defer { end() }
      let n = ff_count(x), rows = find(text, nil, true, 20, turn.pointee), begun = Date()
      _ = find(text, nil, true, 20, turn.pointee)
      return (rows.map { "\($0.score)  \(($0.command.target as NSString).abbreviatingWithTildeInPath)" } + [String(format: "%d files, %.1f ms", n.files, -begun.timeIntervalSinceNow * 1000)]).joined(separator: "\n")
    }
  }

  // MARK: Words

  /// The folder a file is in, short enough for a row: "~/Documents", "…/garden/research".
  static func place(_ path: String) -> String {
    let folder = ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    guard folder.count > 34 else { return folder }
    var out = ""
    for part in folder.split(separator: "/").reversed() {
      if !out.isEmpty, out.count + part.count > 32 { break }
      out = out.isEmpty ? String(part) : part + "/" + out
    }
    return "…/" + out
  }
  var line: String {
    switch state {
    case .off: "Names and folders only, never what is in a file. The list stays on this Mac."
    case .reading: "Reading the names for the first time. macOS may ask about some folders."
    case .ready(let n): "\(n.formatted()) files. New ones are there when you open Foray."
    case .failed(let why): "The names could not be read: \(why)."
    }
  }
}
