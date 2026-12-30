import AppKit

/// A look for the whole app. `local.json` names one ("theme": "glass"). The launcher takes only colours and shapes
/// from it, so a theme can never slow typing down. Everything alive is in its scene, which the first run, Settings
/// and updates show.
struct Theme {
  /// The launcher's colours, for a dark or a light Mac.
  struct Look {
    var tint: NSColor           // over the blurred desktop
    var ink, dim, hair, key: NSColor
    var selection: [NSColor]    // left to right, one or more
    var selectionEdge: NSColor
    var accent: NSColor         // caret, news
    /// For a selection too strong for the row's own colours. Nil: `ink` and `dim` stay.
    var selectedInk: NSColor?, selectedDim: NSColor?
    /// Where the colours of `selection` sit, top to bottom instead of left to right.
    var selectionStops: [NSNumber]?
    var selectionGlow: NSColor?  // light the selection throws on the row below
  }
  let id, name, line: String
  var dark, light: Look?        // nil: the system's own colours (Classic)
  var radius: CGFloat = 16
  var selectionRadius: CGFloat = 11
  /// Headings of the first run, Settings and updates. The interface font is always the system's.
  var brandFont: String?
  /// Drawn once on the launcher's glass: a rim, a line of light. Never animated.
  var edge: ((_ bounds: NSRect, _ dark: Bool) -> Void)?
  /// The mark in the launcher's corner, one colour, in a 30 pt square.
  var mark: ((_ rect: NSRect, _ color: NSColor) -> Void)?
  /// The app icon in a square of any size.
  var icon: ((_ rect: NSRect) -> Void)?
  var scene: ((_ device: MTLDevice) throws -> ThemeScene)?
  /// The launcher is one clear piece of glass, and only its field until something is typed.
  var glass = false

  func look(_ dark: Bool) -> Look? { dark ? self.dark : light }
  func heading(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    ThemeFonts.load()
    return brandFont.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size, weight: weight)
  }

  /// A file from the app's resources, or from the checkout when run there without the app bundle.
  static func resource(_ path: String) -> URL? {
    [Home.bundle.resourceURL, Home.source?.appendingPathComponent("Resources")].compactMap { $0?.appendingPathComponent(path) }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  static let builtIn: [Theme] = [classic, clear, glass, lastLight, condense, nightWalk]
  /// Themes made of files (CustomTheme.swift), in the order of their folders.
  private(set) static var custom = [Theme]()
  static var all: [Theme] { builtIn + custom }
  static func named(_ id: String?) -> Theme? { all.first { $0.id == (id ?? classic.id) } }

  static let changed = Notification.Name("ForayThemeChanged")
  /// A theme was added, removed or edited.
  static let listChanged = Notification.Name("ForayThemeListChanged")
  /// The one in the settings, and the one being tried in the launcher before it is chosen.
  private(set) static var chosen = classic
  private static var wanted: String?
  private(set) static var trying: Theme?
  static var current: Theme { trying ?? chosen }
  static func choose(_ id: String?) { set { wanted = id; chosen = named(id) ?? classic; trying = nil } }

  /// Reads the theme folders again. A theme broken halfway through an edit keeps its last good version.
  private static var signatures = [String: String]()
  static func reload(_ own: URL = folder) {
    var next = [Theme](), marks = [String: String](), touched = Set<String>()
    for folder in folders(own) where !(builtIn + next).contains(where: { $0.id == folder.lastPathComponent }) {
      let id = folder.lastPathComponent, mark = signature(folder), old = custom.first { $0.id == id }
      marks[id] = mark
      if let old, signatures[id] == mark { next.append(old); continue }
      do {
        next.append(try Theme(folder: folder))
        touched.insert(id)
      } catch {
        fputs("Foray: theme \(id): \(error)\n", stderr)
        if let old { next.append(old) }
      }
    }
    guard !touched.isEmpty || next.map(\.id) != custom.map(\.id) else { signatures = marks; return }
    let shown = current.id
    (custom, signatures) = (next, marks)
    touched.forEach(SceneView.forget)
    chosen = named(wanted) ?? classic
    trying = trying.flatMap { named($0.id) }
    NotificationCenter.default.post(name: listChanged, object: nil)
    if touched.contains(shown) || current.id != shown { NotificationCenter.default.post(name: changed, object: nil) }
  }
  static func `try`(_ id: String?) { set { trying = id.flatMap(named) } }
  private static func set(_ change: () -> Void) {
    let before = current.id
    change()
    if current.id != before { NotificationCenter.default.post(name: changed, object: nil) }
  }
}

/// Colours that follow the theme and light or dark each time they are drawn.
enum Ink {
  private static func color(_ pick: @escaping (Theme.Look) -> NSColor, _ system: @escaping (Bool) -> NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
      let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      var out = NSColor.clear
      appearance.performAsCurrentDrawingAppearance {
        let raw = Theme.current.look(dark).map(pick) ?? system(dark)
        out = raw.usingColorSpace(.sRGB) ?? raw
      }
      return out
    }
  }
  static let text = color(\.ink) { _ in .labelColor }
  static let detail = color(\.dim) { NSColor(white: $0 ? 1 : 0, alpha: $0 ? 0.56 : 0.67) }
  static let selectedText = color({ $0.selectedInk ?? $0.ink }) { _ in .labelColor }
  static let selectedDetail = color({ $0.selectedDim ?? $0.dim }) { NSColor(white: $0 ? 1 : 0, alpha: $0 ? 0.56 : 0.67) }
  static let key = color(\.key) { _ in .labelColor.withAlphaComponent(0.1) }
  static let hair = color(\.hair) { _ in .separatorColor }
  static let accent = color(\.accent) { _ in .controlAccentColor }
}

/// The themes' heading fonts, from the app's Fonts folder. All are under the SIL Open Font License.
enum ThemeFonts {
  private static var loaded = false
  static func load() {
    guard !loaded else { return }
    loaded = true
    guard let folder = Theme.resource("Fonts"),
      let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    else { return }
    CTFontManagerRegisterFontURLs(files.filter { ["ttf", "otf"].contains($0.pathExtension) } as CFArray, .process, true, nil)
  }
}

extension NSColor {
  /// `NSColor(hex: 0x2450ff, 0.8)`
  convenience init(hex: UInt32, _ alpha: CGFloat = 1) {
    self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
}
