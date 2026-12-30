import AppKit
import Catalog

// Typed URLs and web searches. Rows use their own target schemes so the
// browser and engine are chosen when you press ↩, ⌘↩ or ⌥↩.
let urlTargetPrefix = "foray-url:"
let searchTargetPrefix = "foray-search:"

func searchURL(_ template: String, _ query: String) -> URL? {
  let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
  guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
  return URL(string: template.replacingOccurrences(of: "{query}", with: encoded))
}

/// "https://www.google.com/search?q=…" → "Google".
func engineName(_ template: String) -> String {
  guard let host = URL(string: template.replacingOccurrences(of: "{query}", with: "x"))?.host
  else { return "the web" }
  let parts = host.split(separator: ".").filter { $0 != "www" }
  let main = parts.count >= 2 ? parts[parts.count - 2] : parts.first ?? "web"
  return main.prefix(1).uppercased() + main.dropFirst()
}

func openURL(_ url: URL, browser: String?) {
  let app = browser.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
  OpenHere.open(url, app: app, on: pointerScreen()) { if !$0 { NSSound.beep() } }
}

func browserName(_ bundle: String) -> String {
  guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return "Default browser" }
  return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}
