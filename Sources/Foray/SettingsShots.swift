import Catalog
import SwiftUI

/// Part of `Foray --shot`: every page of Settings in the theme, dark and light, drawn without showing a window.
extension Shots {
  /// A window that is never shown draws its switches as if it were in the background. This one says it isn't.
  private final class Front: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc var hasKeyAppearance: Bool { true }
    @objc var hasMainAppearance: Bool { true }
  }
  static func settings(_ save: (CGImage?, String) throws -> Void) throws {
    Scenery.still = true
    let json = """
      {"toggle":"ctrl+option+space","theme":"\(Theme.current.id)","folders":["~/Downloads","~/Documents","~/Desktop"],"commands":[
      {"name":"GitHub pull requests","aliases":["prs"],"target":"https://github.com/pulls","key":"ctrl+option+g"},
      {"name":"Search GitHub","aliases":["gh"],"target":"https://github.com/search?q={query}"},
      {"name":"Team wiki","aliases":["wiki"],"target":"https://example.com/wiki","key":"ctrl+option+w"},
      {"name":"Notes","target":"/System/Applications/Notes.app"},{"name":"Applications","target":"/Applications"}],
      "hotkeys":{"micmute":"ctrl+option+m","snippet:Address":"ctrl+option+a"},
      "snippets":[{"name":"Address","alias":"addr","text":"1 Example Street, Seoul"},{"name":"Thanks","text":"Thank you, I will look at it today."}]}
      """
    func model(_ change: (String) -> String = { $0 }) throws -> PreferencesModel {
      let config = try Configuration(path: "local.json", data: Data(change(json).utf8))
      return PreferencesModel(
        config, apply: { _, _ in }, clearHistory: {}, performance: { "" },
        read: { config }, systemUses: { _ in nil })
    }
    func shoot(_ model: PreferencesModel, _ name: String, _ height: CGFloat = 680) throws {
      for (mode, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
        let window = Front(
          contentRect: NSRect(x: 0, y: 0, width: 900, height: height), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        (window.titleVisibility, window.titlebarAppearsTransparent) = (.hidden, true)
        window.appearance = NSAppearance(named: look)
        window.contentView = NSHostingView(rootView: PreferencesView(model: model).environment(\.controlActiveState, .key))
        window.setContentSize(NSSize(width: 900, height: height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let view = window.contentView?.superview, let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: 1800, pixelsHigh: Int(height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { continue }
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        try save(rep.cgImage, "settings-\(mode)-\(name)")
      }
    }
    for pane in Pane.allCases {
      let m = try model()
      m.pane = pane
      try shoot(m, pane.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"), [.appearance, .search].contains(pane) ? 1040 : 680)
    }
    if Theme.current.dark == nil {
      let gloss = try model { $0.replacingOccurrences(of: "\"theme\"", with: "\"glossy\":true,\"theme\"") }
      gloss.pane = .appearance
      try shoot(gloss, "appearance-gloss", 1040)
    }
    // The moments: a taken shortcut, a refused value, a change from outside, a broken file, a search
    let taken = try model()
    taken.pane = .links
    taken.record("ctrl+option+g", for: taken.draft.commands[1].row)
    try shoot(taken, "x-taken")
    let refused = try model()
    refused.pane = .web
    let field = TextSetting(.searchURL, \.searchURL)
    refused.type("https://example.com/find", in: field)
    refused.commit(field)
    refused.external(try Configuration(
      path: "local.json", data: Data(json.replacingOccurrences(of: "\"toggle\"", with: "\"rows\":6,\"toggle\"").replacingOccurrences(of: "Team wiki", with: "Handbook").utf8)))
    try shoot(refused, "x-refused-outside")
    let found = try model()
    found.query = "korean"
    found.refused(Failure("Unexpected character '}' around line 5, column 3."))
    try shoot(found, "x-found-broken")
  }
}
