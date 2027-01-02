import AppKit
import Catalog
import CoreAudio

/// Sound, brightness, keyboard light, True Tone, Wi-Fi and Bluetooth. Reading and changing them happens on a queue of its
/// own: a display or a wireless speaker can be slow to answer. What they are set to is read when the launcher opens and
/// after each change, never for a letter typed. macOS has no public way to set brightness, keyboard light, True Tone or
/// Bluetooth; those go through its own frameworks, each looked up by name, and say so in the log when one is missing.
final class Controls {
  static let shared = Controls()
  /// The rows changed: a speaker came or went.
  var changed: (() -> Void)?
  /// Only what a row says at its end changed.
  var levelsChanged: (() -> Void)?
  private let queue = DispatchQueue(label: "local.foray.controls", qos: .userInitiated)

  struct Sound: Equatable { let id: AudioObjectID, uid, name: String }
  struct State: Equatable {
    /// What a row says at its end, by command.
    var levels = [String: String]()
    var outputs = [Sound](), inputs = [Sound]()
  }
  private(set) var state = State()
  /// Made-up levels, for pictures.
  func pretend(_ levels: [String: String]) { state.levels = levels }

  static let commands: [(id: String, name: String, words: [String])] = [
    ("volumeup", "Volume Up", ["volume", "louder", "raise volume", "increase volume"]), ("volumedown", "Volume Down", ["volume", "quieter", "softer", "lower volume", "decrease volume"]),
    ("mute", "Mute / Unmute Sound", ["mute", "unmute", "silence"]),
    ("micmute", "Mute / Unmute Microphone", ["mute microphone", "mic", "mute mic", "unmute mic"]),
    ("brightnessup", "Brightness Up", ["brightness", "brighter", "brighten", "increase brightness", "raise brightness"]), ("brightnessdown", "Brightness Down", ["brightness", "dimmer", "darker", "darken", "dim screen", "lower brightness", "decrease brightness"]),
    ("autobrightness", "Toggle Automatic Brightness", ["auto brightness", "automatic brightness"]),
    ("keyslightup", "Keyboard Brightness Up", ["keyboard light", "backlight"]), ("keyslightdown", "Keyboard Brightness Down", ["keyboard light", "backlight"]),
    ("truetone", "Toggle True Tone", ["true tone"]),
    ("wifi", "Turn Wi-Fi On or Off", ["wifi on", "wifi off", "toggle wifi", "turn on wifi", "turn off wifi"]),
    ("bluetooth", "Turn Bluetooth On or Off", ["bluetooth on", "bluetooth off", "toggle bluetooth", "turn on bluetooth", "turn off bluetooth"]),
  ]
  /// Return can be pressed again and again on these, so the launcher stays open.
  static func steps(_ target: String) -> Bool {
    ["volumeup", "volumedown", "brightnessup", "brightnessdown", "keyslightup", "keyslightdown"].contains(target.dropFirst(actionTargetPrefix.count))
  }
  static func owns(_ id: String) -> Bool {
    commands.contains { $0.id == id || id == $0.id + ":on" || id == $0.id + ":off" } || ["volume:", "brightness:", "keyslight:", "output:", "input:"].contains { id.hasPrefix($0) }
  }

  var rows: [Command] {
    var out = Self.commands.map { Command($0.name, actionTargetPrefix + $0.id, aliases: Korean.add(Korean.action($0.id), to: $0.words)) }
    // With only one there is nothing to choose
    for (list, what, id, words) in [(state.outputs, "Sound Output", "output", ["output", "speaker", "switch speaker", "change speaker"]), (state.inputs, "Microphone", "input", ["input", "microphone", "switch microphone", "change microphone"])] where list.count > 1 {
      out += list.map { Command("\(what): \($0.name)", actionTargetPrefix + id + ":" + $0.uid, aliases: Korean.add(Korean.action(id), to: words)) }
    }
    return out
  }
  func level(_ target: String) -> String? { state.levels[String(target.dropFirst(actionTargetPrefix.count))] }

  // MARK: Doing it

  struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
  }

  func run(_ id: String) {
    let display = Self.display(CGDirectDisplayID(pointerScreen()?.launcherDisplay ?? 0))
    let name = ["output:", "input:"].contains { id.hasPrefix($0) } ? String(id.prefix { $0 != ":" }) : id  // no device names in the log
    queue.async {
      do { Record.note("control \(name): " + (try Self.change(id, display))) } catch {
        Record.note("control \(name) failed: \(error)")
        DispatchQueue.main.async { NSSound.beep() }
      }
      self.publish(Self.read(display))
    }
  }
  func refresh() {
    let display = Self.display(CGDirectDisplayID(pointerScreen()?.launcherDisplay ?? 0))
    queue.async { self.publish(Self.read(display)) }
  }
  private func publish(_ next: State) {
    DispatchQueue.main.async {
      guard next != self.state else { return }
      let list = next.outputs != self.state.outputs || next.inputs != self.state.inputs
      self.state = next
      if list { self.changed?() }
      self.levelsChanged?()
    }
  }
  /// What changed, in words for the log.
  static func change(_ id: String, _ display: CGDirectDisplayID?) throws -> String {
    /// One press of the Mac's own keys is a sixteenth.
    func step(_ now: Float, _ up: Bool) -> Float { min(1, max(0, ((now * 16).rounded() + (up ? 1 : -1)) / 16)) }
    func said(_ a: Float, _ b: Float) -> String { "\(percent(a)) to \(percent(b))" }
    /// "volume:40" is 40%, "volume:+10" ten more than now.
    func number(_ now: Float) throws -> Float {
      let s = id.drop { $0 != ":" }.dropFirst()
      guard let n = Float(s), n.isFinite else { throw Problem("no such level") }
      return min(1, max(0, n / 100 + (s.hasPrefix("+") || s.hasPrefix("-") ? now : 0)))
    }
    /// "wifi:off" is off, whatever it was; "wifi" the other way from now.
    let parts = id.split(separator: ":", maxSplits: 1), wanted = parts.count == 2 ? ["on": true, "off": false][parts[1]] : nil
    let id = wanted == nil ? id : String(parts[0])
    switch id {
    case "volumeup", "volumedown", _ where id.hasPrefix("volume:"):
      let device = try Audio.current(.output), now = try Audio.volume(device, .output)
      let next = id.hasPrefix("volume:") ? try number(now) : step(now, id == "volumeup")
      try Audio.set(volume: next, device, .output)
      if next > 0, id != "volumedown", (try? Audio.muted(device, .output)) == true { try Audio.set(muted: false, device, .output) }
      return said(now, next)
    case "mute":
      let device = try Audio.current(.output), next = try wanted ?? !Audio.muted(device, .output)
      try Audio.set(muted: next, device, .output)
      return next ? "muted" : "sound on"
    case "micmute":
      let device = try Audio.current(.input), next = try wanted ?? !Audio.muted(device, .input)
      try Audio.set(muted: next, device, .input)
      return next ? "muted" : "microphone on"
    case _ where id.hasPrefix("output:"), _ where id.hasPrefix("input:"):
      let side: Audio.Side = id.hasPrefix("output:") ? .output : .input, uid = String(id.drop { $0 != ":" }.dropFirst())
      guard let device = Audio.devices(side).first(where: { $0.uid == uid }) else { throw Problem("that device is gone") }
      try Audio.choose(device.id, side)
      return "device \(device.id)"
    case "brightnessup", "brightnessdown", _ where id.hasPrefix("brightness:"):
      let now = try Light.brightness(display), next = id.hasPrefix("brightness:") ? try number(now) : step(now, id == "brightnessup")
      try Light.set(brightness: next, display)
      return said(now, next)
    case "autobrightness":
      let next = try wanted ?? !Light.automatic(display)
      try Light.set(automatic: next, display)
      return next ? "on" : "off"
    case "keyslightup", "keyslightdown", _ where id.hasPrefix("keyslight:"):
      let keys = try Light.Keys(), now = keys.level, next = id.hasPrefix("keyslight:") ? try number(now) : step(now, id == "keyslightup")
      try keys.set(next)
      return said(now, next)
    case "truetone":
      let next = try wanted ?? !Light.trueTone()
      try Light.set(trueTone: next)
      return next ? "on" : "off"
    case "wifi": return try Wireless.switchWiFi(wanted) ? "on" : "off"
    case "bluetooth": return try Wireless.switchBluetooth(wanted) ? "on" : "off"
    default: throw Problem("no such control")
    }
  }
  static func percent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }

  static func read(_ display: CGDirectDisplayID?) -> State {
    var s = State()
    func onOff(_ v: Bool?) -> String? { v.map { $0 ? "On" : "Off" } }
    if let out = try? Audio.current(.output) {
      let muted = try? Audio.muted(out, .output), level = (try? Audio.volume(out, .output)).map(percent)
      let shown = muted == true ? "Muted" : level
      for id in ["volumeup", "volumedown", "volume"] { s.levels[id] = shown }
      s.levels["mute"] = muted.map { $0 ? "Muted" : "Sound on" }
      if let uid = Audio.uid(out) { s.levels["output:" + uid] = "In use" }
    }
    if let mic = try? Audio.current(.input) {
      s.levels["micmute"] = (try? Audio.muted(mic, .input)).map { $0 ? "Muted" : "Microphone on" }
      if let uid = Audio.uid(mic) { s.levels["input:" + uid] = "In use" }
    }
    let light = (try? Light.brightness(display)).map(percent)
    for id in ["brightnessup", "brightnessdown"] { s.levels[id] = light }
    s.levels["autobrightness"] = onOff(try? Light.automatic(display))
    let keys = (try? Light.Keys()).map { percent($0.level) }
    for id in ["keyslightup", "keyslightdown"] { s.levels[id] = keys }
    s.levels["truetone"] = onOff(try? Light.trueTone())
    (s.outputs, s.inputs) = (Audio.devices(.output), Audio.devices(.input))
    return s
  }

  /// The display under the pointer if macOS can dim it, else the Mac's own, else any that it can.
  static func display(_ pointed: CGDirectDisplayID) -> CGDirectDisplayID? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &n)
    let all = ids.prefix(Int(n))
    return ([pointed] + all.filter { CGDisplayIsBuiltin($0) != 0 } + all).first { $0 != 0 && Light.canChange($0) }
  }
}

// MARK: Sound

enum Audio {
  enum Side { case output, input
    var scope: AudioObjectPropertyScope { self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput }
    var chosen: AudioObjectPropertySelector { self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice }
  }
  private static let system = AudioObjectID(kAudioObjectSystemObject)
  /// The volume the Mac's keys change, whatever channels the device has (kAudioHardwareServiceDeviceProperty_VirtualMainVolume).
  private static let main = AudioObjectPropertySelector(0x766d_7663)
  private static func at(_ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    .init(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  private static func get<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ empty: T, _ name: String) throws -> T {
    var a = a, value = empty, size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectHasProperty(id, &a) else { throw Controls.Problem("this device has no \(name)") }
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) }
    guard status == noErr else { throw Controls.Problem("reading \(name): error \(status)") }
    return value
  }
  private static func put<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ value: T, _ name: String) throws {
    var a = a, value = value, can = DarwinBoolean(false)
    guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &can) == noErr, can.boolValue else { throw Controls.Problem("this device doesn't let its \(name) be changed") }
    let status = withUnsafePointer(to: &value) { AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0) }
    guard status == noErr else { throw Controls.Problem("changing \(name): error \(status)") }
  }
  static func current(_ side: Side) throws -> AudioObjectID {
    let id = try get(system, at(side.chosen), AudioObjectID(0), "default device")
    guard id != 0 else { throw Controls.Problem(side == .output ? "no sound output" : "no microphone") }
    return id
  }
  static func choose(_ id: AudioObjectID, _ side: Side) throws { try put(system, at(side.chosen), id, "default device") }
  static func volume(_ id: AudioObjectID, _ side: Side) throws -> Float { try get(id, at(main, side.scope), Float(0), "volume") }
  static func set(volume: Float, _ id: AudioObjectID, _ side: Side) throws { try put(id, at(main, side.scope), volume, "volume") }
  static func muted(_ id: AudioObjectID, _ side: Side) throws -> Bool { try get(id, at(kAudioDevicePropertyMute, side.scope), UInt32(0), "mute") != 0 }
  static func set(muted: Bool, _ id: AudioObjectID, _ side: Side) throws { try put(id, at(kAudioDevicePropertyMute, side.scope), UInt32(muted ? 1 : 0), "mute") }
  private static func text(_ id: AudioObjectID, _ what: AudioObjectPropertySelector) -> String? {
    var a = at(what), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), value: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
  }
  static func uid(_ id: AudioObjectID) -> String? { text(id, kAudioDevicePropertyDeviceUID) }
  static func devices(_ side: Side) -> [Controls.Sound] {
    var a = at(kAudioHardwarePropertyDevices), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
      // Only those macOS would offer itself: with channels on this side, and not an app's private device
      var streams = at(kAudioDevicePropertyStreams, side.scope), n: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &n) == noErr, n > 0,
        (try? get(id, at(kAudioDevicePropertyDeviceCanBeDefaultDevice, side.scope), UInt32(0), "")) == 1,
        let uid = uid(id), let name = text(id, kAudioObjectPropertyName)
      else { return nil }
      return .init(id: id, uid: uid, name: name)
    }
  }
}

// MARK: Light

enum Light {
  private static let services = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
  private static let core = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
  private static func call<F>(_ name: String, _ type: F.Type) throws -> F {
    guard let services, let f = dlsym(services, name) else { throw Controls.Problem("this macOS has no \(name)") }
    return unsafeBitCast(f, to: type)
  }
  private static func check(_ status: Int32, _ what: String) throws {
    guard status == 0 else { throw Controls.Problem("\(what): error \(status)") }
  }
  private static func some(_ display: CGDirectDisplayID?) throws -> CGDirectDisplayID {
    guard let display else { throw Controls.Problem("macOS can't change the brightness of any connected display") }
    return display
  }
  static func canChange(_ id: CGDirectDisplayID) -> Bool { ((try? call("DisplayServicesCanChangeBrightness", (@convention(c) (UInt32) -> Bool).self))?(id)) ?? false }
  static func brightness(_ id: CGDirectDisplayID?) throws -> Float {
    var v: Float = 0
    try check(try call("DisplayServicesGetBrightness", (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self)(some(id), &v), "reading brightness")
    return v
  }
  static func set(brightness: Float, _ id: CGDirectDisplayID?) throws {
    try check(try call("DisplayServicesSetBrightness", (@convention(c) (UInt32, Float) -> Int32).self)(some(id), brightness), "changing brightness")
  }
  static func automatic(_ id: CGDirectDisplayID?) throws -> Bool {
    let id = try some(id)
    guard try call("DisplayServicesHasAmbientLightCompensation", (@convention(c) (UInt32) -> Bool).self)(id) else { throw Controls.Problem("this display has no automatic brightness") }
    var v = DarwinBoolean(false)
    try check(try call("DisplayServicesAmbientLightCompensationEnabled", (@convention(c) (UInt32, UnsafeMutablePointer<DarwinBoolean>) -> Int32).self)(id, &v), "reading automatic brightness")
    return v.boolValue
  }
  static func set(automatic: Bool, _ id: CGDirectDisplayID?) throws {
    try check(try call("DisplayServicesEnableAmbientLightCompensation", (@convention(c) (UInt32, Bool) -> Int32).self)(some(id), automatic), "changing automatic brightness")
  }

  /// An object of one of CoreBrightness's classes, with the methods it must have.
  private static func client(_ name: String, _ needs: [String]) throws -> NSObject {
    guard core != nil, let made = (NSClassFromString(name) as? NSObject.Type)?.init() else { throw Controls.Problem("this macOS has no \(name)") }
    for n in needs where !made.responds(to: NSSelectorFromString(n)) { throw Controls.Problem("\(name) has no \(n)") }
    return made
  }
  private static func method<F>(_ o: NSObject, _ name: String, _ type: F.Type) -> F { unsafeBitCast(o.method(for: NSSelectorFromString(name)), to: type) }

  struct Keys {
    private let client: NSObject, id: UInt64
    init() throws {
      client = try Light.client("KeyboardBrightnessClient", ["copyKeyboardBacklightIDs", "brightnessForKeyboard:", "setBrightness:forKeyboard:"])
      let ids = client.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber]
      guard let first = ids?.first else { throw Controls.Problem("no keyboard with a light") }
      id = first.uint64Value
    }
    var level: Float { Light.method(client, "brightnessForKeyboard:", (@convention(c) (AnyObject, Selector, UInt64) -> Float).self)(client, NSSelectorFromString("brightnessForKeyboard:"), id) }
    func set(_ v: Float) throws {
      let name = "setBrightness:forKeyboard:"
      guard Light.method(client, name, (@convention(c) (AnyObject, Selector, Float, UInt64) -> Bool).self)(client, NSSelectorFromString(name), v, id) else { throw Controls.Problem("the keyboard refused") }
    }
  }
  private static func tone() throws -> NSObject {
    let c = try client("CBTrueToneClient", ["supported", "available", "enabled", "setEnabled:"])
    func yes(_ n: String) -> Bool { method(c, n, (@convention(c) (AnyObject, Selector) -> Bool).self)(c, NSSelectorFromString(n)) }
    guard yes("supported"), yes("available") else { throw Controls.Problem("no display with True Tone") }
    return c
  }
  static func trueTone() throws -> Bool { let c = try tone(); return method(c, "enabled", (@convention(c) (AnyObject, Selector) -> Bool).self)(c, NSSelectorFromString("enabled")) }
  static func set(trueTone on: Bool) throws {
    let c = try tone()
    guard method(c, "setEnabled:", (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)(c, NSSelectorFromString("setEnabled:"), on) else { throw Controls.Problem("macOS refused") }
  }
}

// MARK: Wireless. The frameworks are loaded at the first use only: most people never do.

enum Wireless {
  private static func wifi() throws -> NSObject {
    guard dlopen("/System/Library/Frameworks/CoreWLAN.framework/CoreWLAN", RTLD_LAZY) != nil,
      let client = (NSClassFromString("CWWiFiClient") as AnyObject?)?.perform(NSSelectorFromString("sharedWiFiClient"))?.takeUnretainedValue() as? NSObject,
      let found = client.perform(NSSelectorFromString("interface"))?.takeUnretainedValue() as? NSObject
    else { throw Controls.Problem("this Mac has no Wi-Fi") }
    return found
  }
  static func wifiOn() throws -> Bool {
    let w = try wifi(), s = NSSelectorFromString("powerOn")
    return unsafeBitCast(w.method(for: s), to: (@convention(c) (AnyObject, Selector) -> Bool).self)(w, s)
  }
  static func set(wifi on: Bool) throws {
    let w = try wifi(), s = NSSelectorFromString("setPower:error:")
    var why: NSError?
    typealias Set = @convention(c) (AnyObject, Selector, Bool, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    guard unsafeBitCast(w.method(for: s), to: Set.self)(w, s, on, &why) else { throw Controls.Problem("Wi-Fi: " + (why.map { "\($0.domain) \($0.code)" } ?? "refused")) }
  }
  static func switchWiFi(_ wanted: Bool?) throws -> Bool { let on = try wanted ?? !wifiOn(); try set(wifi: on); return on }

  /// The first use makes macOS ask whether Foray may use Bluetooth.
  static func switchBluetooth(_ wanted: Bool?) throws -> Bool {
    guard Home.bundle.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else { throw Controls.Problem("Bluetooth needs the built app") }  // macOS ends a program without it
    guard let lib = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY),
      let get = dlsym(lib, "IOBluetoothPreferenceGetControllerPowerState"), let set = dlsym(lib, "IOBluetoothPreferenceSetControllerPowerState")
    else { throw Controls.Problem("this macOS has no Bluetooth switch") }
    let read = unsafeBitCast(get, to: (@convention(c) () -> Int32).self), on = wanted ?? (read() == 0)
    unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)(on ? 1 : 0)
    // It switches a moment later, and says nothing when it may not
    for _ in 0..<20 where (read() != 0) != on { usleep(100_000) }
    guard (read() != 0) == on else { throw Controls.Problem("Bluetooth stayed as it was. Is Foray allowed in Privacy & Security, Bluetooth?") }
    return on
  }
}

/// `Foray --controls test`: each control moves a little and back, and is read each time. Wi-Fi and Bluetooth are only read:
/// switching them off would cut off whoever is asking.
enum ControlsCheck {
  static func run(_ display: CGDirectDisplayID?) {
    func check(_ name: String, _ work: () throws -> Bool) {
      do { print(name, try work() ? "works" : "DID NOT CHANGE") } catch { print(name, "not here:", error) }
    }
    func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.03 }
    func move(_ name: String, _ get: () throws -> Float, _ set: (Float) throws -> Void) {
      check(name) {
        let was = try get(), to = was > 0.5 ? was - 0.0625 : was + 0.0625
        defer { try? set(was) }
        try set(to)
        usleep(400_000)
        return near(try get(), to)
      }
    }
    func flip(_ name: String, _ get: () throws -> Bool, _ set: (Bool) throws -> Void) {
      check(name) {
        let was = try get()
        defer { try? set(was) }
        try set(!was)
        usleep(400_000)
        return try get() != was
      }
    }
    for (side, name) in [(Audio.Side.output, "volume"), (.input, "microphone")] {
      guard let d = try? Audio.current(side) else { print(name, "not here"); continue }
      if side == .output { move(name, { try Audio.volume(d, side) }, { try Audio.set(volume: $0, d, side) }) }
      flip(name + " mute", { try Audio.muted(d, side) }, { try Audio.set(muted: $0, d, side) })
    }
    flip("automatic brightness", { try Light.automatic(display) }, { try Light.set(automatic: $0, display) })
    move("brightness", { try Light.brightness(display) }, { try Light.set(brightness: $0, display) })
    move("keyboard light", { try Light.Keys().level }, { try Light.Keys().set($0) })
    flip("true tone", { try Light.trueTone() }, { try Light.set(trueTone: $0) })
    check("wi-fi, read only") { _ = try Wireless.wifiOn(); return true }
    print("sound outputs:", Audio.devices(.output).count, "microphones:", Audio.devices(.input).count)
  }
}
