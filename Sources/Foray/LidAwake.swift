import AppKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

// "Stay awake with lid closed": sudo -n pmset -a disablesleep 1 (allowed by a one-line
// /etc/sudoers.d/foray-pmset rule the user installs), plus safety: display off when the lid closes,
// auto-off below a battery floor or after a time limit, and reset at next launch
// if Foray quit while it was on. Polls every 15 s only while on.
final class LidAwake {
  static let shared = LidAwake()
  private(set) var until: Date?
  var minBattery = 20
  var changed: (() -> Void)?
  private var timer: Timer?
  private var displayOffForThisClose = false
  /// Keeps App Nap from stretching the 15 s safety timer to minutes while on.
  private var activity: NSObjectProtocol?
  private let marker = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Foray/lid-awake-on")

  var isOn: Bool { until != nil }

  @discardableResult private func pmset(_ on: Bool) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
    p.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"]
    p.standardError = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
  }

  /// Left just before Foray restarts for an update.
  private var resume: URL { marker.deletingLastPathComponent().appendingPathComponent("lid-awake-resume") }

  /// An update is about to restart Foray, which goes on where this one stopped.
  private(set) var handedOver = false
  func handOver() {
    guard isOn else { return }
    handedOver = FileManager.default.createFile(atPath: resume.path, contents: nil)
  }

  /// Turns the setting off if Foray goes away without doing so: a crash must not leave a Mac awake in a bag.
  /// After an update the new Foray has two minutes to take over.
  private var guardian: Process?
  /// By bundle ID: another Mac app is also called Foray.
  static let runningCheck = "[ -n \"$(/usr/bin/lsappinfo find bundleid=\(Updater.bundleID))\" ]"
  static let guardScript = """
    while kill -0 "$1" 2>/dev/null; do sleep 5; done
    if [ -e "$3" ]; then sleep 120; [ -e "$3" ] || exit 0; rm -f "$3"; fi
    [ -e "$2" ] || exit 0
    # Another Foray is running and has it in hand
    if \(runningCheck); then exit 0; fi
    ${4:-/usr/bin/sudo} -n /usr/bin/pmset -a disablesleep 0 && rm -f "$2"
    """
  private func watchOver() {
    guard guardian?.isRunning != true else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", Self.guardScript, "foray-lid", String(ProcessInfo.processInfo.processIdentifier), marker.path, resume.path]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    if (try? p.run()) != nil { guardian = p }
  }

  /// Until when an update should carry on, from the marker's text: nil if that is over.
  static func resumed(_ text: String, asked: Date?, now: Date = Date()) -> Date? {
    guard let asked, (-5...120).contains(now.timeIntervalSince(asked)) else { return nil }
    guard let end = Double(text) else { return .distantFuture }
    return end > now.timeIntervalSince1970 ? Date(timeIntervalSince1970: end) : nil
  }

  /// At launch: go on after an update, else undo a setting left on by an earlier Foray run.
  func recover() {
    let asked = (try? FileManager.default.attributesOfItem(atPath: resume.path))?[.modificationDate] as? Date
    try? FileManager.default.removeItem(at: resume)
    guard FileManager.default.fileExists(atPath: marker.path) else { return }
    let text = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
    if let end = Self.resumed(text, asked: asked) {
      start(minutes: end == .distantFuture ? nil : max(1, Int((end.timeIntervalSinceNow / 60).rounded(.up))), quietly: true)
      if isOn { return }
    }
    // Keep the marker if this fails (rule removed), so the next launch retries.
    if pmset(false) { try? FileManager.default.removeItem(at: marker) }
  }

  /// Whether the administrator's rule is there, without using it.
  static func allowed() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
    p.arguments = ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"]
    p.standardError = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
  }

  private var tooLow: String? {
    guard let level = Self.batteryPercent(), !Self.onAC(), level < minBattery else { return nil }
    return "Battery is at \(level)%, below the \(minBattery)% floor. Plug in first."
  }

  /// For a request from another program: shows nothing, and waits for pmset away from the main thread. Says what went
  /// wrong, or nil, on the main thread. What is on already only gets the new end.
  func set(_ on: Bool, minutes: Int?, done: @escaping (String?) -> Void) {
    if on, let tooLow { return done(tooLow) }
    if !on, !isOn { return done(nil) }
    Self.waiting.async {
      let ok = self.pmset(on)
      DispatchQueue.main.async {
        if on, ok { self.begin(minutes: minutes) }
        if !on { self.end(ok) }
        done(ok ? nil : on ? "Lid-closed mode needs a one-time setup first. Foray Settings, Permissions, has the command to copy." : "Foray could not turn lid-closed awake off. Run: sudo pmset -a disablesleep 0")
      }
    }
  }
  private static let waiting = DispatchQueue(label: "local.foray.lid", qos: .userInitiated)

  func start(minutes: Int?, quietly: Bool = false) {
    if let tooLow { return quietly ? () : notice(tooLow) }
    guard pmset(true) else { return quietly ? () : explainSetup() }
    begin(minutes: minutes)
  }
  private func begin(minutes: Int?) {
    if activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Lid-closed awake safety timer")
    }
    try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    let end = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
    until = end ?? .distantFuture
    try? Data((end.map { String($0.timeIntervalSince1970) } ?? "").utf8).write(to: marker)
    watchOver()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
    changed?()
  }

  func stop() {
    let off = pmset(false)
    end(off)
    if !off { notice("Could not turn lid-closed awake off. Run: sudo pmset -a disablesleep 0") }
  }
  private func end(_ off: Bool) {
    timer?.invalidate()
    timer = nil
    if let activity { ProcessInfo.processInfo.endActivity(activity) }
    activity = nil
    // Turning disablesleep off under a closed lid does not put the Mac to sleep
    // by itself (reported on HN 2026); do it explicitly.
    if Self.lidClosed() {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
      p.arguments = ["sleepnow"]
      try? p.run()
    }
    if off { try? FileManager.default.removeItem(at: marker) }
    until = nil
    changed?()
  }

  private func notice(_ text: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = text
    alert.runModal()
  }

  private func tick() {
    if let until, until != .distantFuture, until < Date() { return stop() }
    if let level = Self.batteryPercent(), !Self.onAC(), level < minBattery { return stop() }
    // Keep the display dark under a closed lid; once per close.
    if Self.lidClosed() {
      if !displayOffForThisClose {
        displayOffForThisClose = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        try? p.run()
      }
    } else {
      displayOffForThisClose = false
    }
  }

  static func lidClosed() -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { IOObjectRelease(root) }
    let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
    return (value?.takeRetainedValue() as? Bool) ?? false
  }

  static func batteryPercent() -> Int? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in list {
      if let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
        let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
      {
        return now * 100 / max
      }
    }
    return nil
  }

  static func onAC() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return true }
    return (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSACPowerValue
  }

  private func explainSetup() {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Lid-closed mode needs a one-time setup"
    alert.informativeText =
      "Add a sudoers rule that allows only `pmset -a disablesleep 1` and `0` without a password. Foray Settings → Permissions has the command to copy."
    alert.runModal()
  }
}
