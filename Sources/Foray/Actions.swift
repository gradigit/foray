import AppKit
import Carbon
import Catalog
import IOKit.pwr_mgt

// Built-in commands: system, caffeinate, Night Shift, Spotify, media keys, folders.
// Each group can be turned off in Settings (disabledFeatures). Rows are static
// except caffeinate and Now Playing, which rebuild the catalog when they change.
let actionTargetPrefix = "foray-action:"

enum Feature: String, CaseIterable {
  case system, caffeinate, nightShift, spotify, media, folders, processes, calculator, emoji, timers, windows, warmAgent
  var title: String {
    switch self {
    case .system: "System commands"
    case .caffeinate: "Caffeinate"
    case .nightShift: "Night Shift"
    case .spotify: "Spotify"
    case .media: "Media keys (any player)"
    case .folders: "Standard folders"
    case .processes: "Processes (k + space)"
    case .calculator: "Calculator"
    case .emoji: "Emoji and symbols (: + space)"
    case .timers: "Timers"
    case .windows: "Window layouts (via LiquidBar)"
    case .warmAgent: "Ready Claude sessions for ~/ai-temp (~80 MB each)"
    }
  }
}

final class Actions {
  static let shared = Actions()
  var disabled = Set<Feature>()
  var changed: (() -> Void)?
  func on(_ f: Feature) -> Bool { !disabled.contains(f) }

  // MARK: Rows

  var rows: [Command] {
    var out = [Command]()
    func add(_ f: Feature, _ name: String, _ id: String, _ aliases: [String] = []) {
      if on(f) { out.append(Command(name, actionTargetPrefix + id, aliases: aliases.isEmpty ? nil : aliases)) }
    }
    add(.system, "Lock Mac", "lock", ["lock", "lock screen"])
    add(.system, "Sleep", "sleep")
    add(.system, "Turn Off Display", "displayoff", ["display off", "screen off"])
    add(.system, "Restart", "restart", ["reboot"])
    add(.system, "Shut Down", "shutdown", ["power off", "turn off"])
    add(.system, "Log Out", "logout", ["sign out"])
    add(.system, "Empty Trash", "emptytrash")
    add(.system, "Toggle Dark Mode", "darkmode", ["dark mode", "light mode", "appearance"])
    add(.system, "Eject All Disks", "eject", ["eject"])
    add(.system, "Toggle Hidden Files", "hiddenfiles", ["show hidden files", "dotfiles"])
    add(.system, "Hide Other Apps", "hideothers", ["hide all"])
    add(.system, "Quit All Apps", "quitall")
    add(.nightShift, "Toggle Night Shift", "nightshift", ["night shift", "blue light"])
    if on(.caffeinate) {
      if let until = LidAwake.shared.until {
        let left = until == .distantFuture ? "until stopped" : "\(max(1, Int(until.timeIntervalSinceNow / 60))) min left"
        out.append(Command("Stop Lid-Closed Awake (\(left))", actionTargetPrefix + "lidawake", aliases: ["lid", "backpack"]))
      } else {
        out.append(Command("Stay Awake with Lid Closed", actionTargetPrefix + "lidawake", aliases: ["lid", "backpack", "clamshell"]))
      }
      if let until = caffeinatedUntil {
        let left = until == .distantFuture ? "until stopped" : "\(max(1, Int(until.timeIntervalSinceNow / 60))) min left"
        out.append(Command("Stop Caffeinate (\(left))", actionTargetPrefix + "caffeinate", aliases: ["caf", "awake"]))
      } else {
        out.append(Command("Caffeinate", actionTargetPrefix + "caffeinate", aliases: ["caf", "awake", "keep awake"]))
      }
      out.append(Command(
        displayKeptOn ? "Stop Keeping Display On" : "Keep Display On (No Screensaver)",
        actionTargetPrefix + "keepdisplay", aliases: ["caffeinate display", "no screensaver"]))
    }
    if Companions.spotify {
    add(.spotify, "Spotify Play/Pause", "spotify:playpause", ["play", "pause"])
    add(.spotify, "Spotify Next Track", "spotify:next", ["next track", "skip"])
    add(.spotify, "Spotify Previous Track", "spotify:previous", ["previous track"])
    }
    if Companions.thud {
    let like = Self.likeRow(spotifyLike, song: nowPlaying)
    add(.spotify, like.name, "spotify:like",
      ["like", "like song", "save song", "spotify like", "spotify save", "unlike", "좋아요"])
    add(.spotify, "Toggle Now Playing Overlay", "overlay:toggle", ["overlay", "now playing", "lyrics"])
    add(.spotify, "Now Playing Overlay Settings", "overlay:settings", ["overlay settings"])
    }
    if on(.spotify), let nowPlaying {
      out.append(Command("Now Playing: \(nowPlaying)", actionTargetPrefix + "spotify:playpause"))
    }
    add(.media, "Media Play/Pause", "media:play", ["media play"])
    add(.media, "Media Next", "media:next")
    add(.media, "Media Previous", "media:previous")
    if on(.folders) { out += Self.folders }
    if on(.windows), Companions.liquidBar {
      out += Self.layouts.map { Command($0.0, actionTargetPrefix + "window:" + $0.1, aliases: $0.2) }
    }
    return out
  }

  /// LiquidBar window commands (raw names from its WindowCommand enum).
  static let layouts: [(String, String, [String])] = [
    ("Left Half", "left_half", ["lh"]), ("Right Half", "right_half", ["rh"]),
    ("Top Half", "top_half", ["th"]), ("Bottom Half", "bottom_half", ["bh"]),
    ("Left Third", "left_third", ["l3"]), ("Center Third", "center_third", ["c3"]),
    ("Right Third", "right_third", ["r3"]), ("Left Two Thirds", "left_two_thirds", ["l23", "left 2/3"]),
    ("Right Two Thirds", "right_two_thirds", ["r23", "right 2/3"]),
    ("Top Left Quarter", "top_left_quarter", ["tl"]), ("Top Right Quarter", "top_right_quarter", ["tr"]),
    ("Bottom Left Quarter", "bottom_left_quarter", ["bl"]),
    ("Bottom Right Quarter", "bottom_right_quarter", ["br"]),
    ("First Fourth", "first_fourth", ["f1/4"]), ("Second Fourth", "second_fourth", []),
    ("Third Fourth", "third_fourth", []), ("Last Fourth", "last_fourth", ["last quarter"]),
    ("Maximize Window", "maximize", ["max", "full"]), ("Center Window", "center", ["center"]),
    ("Reasonable Size", "reasonable_size", []), ("Restore Window", "undo", ["undo window"]),
    ("Move to Left Display", "send_left", []), ("Move to Right Display", "send_right", []),
  ]

  static var folders: [Command] {
    let home = NSHomeDirectory()
    let shots =
      (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
      .map { ($0 as NSString).expandingTildeInPath } ?? home + "/Desktop"
    let list: [(String, String, [String])] = [
      ("Home", home, ["~"]), ("Desktop", home + "/Desktop", []), ("Documents", home + "/Documents", ["docs"]),
      ("Applications", "/Applications", []), ("iCloud Drive", home + "/Library/Mobile Documents/com~apple~CloudDocs", ["icloud"]),
      ("Screenshots", shots, []), ("Trash", home + "/.Trash", ["bin"]), ("Library", home + "/Library", []),
    ]
    return list.filter { FileManager.default.fileExists(atPath: $0.1) }.map { Command($0.0, $0.1, aliases: $0.2.isEmpty ? nil : $0.2) }
  }

  /// "caf 30m", "caffeinate 2h" → a timed caffeinate row.
  func typedRows(_ text: String) -> [Command] {
    guard on(.caffeinate) else { return [] }
    let parts = text.lowercased().split(separator: " ")
    if parts.count == 2, ["lid", "backpack"].contains(parts[0]), let minutes = Self.minutes(String(parts[1])) {
      let label = minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
      return [Command("Stay Awake with Lid Closed for \(label)", actionTargetPrefix + "lidawake:\(minutes)")]
    }
    guard parts.count == 2, ["caf", "caffeinate", "awake"].contains(parts[0]),
      let minutes = Self.minutes(String(parts[1]))
    else { return [] }
    let label = minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    return [Command("Caffeinate for \(label)", actionTargetPrefix + "caffeinate:\(minutes)")]
  }

  static func minutes(_ s: String) -> Int? {
    if s.hasSuffix("h"), let h = Double(s.dropLast()) { return Int(h * 60) }
    if s.hasSuffix("m"), let m = Int(s.dropLast()) { return m }
    if s.hasSuffix("min"), let m = Int(s.dropLast(3)) { return m }
    return Int(s)
  }

  // MARK: Running

  func run(_ target: String) {
    let id = String(target.dropFirst(actionTargetPrefix.count))
    switch id {
    case "lock": lock()
    case "sleep": pmset("sleepnow")
    case "displayoff": pmset("displaysleepnow")
    case "restart": if confirm("Restart now?") { loginwindow("rest") }
    case "shutdown": if confirm("Shut down now?") { loginwindow("shut") }
    case "logout": if confirm("Log out now?") { loginwindow("rlgo") }
    case "emptytrash": if confirm("Empty the Trash? This cannot be undone.") { finder("fndr", "empt", nil) }
    case "darkmode": script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
    case "eject": script("tell application \"Finder\" to eject (every disk whose ejectable is true)")
    case "hiddenfiles": toggleHiddenFiles()
    case "hideothers": NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isActive }.forEach { $0.hide() }
    case "quitall": quitAll()
    case "nightshift": NightShift.toggle()
    case "lidawake": LidAwake.shared.isOn ? LidAwake.shared.stop() : LidAwake.shared.start(minutes: nil)
    case "caffeinate": caffeinatedUntil == nil ? caffeinate(minutes: nil) : stopCaffeinate()
    case "keepdisplay": keepDisplayOn(!displayKeptOn)
    case "spotify:playpause": spotify("PlPs")
    case "spotify:next": spotify("Next")
    case "spotify:previous": spotify("Prev")
    case "spotify:like":
      let like = Self.likeRow(spotifyLike, song: nowPlaying)
      switch like.does {
      case .toggle: toggleSpotifyLike()
      case .tell(let words): Self.tellOverlay(words)
      case .nothing: NSSound.beep()
      }
    // THUD draws the overlay and listens for these (NowPlayingOverlay.command).
    case "overlay:toggle", "overlay:settings":
      Self.tellOverlay(String(id.dropFirst("overlay:".count)))
    case "media:play": mediaKey(16)
    case "media:next": mediaKey(17)
    case "media:previous": mediaKey(18)
    default:
      if id.hasPrefix("window:") {
        // LiquidBar moves the focused window; Foray's panel never takes focus.
        DistributedNotificationCenter.default().postNotificationName(
          Notification.Name("com.gradigit.LiquidBar.windowCommand"), object: String(id.dropFirst(7)),
          userInfo: nil, deliverImmediately: true)
        return
      }
      if id.hasPrefix("caffeinate:"), let m = Int(id.dropFirst(11)) { caffeinate(minutes: m) }
      if id.hasPrefix("lidawake:"), let m = Int(id.dropFirst(9)) { LidAwake.shared.start(minutes: m) }
    }
  }

  private func confirm(_ question: String) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = question
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  private func pmset(_ arg: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = [arg]
    try? p.run()
  }

  private func lock() {
    // SACLockScreenImmediate locks like Control-Command-Q.
    guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
      let sym = dlsym(h, "SACLockScreenImmediate")
    else { return pmset("displaysleepnow") }
    typealias Lock = @convention(c) () -> Int32
    _ = unsafeBitCast(sym, to: Lock.self)()
  }

  private func appleEvent(_ bundle: String, _ cls: String, _ id: String) -> NSAppleEventDescriptor {
    NSAppleEventDescriptor(
      eventClass: AE.code(cls), eventID: AE.code(id),
      targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundle),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
  }
  private func loginwindow(_ id: String) {
    _ = try? appleEvent("com.apple.loginwindow", "aevt", id).sendEvent(options: [.noReply], timeout: 5)
  }
  private func finder(_ cls: String, _ id: String, _ object: NSAppleEventDescriptor?) {
    let e = appleEvent("com.apple.finder", cls, id)
    if let object { e.setParam(object, forKeyword: AE.code("----")) }
    _ = try? e.sendEvent(options: [.noReply], timeout: 5)
  }
  private func script(_ source: String) {
    // Not NSAppleScript, which leaves 12 MB of macOS's malware rules in this process.
    DispatchQueue.global(qos: .userInitiated).async { osascript(source) }
  }
  private func spotify(_ id: String) {
    DispatchQueue.global(qos: .userInitiated).async {
      // Soloist, Spotify's windowless player, when it is the one playing: THUD controls it.
      let key = ["PlPs": "playpause", "Next": "next", "Prev": "previous"][id] ?? ""
      if SpotifySearch.ask(["do": "press", "key": key])?["ok"] as? Bool != true {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else {
          return DispatchQueue.main.async { NSSound.beep() }
        }
        _ = try? self.appleEvent("com.spotify.client", "spfy", id).sendEvent(options: [.noReply], timeout: 2)
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { self.refreshNowPlaying() }
    }
  }

  private static func tellOverlay(_ words: String) {
    DistributedNotificationCenter.default().postNotificationName(
      .init("local.terminalhud.thud.overlay"), object: words, userInfo: nil, deliverImmediately: true)
  }

  /// THUD's answer about one song, once it is connected to Spotify (its SpotifyAccount writes the file).
  struct SpotifyLike: Decodable, Equatable {
    var connected: Bool, track: String?, liked: Bool?
    static func read(playing: String?) -> SpotifyLike? {
      let file = NSHomeDirectory() + "/.cache/agent-toast/spotify-like.json"
      guard let data = FileManager.default.contents(atPath: file),
        var like = try? JSONDecoder().decode(SpotifyLike.self, from: data), like.connected
      else { return nil }
      if like.track != playing { like.liked = nil }  // An answer about another song.
      return like
    }
  }
  enum LikeDoes: Equatable { case toggle, tell(String), nothing }
  private(set) var spotifyLike: SpotifyLike?
  /// Says what Enter will do. Connected, it sets the state for that very song and never toggles.
  static func likeRow(_ like: SpotifyLike?, song: String?) -> (name: String, does: LikeDoes) {
    guard let like else { return ("Spotify Like / Unlike Current Song", .toggle) }
    guard let liked = like.liked, let track = like.track else { return ("Spotify Like (state unknown)", .nothing) }
    let title = song.map { ": \($0)" } ?? ""
    return liked
      ? ("♥ Liked. Remove from Liked Songs\(title)", .tell("remove \(track)"))
      : ("♡ Not liked. Add to Liked Songs\(title)", .tell("save \(track)"))
  }

  private var lastSpotifyLike = -Double.infinity

  private func toggleSpotifyLike() {
    guard on(.spotify), let app = NSRunningApplication.runningApplications(
      withBundleIdentifier: "com.spotify.client").first else { return NSSound.beep() }
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastSpotifyLike > 0.75 else { return }
    guard Self.postSpotifyLike(bundleID: app.bundleIdentifier, pid: app.processIdentifier,
      post: { event, pid in event.postToPid(pid) }) else { return NSSound.beep() }
    lastSpotifyLike = now
  }

  // Spotify's Option-Shift-B toggles the current song. Never broadcast it to
  // the foreground app or retry a toggle when delivery is uncertain.
  static func postSpotifyLike(bundleID: String?, pid: pid_t, post: (CGEvent, pid_t) -> Void) -> Bool {
    guard bundleID == "com.spotify.client", pid > 0,
      let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_B), keyDown: true),
      let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_B), keyDown: false)
    else { return false }
    for event in [down, up] {
      event.flags = [.maskAlternate, .maskShift]
      post(event, pid)
    }
    return true
  }

  /// Hardware media key: controls whichever app owns Now Playing. Needs Accessibility.
  private func mediaKey(_ key: Int32) {
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
    for down in [true, false] {
      let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
      let data1 = Int((key << 16) | ((down ? 0xa : 0xb) << 8))
      NSEvent.otherEvent(
        with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    }
  }

  private func toggleHiddenFiles() {
    let domain = "com.apple.finder" as CFString
    let key = "AppleShowAllFiles" as CFString
    let now = CFPreferencesCopyAppValue(key, domain) as? Bool ?? false
    CFPreferencesSetAppValue(key, (!now) as CFBoolean, domain)
    CFPreferencesAppSynchronize(domain)
    if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
      finder.terminate()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), configuration: .init())
      }
    }
  }

  /// Keeps Finder, terminals and THUD so running agents survive.
  private func quitAll() {
    let keep: Set<String> = ["com.apple.finder", "com.mitchellh.ghostty", "local.terminalhud.thud", Bundle.main.bundleIdentifier ?? ""]
    let apps = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && !keep.contains($0.bundleIdentifier ?? "")
    }
    guard !apps.isEmpty, confirm("Quit \(apps.count) apps? Finder and Ghostty stay open.") else { return }
    apps.forEach { $0.terminate() }
  }

  // MARK: Caffeinate (lid open only)

  private var assertion: IOPMAssertionID = 0
  private var caffeineTimer: Timer?
  private(set) var caffeinatedUntil: Date?

  func caffeinate(minutes: Int?) {
    stopCaffeinate(notify: false)
    var id: IOPMAssertionID = 0
    guard IOPMAssertionCreateWithName(
      kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
      "Foray caffeinate" as CFString, &id) == kIOReturnSuccess
    else { return NSSound.beep() }
    assertion = id
    caffeinatedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) } ?? .distantFuture
    if let minutes {
      caffeineTimer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
        self?.stopCaffeinate()
      }
    }
    changed?()
  }

  func stopCaffeinate(notify: Bool = true) {
    caffeineTimer?.invalidate()
    caffeineTimer = nil
    if assertion != 0 { IOPMAssertionRelease(assertion) }
    assertion = 0
    let was = caffeinatedUntil != nil
    caffeinatedUntil = nil
    if notify && was { changed?() }
  }

  // MARK: Keep Display On
  // Caffeinate only blocks system sleep, so the screensaver still starts. This one blocks idle display
  // sleep, which holds the screensaver off too. It stays on until stopped, across Foray restarts.

  private static let keepDisplayKey = "keepDisplayOn"
  private var displayAssertion: IOPMAssertionID = 0
  var displayKeptOn: Bool { displayAssertion != 0 }

  func keepDisplayOn(_ on: Bool) {
    if on, !displayKeptOn {
      var id: IOPMAssertionID = 0
      guard IOPMAssertionCreateWithName(
        kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Foray keep display on" as CFString, &id) == kIOReturnSuccess
      else { return NSSound.beep() }
      displayAssertion = id
    } else if !on, displayKeptOn {
      IOPMAssertionRelease(displayAssertion)
      displayAssertion = 0
    }
    UserDefaults.standard.set(on, forKey: Self.keepDisplayKey)
    changed?()
  }

  /// At launch of the live app (not the CLI checks).
  func restoreKeepDisplayOn() {
    if on(.caffeinate), UserDefaults.standard.bool(forKey: Self.keepDisplayKey) { keepDisplayOn(true) }
  }

  // MARK: Now Playing (Spotify only; read when the palette opens)

  private(set) var nowPlaying: String?
  func refreshNowPlaying() {
    guard on(.spotify) else { return }
    DispatchQueue.global(qos: .utility).async {
      if let s = SpotifySearch.ask(["do": "state"]), s["soloist"] as? Bool == true, let name = s["name"] as? String {
        let row = "\(name) — \(s["artist"] as? String ?? "")" + (s["playing"] as? Bool == true ? "" : " (paused)")
        return self.show(row, SpotifyLike.read(playing: s["uri"] as? String))
      }
      guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else {
        return self.show(nil, nil)
      }
      let track = AE.prop("pTrk", of: AE.app)
      let state = AE.get("com.spotify.client", AE.prop("pPlS", of: AE.app))?.enumCodeValue
      let name = AE.get("com.spotify.client", AE.prop("pnam", of: track))?.stringValue
      let artist = AE.get("com.spotify.client", AE.prop("pArt", of: track))?.stringValue
      let playing = state == AE.code("kPSP")
      let playingNow = AE.get("com.spotify.client", AE.prop("spur", of: track))?.stringValue
      let like = SpotifyLike.read(playing: playingNow)
      let next = name.map { playing ? "\($0) — \(artist ?? "")" : "\($0) — \(artist ?? "") (paused)" }
      self.show(next, like)
    }
  }
  private func show(_ song: String?, _ like: SpotifyLike?) {
    DispatchQueue.main.async {
      guard song != self.nowPlaying || like != self.spotifyLike else { return }
      self.nowPlaying = song
      self.spotifyLike = like
      self.changed?()
    }
  }
}

/// Night Shift via the private CoreBrightness client (no public API).
enum NightShift {
  /// nil when the private client is unavailable.
  static func enabled() -> Bool? {
    guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
      let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type
    else { return nil }
    let client = cls.init()
    typealias Get = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
    let sel = NSSelectorFromString("getBlueLightStatus:")
    guard client.responds(to: sel) else { return nil }
    var status = [UInt8](repeating: 0, count: 64)
    _ = unsafeBitCast(client.method(for: sel), to: Get.self)(client, sel, &status)
    return status[1] != 0
  }
  static func toggle() {
    guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
      let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type
    else {
      OpenHere.open(
        URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!, on: pointerScreen())
      return
    }
    let client = cls.init()
    typealias Get = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
    typealias Set = @convention(c) (AnyObject, Selector, Bool) -> Bool
    let getSel = NSSelectorFromString("getBlueLightStatus:")
    let setSel = NSSelectorFromString("setEnabled:")
    guard client.responds(to: getSel), client.responds(to: setSel) else { return }
    var status = [UInt8](repeating: 0, count: 64)  // {active, enabled, sunSchedulePermitted, mode, …}
    _ = unsafeBitCast(client.method(for: getSel), to: Get.self)(client, getSel, &status)
    _ = unsafeBitCast(client.method(for: setSel), to: Set.self)(client, setSel, status[1] == 0)
  }
}
