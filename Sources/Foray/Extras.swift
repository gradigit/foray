import AppKit
import Catalog

// Currency, and putting a result into the app in front.
let copyTargetPrefix = "foray-copy:"
let themeTargetPrefix = "foray-theme:"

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
    URLSession.shared.dataTask(with: url) { data, answer, error in
      let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      DispatchQueue.main.async {
        fetching = false
        if let r = json?["rates"] as? [String: Double] {
          rates = r
          fetched = Date()
          ratesChanged?()
        } else {
          Record.note("exchange rates not read: " + (error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "status \((answer as? HTTPURLResponse)?.statusCode ?? 0)"))
        }
      }
    }.resume()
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
