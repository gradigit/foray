import AppKit
import Metal

/// `Foray --new-theme <id>` and `Foray --check-theme <id> [folder]`: what an agent needs to make a theme without seeing the screen.
enum ThemeCheck {
  static func create(_ id: String) throws -> URL {
    let to = Theme.folder.appendingPathComponent(id, isDirectory: true)
    guard let starter = Theme.resource("ThemeStarter") else { throw Failure("Foray is incomplete. Download it again.") }
    guard !Theme.builtIn.contains(where: { $0.id == id }), !FileManager.default.fileExists(atPath: to.path) else { throw Failure("There is a theme called \(id) already.") }
    guard id.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil else { throw Failure("Use a-z, 0-9 and hyphens for the id.") }
    try FileManager.default.createDirectory(at: Theme.folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: starter, to: to)
    return to
  }

  /// Contrast of `text` on `layers` (top first) over a desktop.
  static func contrast(_ text: NSColor, on layers: [NSColor], over desktop: CGFloat) -> Double {
    func rgb(_ c: NSColor) -> [Double] { let s = c.usingColorSpace(.sRGB) ?? c; return [s.redComponent, s.greenComponent, s.blueComponent].map(Double.init) }
    var ground = [Double](repeating: desktop, count: 3)
    for c in layers.reversed() + [text] where c !== text { let a = Double(c.alphaComponent); ground = zip(rgb(c), ground).map { $0 * a + $1 * (1 - a) } }
    let a = Double(text.alphaComponent), ink = zip(rgb(text), ground).map { $0 * a + $1 * (1 - a) }
    func light(_ c: [Double]) -> Double { zip([0.2126, 0.7152, 0.0722], c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }).map(*).reduce(0, +) }
    let l = [light(ink), light(ground)].sorted()
    return (l[1] + 0.05) / (l[0] + 0.05)
  }

  /// Lines starting with "Problem" stop the theme from loading. "Advice" does not.
  static func run(_ folder: URL) -> (theme: Theme?, said: [String]) {
    var said = [String]()
    let theme: Theme
    do { theme = try Theme(folder: folder) } catch { return (nil, ["Problem: \(error)"]) }
    if let data = try? Data(contentsOf: folder.appendingPathComponent("theme.json")), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      for key in root.keys.sorted() where !Theme.Files.keys.contains(key) { said.append("Advice: \"\(key)\" means nothing to Foray.") }
      for place in ["dark", "light"] {
        for key in (root[place] as? [String: Any] ?? [:]).keys.sorted() where !Theme.Files.colourKeys.contains(key) { said.append("Advice: \"\(place).\(key)\" means nothing to Foray.") }
      }
    }
    for (place, look) in [("dark", theme.dark!), ("light", theme.light!)] {
      let middle = look.selection[look.selection.count / 2]
      for (name, text, layers) in [
        ("ink", look.ink, [look.tint]), ("dim", look.dim, [look.tint]),
        ("ink on the selection", look.selectedInk ?? look.ink, [middle, look.tint]), ("dim on the selection", look.selectedDim ?? look.dim, [middle, look.tint]),
      ] {
        let worst = min(contrast(text, on: layers, over: 0), contrast(text, on: layers, over: 1))
        if worst < 4.5 { said.append(String(format: "Advice: %@ %@ has a contrast of %.1f over the worst desktop. Aim for 4.5: change the colour, or give the tint more alpha.", place, name, worst)) }
      }
    }
    if theme.icon == nil { said.append("Advice: no icon.png. Draw one, 512 x 512 with a transparent margin.") }
    if theme.mark == nil { said.append("Advice: no mark.svg. The launcher's corner shows a plain symbol.") }
    if let make = theme.scene, let device = SceneView.device {
      do {
        let scene = try make(device) as? CustomScene
        var state = SceneState()
        (state.size, state.time, state.text) = (CGSize(width: 760, height: 320), 1, "foray")
        var times = [Double]()
        for i in 0..<12 {
          state.time = 1 + Double(i) / 60
          guard let scene, SceneView.picture(theme, state, scene: scene) != nil else { break }
          times.append(scene.lastMilliseconds)
        }
        let ms = times.sorted().dropFirst(times.count / 2).first ?? 0
        said.append(String(format: "Scene: %.2f ms of graphics time a frame at 760 x 320.", ms))
        if ms > 3 { said.append("Advice: keep the scene under 3 ms. Above 12 ms Foray switches it off.") }
      } catch { return (nil, said + ["Problem: \(error)"]) }
    } else { said.append("Advice: no scene.metal. The first run, Settings and updates show a plain ground.") }
    return (theme, said)
  }
}
