import AppKit
import Foundation

/// Lets other programs of this user ask for what Foray itself holds: caffeinate, lid-closed awake, keeping the display on,
/// and timers. One connection is one request: a line of JSON in, a line of JSON out, with the whole state every time.
/// Nothing that could lose work is offered, nothing leaves the Mac, and no request opens a window or takes the keyboard.
///   ~/Library/Application Support/Foray/control.sock   {"do":"state"}   (the settings guide lists the rest)
final class ControlSocket {
  static let folder = Home.settings.deletingLastPathComponent()
  typealias Answer = (Data) -> Void
  private let folder: URL
  private let handle: (Data, @escaping Answer) -> Void
  private let queue = DispatchQueue(label: "local.foray.socket", qos: .userInitiated)
  private let work = DispatchQueue(label: "local.foray.socket.requests", qos: .userInitiated, attributes: .concurrent)
  private var lock: Int32 = -1, listening: Int32 = -1, source: DispatchSourceRead?, busy = 0
  private static let most = 64 * 1024, atOnce = 16

  /// `handle` is called on the main thread and may answer later.
  init(_ folder: URL = ControlSocket.folder, _ handle: @escaping (Data, @escaping Answer) -> Void) { (self.folder, self.handle) = (folder, handle) }

  /// The first Foray has the socket; another waits, without polling, until that one is gone.
  func start() {
    let file = folder.appendingPathComponent("control.lock").path
    lock = open(file, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { return Record.note("socket: no lock file: \(Self.why())") }
    if flock(lock, LOCK_EX | LOCK_NB) == 0 { return queue.async { self.listen() } }
    Record.note("socket: another Foray has it; waiting for it to quit")
    let lock = lock
    Thread.detachNewThread { [weak self] in
      while flock(lock, LOCK_EX) != 0 { if errno != EINTR { return } }
      self?.queue.async { self?.listen() }
    }
  }
  func stop() {
    queue.sync {
      source?.cancel()
      source = nil
      if lock >= 0 { close(lock) }
      lock = -1
    }
  }
  private static func why() -> String { "\(String(cString: strerror(errno))) (\(errno))" }

  static func address(_ path: String) -> sockaddr_un? {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
    return a
  }
  private func listen() {
    guard lock >= 0 else { return }
    func fail(_ what: String) { Record.note("socket: \(what)") }
    var info = stat()
    guard lstat(folder.path, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { return fail("others may write in Foray's folder, so there is none") }
    let path = folder.appendingPathComponent("control.sock").path
    guard var a = Self.address(path) else { return fail("the path is too long") }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return fail(Self.why()) }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    unlink(path)  // left by a crash: the lock says nobody uses it
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
    // Nobody can connect before listen, so the mode is right from the start
    guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else { fail(Self.why()); close(fd); return }
    listening = fd
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setEventHandler { [weak self] in self?.accept() }
    source.setCancelHandler { close(fd) }
    self.source = source
    source.activate()
    Record.note("socket: open")
  }
  private func accept() {
    while true {
      let fd = Darwin.accept(listening, nil, nil)
      guard fd >= 0 else { return }
      var uid = uid_t.max, gid = gid_t.max, on: Int32 = 1, limit = timeval(tv_sec: 2, tv_usec: 0)
      _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
      _ = fcntl(fd, F_SETFL, 0)
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
      for o in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(fd, SOL_SOCKET, o, &limit, socklen_t(MemoryLayout<timeval>.size)) }
      guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(), busy < Self.atOnce else {
        Record.note("socket: turned away, " + (busy >= Self.atOnce ? "too many at once" : "another user"))
        close(fd)
        continue
      }
      busy += 1
      work.async { self.serve(fd) }
    }
  }
  private func serve(_ fd: Int32) {
    func end() { close(fd); queue.async { self.busy -= 1 } }
    var data = Data(), block = [UInt8](repeating: 0, count: 4096)
    let limit = DispatchTime.now() + 2
    while !data.contains(10) {
      let n = read(fd, &block, block.count)
      if n == 0, !data.isEmpty { break }  // a request that ends without its newline
      guard n > 0, data.count + n <= Self.most, DispatchTime.now() < limit else {
        if !data.isEmpty || n < 0 { Record.note("socket: a request that didn't come whole, \(data.count) bytes") }
        return end()
      }
      data.append(contentsOf: block[..<n])
    }
    let request = Data(data.prefix { $0 != 10 })
    DispatchQueue.main.async {
      self.handle(request) { answer in
        self.work.async {
          let bytes = [UInt8](answer + [10])
          var sent = 0
          while sent < bytes.count {
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
            guard n > 0 else { Record.note("socket: nobody took the answer: \(Self.why())"); break }
            sent += n
          }
          end()
        }
      }
    }
  }

  /// The other side: one request, for `Foray --ask`. Nil when no Foray answers.
  static func ask(_ request: Data, _ folder: URL = ControlSocket.folder) -> Data? {
    guard var a = address(folder.appendingPathComponent("control.sock").path) else { return nil }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(fd) }
    var on: Int32 = 1, limit = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) } }) == 0 else { return nil }
    let line = [UInt8](request + [10])
    guard write(fd, line, line.count) == line.count else { return nil }
    var out = Data(), block = [UInt8](repeating: 0, count: 4096)
    while case let n = read(fd, &block, block.count), n > 0 { out.append(contentsOf: block[..<n]) }
    return out.isEmpty ? nil : out
  }
}

/// What a request means. Turning on what is on leaves it on.
struct ControlRequests {
  /// What Foray holds. Tests bring their own, so they change nothing on this Mac.
  struct Host {
    var on: (Feature) -> Bool
    /// nil: off. distantFuture: until stopped.
    var caffeinated: () -> Date?, lid: () -> Date?, display: () -> Bool, timers: () -> [Timers.Item]
    /// Each says what went wrong, in a sentence a person can be told, or nil.
    var caffeinate: (Bool, Int?) -> String?
    var setLid: (Bool, Int?, @escaping (String?) -> Void) -> Void
    var keepDisplay: (Bool) -> String?
    var startTimer: (Int, String) -> Void
    var cancelTimer: (Int) -> Void

    static let foray = Host(
      on: { Actions.shared.on($0) }, caffeinated: { Actions.shared.caffeinatedUntil }, lid: { LidAwake.shared.until }, display: { Actions.shared.displayKeptOn }, timers: { Timers.shared.items },
      caffeinate: { on, minutes in
        if on { Actions.shared.caffeinate(minutes: minutes) } else { Actions.shared.stopCaffeinate() }
        return on && Actions.shared.caffeinatedUntil == nil ? "macOS didn't let Foray keep the Mac awake." : nil
      },
      setLid: { LidAwake.shared.set($0, minutes: $1, done: $2) },
      keepDisplay: { on in
        Actions.shared.keepDisplayOn(on)
        return on && !Actions.shared.displayKeptOn ? "macOS didn't let Foray keep the display on." : nil
      },
      startTimer: { Timers.shared.start($0, $1) }, cancelTimer: { Timers.shared.cancel($0) })
  }
  let host: Host

  private func state() -> [String: Any] {
    func until(_ d: Date?) -> [String: Any] {
      guard let d else { return ["on": false] }
      return ["on": true, "until": d == .distantFuture ? NSNull() : Int(d.timeIntervalSince1970.rounded())]
    }
    return [
      "v": 1, "caffeinate": until(host.caffeinated()), "lidAwake": until(host.lid()), "keepDisplayOn": ["on": host.display()],
      "timers": host.timers().map { ["id": $0.id, "label": $0.label, "end": Int($0.end.timeIntervalSince1970.rounded())] as [String: Any] },
    ]
  }

  func answer(_ request: Data, _ reply: @escaping (Data) -> Void) {
    var name = "a request that isn't JSON"
    func end(_ why: String?) {
      if name != "state" || why != nil { Record.note("socket: \(name): " + (why ?? "done")) }
      var out = state()
      out["ok"] = why == nil
      if let why { out["why"] = why }
      reply((try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{\"ok\":false}".utf8))
    }
    guard let r = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] else { return end("Foray couldn't read that request.") }
    let known = ["state", "caffeinate", "lidAwake", "keepDisplayOn", "timer", "cancelTimer"]
    guard let what = r["do"] as? String, known.contains(what) else { name = "an unknown request"; return end("Foray can't do that. It knows " + known.joined(separator: ", ") + ".") }
    name = what
    if what == "state" { return end(nil) }
    let feature: Feature = what.lowercased().hasSuffix("timer") ? .timers : .caffeinate
    guard host.on(feature) else { return end("“\(feature.title)” is turned off in Foray's settings.") }

    func truth(_ v: Any?) -> Bool? { (v as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil } }
    let given = r["minutes"].flatMap { $0 is NSNull ? nil : $0 }, minutes = truth(given) == nil ? given as? Double : nil
    if given != nil {
      guard let minutes, minutes.isFinite, minutes * 60 >= 1, minutes <= 7 * 24 * 60 else { return end("The time has to be between a second and 7 days.") }
    }
    switch what {
    case "timer":
      guard let minutes else { return end("A timer needs to know how many minutes.") }
      let label = (r["label"] as? String ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
      host.startTimer(Int((minutes * 60).rounded()), String(label.prefix(200)))
      end(nil)
    case "cancelTimer":
      if r["id"] as? String == "all" { host.timers().forEach { host.cancelTimer($0.id) }; return end(nil) }
      guard let id = r["id"] as? Int, host.timers().contains(where: { $0.id == id }) else { return end("There is no such timer.") }
      host.cancelTimer(id)
      end(nil)
    default:
      guard let on = truth(r["on"]) else { return end("Foray needs to know whether to turn that on or off.") }
      let whole = minutes.map { max(1, Int($0.rounded(.up))) }
      switch what {
      case "caffeinate": end(host.caffeinate(on, whole))
      case "lidAwake": host.setLid(on, whole) { end($0) }
      default: end(host.keepDisplay(on))
      }
    }
  }
}
