import AppKit
import Catalog

// Open tabs and windows of a few apps, searched like any other row.
// Light by design: no timers. A source is read with one bulk Apple Event when
// its app stops being frontmost, when the palette opens over it, and at launch.
// Apps that are not running are never contacted (an Apple Event would launch them).
let tabTargetPrefix = "foray-tab:"

// Raw Apple Events: no AppleScript compiler, a few hundred microseconds per round trip.
enum AE {
  static func code(_ s: String) -> FourCharCode {
    s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
  }
  private static func spec(
    _ cls: String, _ form: String, _ data: NSAppleEventDescriptor, from: NSAppleEventDescriptor
  ) -> NSAppleEventDescriptor {
    let r = NSAppleEventDescriptor.record()
    r.setDescriptor(NSAppleEventDescriptor(typeCode: code(cls)), forKeyword: code("want"))
    r.setDescriptor(from, forKeyword: code("from"))
    r.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
    r.setDescriptor(data, forKeyword: code("seld"))
    return r.coerce(toDescriptorType: code("obj "))!
  }
  static let app = NSAppleEventDescriptor.null()
  static func all(_ cls: String, of from: NSAppleEventDescriptor = app) -> NSAppleEventDescriptor {
    var all = code("all ")
    let ordinal = NSAppleEventDescriptor(
      descriptorType: code("abso"), bytes: &all, length: MemoryLayout<FourCharCode>.size)!
    return spec(cls, "indx", ordinal, from: from)
  }
  static func index(_ cls: String, _ i: Int, of from: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
    spec(cls, "indx", NSAppleEventDescriptor(int32: Int32(i)), from: from)
  }
  static func id(_ cls: String, _ key: String, of from: NSAppleEventDescriptor = app)
    -> NSAppleEventDescriptor
  {
    let data = Int32(key).map { NSAppleEventDescriptor(int32: $0) } ?? NSAppleEventDescriptor(string: key)
    return spec(cls, "ID  ", data, from: from)
  }
  static func named(_ cls: String, _ name: String) -> NSAppleEventDescriptor {
    spec(cls, "name", NSAppleEventDescriptor(string: name), from: app)
  }
  static func prop(_ p: String, of from: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
    spec("prop", "prop", NSAppleEventDescriptor(typeCode: code(p)), from: from)
  }
  private static func event(_ cls: String, _ id: String, _ bundle: String) -> NSAppleEventDescriptor {
    NSAppleEventDescriptor(
      eventClass: code(cls), eventID: code(id),
      targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundle),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
  }
  // Each in its own autorelease pool: a background queue drains its pool when it pleases, and every
  // reply (several KB) stayed in memory.
  static func get(_ bundle: String, _ object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
    autoreleasepool {
      let e = event("core", "getd", bundle)
      e.setParam(object, forKeyword: code("----"))
      let reply = try? e.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
      return reply?.paramDescriptor(forKeyword: code("----"))
    }
  }
  @discardableResult static func set(
    _ bundle: String, _ object: NSAppleEventDescriptor, to value: NSAppleEventDescriptor
  ) -> Bool {
    autoreleasepool {
      let e = event("core", "setd", bundle)
      e.setParam(object, forKeyword: code("----"))
      e.setParam(value, forKeyword: code("data"))
      guard let reply = try? e.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1) else {
        return false
      }
      return reply.paramDescriptor(forKeyword: code("errn")) == nil
    }
  }
  /// Makes a window for a file or folder and gives it bounds. The first is sent without waiting, so the
  /// app finds the second right behind it and takes it before drawing the window. Returns once it has:
  /// an open sent sooner made the app draw the window first in 4 of 15 tries, this order in 3 of 30.
  static func make(_ bundle: String, _ cls: String, at url: URL, named name: String, bounds: CGRect) {
    autoreleasepool {
      let new = event("core", "crel", bundle)
      new.setParam(NSAppleEventDescriptor(typeCode: code(cls)), forKeyword: code("kocl"))
      new.setParam(NSAppleEventDescriptor(fileURL: url), forKeyword: code("to  "))
      let corners = NSAppleEventDescriptor.list()
      for (i, v) in [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].enumerated() {
        corners.insert(NSAppleEventDescriptor(int32: Int32(v)), at: i + 1)
      }
      let place = event("core", "setd", bundle)
      place.setParam(prop("pbnd", of: named(cls, name)), forKeyword: code("----"))
      place.setParam(corners, forKeyword: code("data"))
      _ = try? new.sendEvent(options: [.noReply, .neverInteract], timeout: 1)
      _ = try? place.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
    }
  }
  @discardableResult static func command(
    _ bundle: String, _ cls: String, _ id: String, _ object: NSAppleEventDescriptor
  ) -> Bool {
    autoreleasepool {
      let e = event(cls, id, bundle)
      e.setParam(object, forKeyword: code("----"))
      guard let reply = try? e.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1) else {
        return false
      }
      return reply.paramDescriptor(forKeyword: code("errn")) == nil
    }
  }
}

private struct Source {
  let bundle: String
  let label: String
  /// Property specifiers, one bulk get each; results are passed to parse in order.
  let read: [NSAppleEventDescriptor]
  let parse: ([NSAppleEventDescriptor]) -> [Command]
  let activate: (_ key: String) -> Bool
}

private func items(_ d: NSAppleEventDescriptor?) -> [NSAppleEventDescriptor] {
  guard let d, d.descriptorType == AE.code("list") else { return d.map { [$0] } ?? [] }
  guard d.numberOfItems > 0 else { return [] }
  return (1...d.numberOfItems).compactMap { d.atIndex($0) }
}
private func text(_ d: NSAppleEventDescriptor) -> String {
  d.stringValue ?? String(d.int32Value)
}
private func target(_ bundle: String, _ key: String) -> String {
  tabTargetPrefix + bundle + "|" + key
}
/// Some tools prefix tab names with a status mark ("🌕 api"); search the bare name.
private func bare(_ name: String) -> String {
  var s = Substring(name)
  while let c = s.first, !c.isLetter, !c.isNumber, c != "(", c != "[" { s = s.dropFirst() }
  return s.isEmpty ? name : String(s)
}

private let ghostty = "com.mitchellh.ghostty"
private let chrome = "com.google.Chrome"
private let safari = "com.apple.Safari"
private let finder = "com.apple.finder"
private let firefox = "org.mozilla.firefox"

private let ghosttyTabs = AE.all("Gtab", of: AE.all("Gwnd"))
private let ghosttyTerminals = AE.all("Gtrm", of: ghosttyTabs)

private let sources: [Source] = [
  Source(
    bundle: ghostty, label: "Ghostty Tab",
    // Every split is its own row: the tab's name, plus the pane title when a tab is split.
    read: [
      AE.prop("pnam", of: ghosttyTabs), AE.prop("ID  ", of: ghosttyTerminals),
      AE.prop("pnam", of: ghosttyTerminals), AE.prop("Gwdr", of: ghosttyTerminals),
    ],
    parse: { r in
      let tabNames = items(r[0]).flatMap(items).map(text)
      let ids = items(r[1]).flatMap(items).map { items($0).map(text) }
      let titles = items(r[2]).flatMap(items).map { items($0).map(text) }
      let dirs = items(r[3]).flatMap(items).map { items($0).map(text) }
      var out = [Command]()
      for (t, tab) in tabNames.enumerated() where t < ids.count {
        let panes = ids[t]
        for (i, id) in panes.enumerated() {
          if t < dirs.count, i < dirs[t].count { WindowIndex.shared.ghosttyDirs[id] = dirs[t][i] }
          var name = bare(tab)
          if panes.count > 1, t < titles.count, i < titles[t].count {
            let pane = bare(titles[t][i])
            if !pane.isEmpty && pane != name { name += " · " + pane }
          }
          out.append(Command(name, target(ghostty, id)))
        }
      }
      return out
    },
    activate: { key in
      // focus alone raises only that window; activate would raise them all.
      AE.command(ghostty, "Ghst", "Fcus", AE.id("Gtrm", key))
    }),
  Source(
    bundle: chrome, label: "Chrome Tab",
    read: [
      AE.prop("ID  ", of: AE.all("cwin")), AE.prop("pnam", of: AE.all("CrTb", of: AE.all("cwin"))),
      AE.prop("ID  ", of: AE.all("CrTb", of: AE.all("cwin"))),
    ],
    parse: { r in browserTabs(r, bundle: chrome) },
    activate: { key in
      let p = key.split(separator: ":").map(String.init)
      guard p.count == 2 else { return false }
      let window = AE.id("cwin", p[0])
      let ids = items(AE.get(chrome, AE.prop("ID  ", of: AE.all("CrTb", of: window)))).map(text)
      guard let i = ids.firstIndex(of: p[1]) else { return false }
      AE.set(chrome, AE.prop("acTI", of: window), to: NSAppleEventDescriptor(int32: Int32(i + 1)))
      return AE.set(chrome, AE.prop("pidx", of: window), to: NSAppleEventDescriptor(int32: 1))
    }),
  Source(
    bundle: safari, label: "Safari Tab",
    read: [AE.prop("ID  ", of: AE.all("cwin")), AE.prop("pnam", of: AE.all("bTab", of: AE.all("cwin")))],
    parse: { r in browserTabs(r, bundle: safari) },
    activate: { key in
      let p = key.split(separator: ":").map(String.init)
      guard p.count == 2, let i = Int(p[1]) else { return false }
      let window = AE.id("cwin", p[0])
      AE.set(safari, AE.prop("cTab", of: window), to: AE.index("bTab", i, of: window))
      return AE.set(safari, AE.prop("pidx", of: window), to: NSAppleEventDescriptor(int32: 1))
    }),
  Source(
    bundle: finder, label: "Finder Window",
    read: [AE.prop("ID  ", of: AE.all("brow")), AE.prop("pnam", of: AE.all("brow"))],
    parse: { r in
      let ids = items(r[0]).map(text)
      let names = items(r[1]).map(text)
      return zip(ids, names).map { Command($1, target(finder, $0)) }
    },
    activate: { key in
      AE.set(finder, AE.prop("pidx", of: AE.id("brow", key)), to: NSAppleEventDescriptor(int32: 1))
    }),
]

/// {window ids, tab titles per window, [tab ids per window]}. Safari has no tab
/// ids, so its key is the tab's 1-based index.
private func browserTabs(_ r: [NSAppleEventDescriptor], bundle: String) -> [Command] {
  let windows = items(r[0]).map(text)
  let titles = items(r[1])
  let tabIDs = r.count > 2 ? items(r[2]) : []
  var out = [Command]()
  for (w, window) in windows.enumerated() where w < titles.count {
    let names = items(titles[w]).map(text)
    let ids = w < tabIDs.count ? items(tabIDs[w]).map(text) : []
    for (i, name) in names.enumerated() {
      let key = window + ":" + (i < ids.count ? ids[i] : String(i + 1))
      out.append(Command(name, target(bundle, key)))
    }
  }
  return out
}

final class WindowIndex {
  static let shared = WindowIndex()
  private(set) var bySource = [String: [Command]]()
  /// Ghostty terminal id → working directory, from the last read.
  var ghosttyDirs = [String: String]()
  var changed: (() -> Void)?
  private var observers = [NSObjectProtocol]()

  var all: [Command] { sources.flatMap { bySource[$0.bundle] ?? [] } + (bySource[firefox] ?? []) }

  // Firefox: the Foray Tabs extension pushes snapshots through ForayTabsHost,
  // which writes firefox-tabs.json; a kqueue watch reads it only when it changes.
  private var firefoxWatch: PathWatch?
  private static let firefoxDir = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Foray")
  private static let firefoxSnapshot = firefoxDir.appendingPathComponent("firefox-tabs.json")
  private static let firefoxCommand = firefoxDir.appendingPathComponent("firefox-activate")

  private func readFirefox() {
    io.async {
      var next = [Command]()
      if let data = try? Data(contentsOf: Self.firefoxSnapshot),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let tabs = json["tabs"] as? [[String: Any]]
      {
        for tab in tabs {
          guard let id = tab["id"] as? Int else { continue }
          let title = tab["title"] as? String ?? ""
          next.append(Command(title, target(firefox, String(id))))
        }
      }
      DispatchQueue.main.async {
        let old = self.bySource[firefox] ?? []
        guard next.map({ $0.target + $0.name }) != old.map({ $0.target + $0.name }) else { return }
        self.bySource[firefox] = next.isEmpty ? nil : next
        self.changed?()
      }
    }
  }

  func label(for target: String) -> String? {
    guard target.hasPrefix(tabTargetPrefix) else { return nil }
    let bundle = target.dropFirst(tabTargetPrefix.count).split(separator: "|").first.map(String.init)
    if bundle == firefox { return "Firefox Tab" }
    return sources.first { $0.bundle == bundle }?.label
  }
  func appPath(for target: String) -> String? {
    guard target.hasPrefix(tabTargetPrefix),
      let bundle = target.dropFirst(tabTargetPrefix.count).split(separator: "|").first
    else { return nil }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: String(bundle))?.path
  }
  /// The Ghostty terminal whose working directory is this folder, if one is open.
  func ghosttyTab(in directory: String) -> Command? {
    let dir = (directory as NSString).expandingTildeInPath
    return bySource["com.mitchellh.ghostty"]?.first {
      let id = $0.target.split(separator: "|").last.map(String.init) ?? ""
      return ghosttyDirs[id] == dir
    }
  }

  func start() {
    let center = NSWorkspace.shared.notificationCenter
    observers.append(
      center.addObserver(
        forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let id = app?.bundleIdentifier { self?.refresh(id) }
      })
    observers.append(
      center.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let id = app?.bundleIdentifier, self?.bySource.removeValue(forKey: id) != nil {
          self?.changed?()
        }
      })
    firefoxWatch = PathWatch([Self.firefoxSnapshot.path]) { [weak self] in self?.readFirefox() }
    readFirefox()
    // Initial read, spread out so launch stays quick.
    for (i, source) in sources.enumerated() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(i) * 0.1) { [weak self] in
        self?.refresh(source.bundle)
      }
    }
  }

  /// Called when the palette opens: the frontmost app never deactivated, so reread it.
  func refreshFrontmost() {
    if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier { refresh(id) }
  }

  private func running(_ bundle: String) -> Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
  }

  // Each app answers an Apple Event on its next run-loop turn (~17 ms), so reads
  // and switches run on a background queue; the palette never waits for them.
  private let io = DispatchQueue(label: "local.foray.windows", qos: .userInitiated)
  private var inFlight = Set<String>()

  func refresh(_ bundle: String, wait: Bool = false) {
    guard let source = sources.first(where: { $0.bundle == bundle }), running(bundle),
      inFlight.insert(bundle).inserted
    else { return }
    if wait {  // CLI measurement only, called on the main thread
      apply(source, source.read.map { AE.get(bundle, $0) })
      return
    }
    io.async {
      let results = source.read.map { AE.get(bundle, $0) }
      DispatchQueue.main.async { self.apply(source, results) }
    }
  }

  private func apply(_ source: Source, _ results: [NSAppleEventDescriptor?]) {
    let bundle = source.bundle
    inFlight.remove(bundle)
    guard let first = results.first, first != nil else { return }
    let next = source.parse(results.map { $0 ?? NSAppleEventDescriptor.list() })
    let old = bySource[bundle] ?? []
    guard next.map({ $0.target + $0.name }) != old.map({ $0.target + $0.name }) else { return }
    bySource[bundle] = next
    changed?()
  }

  /// Switch in the background; beep and reread if the tab is gone.
  func activate(_ target: String) {
    io.async {
      let ok = self.activateNow(target)
      if !ok { DispatchQueue.main.async { NSSound.beep() } }
    }
  }

  @discardableResult func activateNow(_ target: String) -> Bool {
    let body = target.dropFirst(tabTargetPrefix.count)
    guard let bar = body.firstIndex(of: "|") else { return false }
    let bundle = String(body[..<bar])
    let key = String(body[body.index(after: bar)...])
    if bundle == firefox {
      guard running(firefox), (try? Data(contentsOf: Self.firefoxSnapshot)) != nil else { return false }
      let nonce = String(DispatchTime.now().uptimeNanoseconds)
      return (try? (key + " " + nonce).write(to: Self.firefoxCommand, atomically: true, encoding: .utf8))
        != nil
    }
    guard let source = sources.first(where: { $0.bundle == bundle }), running(bundle) else {
      return false
    }
    guard source.activate(key) else {
      DispatchQueue.main.async { self.refresh(bundle) }
      return false
    }
    // Bring the app forward without raising all of its windows. Ghostty's focus already did.
    if bundle != "com.mitchellh.ghostty" {
      NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate(
        options: [])
    }
    return true
  }
}
