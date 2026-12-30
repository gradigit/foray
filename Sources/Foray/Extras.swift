import AppKit
import Catalog
import UserNotifications

// Currency, emoji search and timers.
let copyTargetPrefix = "foray-copy:"
let themeTargetPrefix = "foray-theme:"
let timerTargetPrefix = "foray-timer:"

// MARK: Currency (math and units are in Calculator.swift)

enum Currency {
  private static func format(_ v: Double) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.maximumFractionDigits = abs(v) < 1 ? 8 : 4
    return f.string(from: NSNumber(value: v)) ?? String(v)
  }

  private static func conversion(_ text: String) -> (Double, String, String)? {
    let parts = text.lowercased().replacingOccurrences(of: ",", with: "").split(separator: " ").map(String.init)
    var words = parts
    if words.count == 3, let split = words.first?.firstIndex(where: { !$0.isNumber && $0 != "." && $0 != "-" }) {
      words = [String(words[0][..<split]), String(words[0][split...])] + words.dropFirst()
    }
    guard words.count == 4, ["in", "to"].contains(words[2]), let value = Double(words[0]) else { return nil }
    return (value, words[1], words[3])
  }

  // Currency: ECB reference rates via frankfurter.app, fetched only when a
  // currency conversion is typed, cached for 12 hours.
  private static var rates: [String: Double] = [:]
  private static var fetched = Date.distantPast
  private static var fetching = false
  static var ratesChanged: (() -> Void)?

  static func convert(_ text: String) -> String? {
    guard let (value, from, to) = conversion(text), from.count == 3, to.count == 3,
      from.allSatisfy(\.isLetter), to.allSatisfy(\.isLetter)
    else { return nil }
    let f = from.uppercased(), t = to.uppercased()
    if Date().timeIntervalSince(fetched) > 43_200 || rates.isEmpty { fetch() }
    guard let rf = f == "EUR" ? 1 : rates[f], let rt = t == "EUR" ? 1 : rates[t] else { return nil }
    return "\(format(value / rf * rt)) \(t)"
  }

  private static func fetch() {
    guard !fetching, let url = URL(string: "https://api.frankfurter.app/latest") else { return }
    fetching = true
    URLSession.shared.dataTask(with: url) { data, _, _ in
      let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      DispatchQueue.main.async {
        fetching = false
        if let r = json?["rates"] as? [String: Double] {
          rates = r
          fetched = Date()
          ratesChanged?()
        }
      }
    }.resume()
  }
}

// MARK: Emoji (": " + words)

enum Emoji {
  static let all: [Command] = {
    var out = [Command]()
    let ranges: [ClosedRange<UInt32>] = [0x2190...0x2BFF, 0x1F000...0x1FAFF]
    for range in ranges {
      for value in range {
        guard let scalar = Unicode.Scalar(value), scalar.properties.isEmojiPresentation || (value < 0x2C00 && scalar.properties.isEmoji),
          let name = scalar.properties.name
        else { continue }
        let char = String(scalar)
        out.append(Command("\(char)  \(name.lowercased())", copyTargetPrefix + char))
      }
    }
    return out
  }()
  static let catalog = Catalog(all, matchLayouts: false)
}

// MARK: Timers ("timer 25m tea")

final class Timers {
  static let shared = Timers()
  struct Item { let id: Int; let end: Date; let label: String; let timer: Timer }
  private(set) var items = [Item]()
  private var next = 1
  var changed: (() -> Void)?

  var rows: [Command] {
    items.map {
      let left = max(0, Int($0.end.timeIntervalSinceNow))
      let text = left >= 3600 ? "\(left / 3600) h \(left % 3600 / 60) min" : "\(left / 60) min \(left % 60) s"
      return Command("Cancel timer \($0.label) (\(text) left)", timerTargetPrefix + "cancel:\($0.id)", aliases: ["timer"])
    }
  }

  func typedRow(_ text: String) -> Command? {
    let words = text.split(separator: " ").map(String.init)
    guard words.count >= 2, words[0].lowercased() == "timer", let minutes = Actions.minutes(words[1].lowercased()),
      minutes > 0
    else { return nil }
    let label = words.dropFirst(2).joined(separator: " ")
    let span = minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    return Command("Start \(span) timer\(label.isEmpty ? "" : " — " + label)", timerTargetPrefix + "start:\(minutes):\(label)")
  }

  func run(_ target: String) {
    let body = target.dropFirst(timerTargetPrefix.count)
    if body.hasPrefix("cancel:"), let id = Int(body.dropFirst(7)) {
      items.first { $0.id == id }?.timer.invalidate()
      items.removeAll { $0.id == id }
      changed?()
      return
    }
    let parts = body.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count >= 2, let minutes = Int(parts[1]) else { return }
    let label = parts.count > 2 && !parts[2].isEmpty ? String(parts[2]) : "\(minutes) min"
    let id = next
    next += 1
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    let timer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
      self?.fire(id, label)
    }
    items.append(Item(id: id, end: Date().addingTimeInterval(Double(minutes) * 60), label: label, timer: timer))
    changed?()
  }

  private func fire(_ id: Int, _ label: String) {
    items.removeAll { $0.id == id }
    changed?()
    NSSound(named: "Glass")?.play()
    let content = UNMutableNotificationContent()
    content.title = "Timer done"
    content.body = label
    content.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "timer-\(id)", content: content, trigger: nil))
  }
}

private var askedToPaste = false

/// Copy a result; with Accessibility, also paste into the app that was in front.
func copyAndPaste(_ text: String, paste: Bool) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(text, forType: .string)
  guard paste else { return }
  guard AXIsProcessTrusted() else {
    // The text is copied all the same. macOS says what is missing, once: some people only want to copy.
    if !askedToPaste { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    askedToPaste = true
    return
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
    let source = CGEventSource(stateID: .combinedSessionState)
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)  // V
      e?.flags = .maskCommand
      e?.post(tap: .cghidEventTap)
    }
  }
}
