import SwiftUI

/// The current theme in the colours this window needs. A plain value in the environment, so a new theme redraws everything.
struct Tones: Equatable {
  var ground, side, box, hair, ink, dim, key, control: NSColor
  var selection: [NSColor]
  /// On the selection, where that is too strong for `ink`.
  var selectedInk, selectedDim: NSColor
  /// Where `selection`'s colours sit from top to bottom. Nil: evenly, left to right.
  var stops: [Double]?
  var edge, warn: NSColor
  var radius: CGFloat
  /// Light in the ground. Off for Classic, Increase Contrast and Reduce Transparency.
  var glow: Bool
  let theme: String
  let dark, themed: Bool

  static func of(_ theme: Theme, dark: Bool, plain: Bool = false, contrast: Bool = false) -> Tones {
    func over(_ top: NSColor, _ under: NSColor) -> NSColor {
      let c = top.usingColorSpace(.sRGB) ?? top
      return under.blended(withFraction: c.alphaComponent, of: c.withAlphaComponent(1)) ?? c
    }
    let warn = dark ? NSColor(hex: 0xffb454) : NSColor(hex: 0x9a4a00)
    guard let look = theme.look(dark) else {
      // Resolved here, for `dark`, so that contrast can be checked. The rest is the system's
      let accent = resolved(.controlAccentColor, dark)
      let ink = resolved(.labelColor, dark), ground = dark ? NSColor(hex: 0x1e1e20) : NSColor(hex: 0xf5f5f7)
      return Tones(
        ground: ground, side: dark ? NSColor(hex: 0x28282a) : NSColor(hex: 0xe9e9ec), box: NSColor(white: dark ? 1 : 1, alpha: dark ? 0.055 : 0.9),
        hair: NSColor(white: dark ? 1 : 0, alpha: contrast ? 0.6 : 0.1), ink: ink, dim: NSColor(white: dark ? 1 : 0, alpha: contrast ? 0.9 : dark ? 0.62 : 0.65),
        key: NSColor(white: dark ? 1 : 0, alpha: dark ? 0.12 : 0.07), control: accent, selection: [accent.withAlphaComponent(dark ? 0.45 : 0.2)], selectedInk: ink, selectedDim: ink, edge: .clear,
        warn: warn, radius: 8, glow: false, theme: theme.id, dark: dark, themed: false)
    }
    let base: NSColor = dark ? .black : .white
    let ground = over(look.tint, base)
    let control = (look.selection.first ?? look.accent).withAlphaComponent(1)
    return Tones(
      ground: ground, side: over(dark ? NSColor(white: 1, alpha: 0.035) : control.withAlphaComponent(0.055), ground),
      box: dark ? NSColor(hex: 0xc8d7ff, 0.06) : NSColor(white: 1, alpha: 0.85), hair: contrast ? look.ink.withAlphaComponent(0.6) : look.hair,
      ink: look.ink, dim: contrast ? look.ink : look.dim, key: look.key, control: control, selection: look.selection,
      selectedInk: look.selectedInk ?? look.ink, selectedDim: look.selectedDim ?? look.selectedInk ?? look.ink, stops: look.selectionStops?.map(\.doubleValue), edge: contrast ? look.ink : look.selectionEdge,
      warn: warn, radius: min(theme.selectionRadius, 12), glow: !plain && !contrast, theme: theme.id, dark: dark, themed: true)
  }
  private static func resolved(_ color: NSColor, _ dark: Bool) -> NSColor {
    var out = color
    NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { out = color.usingColorSpace(.sRGB) ?? color }
    return out
  }
  /// Cobalt thinned with white turns lavender, so by day the light leans to sky.
  var light: Color { Color(dark ? control : control.blended(withFraction: 0.5, of: NSColor(hex: 0x1fa2ff)) ?? control) }
  var selected: LinearGradient {
    guard let stops, stops.count == selection.count else { return LinearGradient(colors: selection.map(Color.init), startPoint: .leading, endPoint: .trailing) }
    return LinearGradient(stops: zip(selection, stops).map { Gradient.Stop(color: Color($0), location: $1) }, startPoint: .top, endPoint: .bottom)
  }
}

private struct TonesKey: EnvironmentKey { static let defaultValue = Tones.of(.classic, dark: true) }
extension EnvironmentValues {
  var tones: Tones {
    get { self[TonesKey.self] }
    set { self[TonesKey.self] = newValue }
  }
}

/// Builds its content again when another theme is on, or the list or a theme in it changed.
struct ThemeWatch<Content: View>: View {
  @State private var version = 0
  @ViewBuilder let content: (Theme) -> Content
  var body: some View {
    let _ = version
    content(Theme.current)
      .onReceive(NotificationCenter.default.publisher(for: Theme.changed).merge(with: NotificationCenter.default.publisher(for: Theme.listChanged))) { _ in version += 1 }
  }
}

/// Follows the theme, light and dark, and the accessibility switches, for everything inside.
struct Toned<Content: View>: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var plain
  @ViewBuilder let content: Content
  var body: some View { ThemeWatch { look($0) } }
  private func look(_ theme: Theme) -> some View {
    let tones = Tones.of(theme, dark: scheme == .dark, plain: plain, contrast: contrast == .increased)
    return content
      .environment(\.tones, tones)
      .foregroundStyle(Color(tones.ink), Color(tones.dim), Color(tones.hair))
      .tint(Color(tones.control))
  }
}

/// The page behind the settings: the theme's darkest tone, light coming in from one corner, and a grain so it never bands.
struct Ground: View {
  @Environment(\.tones) private var tones
  var body: some View {
    ZStack {
      Color(tones.ground)
      if tones.glow {
        RadialGradient(
          colors: [tones.light.opacity(tones.dark ? 0.26 : 0.13), tones.light.opacity(tones.dark ? 0.07 : 0.04), .clear],
          center: UnitPoint(x: 1.02, y: -0.05), startRadius: 0, endRadius: 620)
        Image(decorative: Self.grain, scale: 2).resizable(resizingMode: .tile).opacity(tones.dark ? 0.05 : 0.035)
      }
    }.ignoresSafeArea().accessibilityHidden(true)
  }
  private static let grain: CGImage = {
    let side = 256
    var seed: UInt64 = 7
    var bytes = (0..<side * side).map { _ -> UInt8 in
      seed = seed &* 6364136223846793005 &+ 1442695040888963407
      return UInt8(truncatingIfNeeded: seed >> 40)
    }
    return CGContext(
      data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGImageAlphaInfo.none.rawValue)!.makeImage()!
  }()
}

/// A setting: its name, what it means, its control, and beside it the reason when a change was refused.
struct Row<Control: View>: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  let setting: Setting
  @ViewBuilder let control: Control
  init(_ setting: Setting, @ViewBuilder control: () -> Control) {
    self.setting = setting
    self.control = control()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent {
        control
      } label: {
        Text(setting.title)
        if let detail = setting.detail { Text(detail).font(.callout).foregroundStyle(Color(tones.dim)) }
      }
      Refusal(row: setting.id)
    }.spot(setting.id)
  }
}

struct Refusal: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  let row: String
  var body: some View {
    if let why = model.refusals[row] {
      Label(why, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Color(tones.warn))
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// A text field that writes on Return or when it is left. A refused value stays in it, with the reason below the row.
struct Entry: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  @FocusState private var focused: Bool
  let field: TextSetting
  var prompt = ""
  var width: CGFloat = 300
  init(_ setting: Setting, _ path: WritableKeyPath<SettingsDraft, String>, prompt: String = "", width: CGFloat = 300) {
    field = TextSetting(setting, path)
    self.prompt = prompt
    self.width = width
  }
  var body: some View {
    Row(field.setting) {
      TextField(field.setting.title, text: Binding(get: { model.text(field) }, set: { model.type($0, in: field) }), prompt: Text(prompt))
        .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.leading).focused($focused)
        .box(focused: focused, wrong: model.refusals[field.setting.id] != nil).frame(width: width)
        .accessibilityHint(model.refusals[field.setting.id] ?? "")
        .onSubmit { model.commit(field) }
        .onExitCommand { model.forget(field.setting.id) }
        .onChange(of: focused) { if !focused { model.commit(field) } }
    }
  }
}

/// The words under a group of rows.
struct Note: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.callout).quiet().multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct QuietTone: ViewModifier {
  @Environment(\.tones) private var tones
  func body(content: Content) -> some View { content.foregroundStyle(Color(tones.dim)) }
}

/// Key caps, as in the launcher's footer.
struct Caps: View {
  @Environment(\.tones) private var tones
  let keys: [String]
  var body: some View {
    HStack(spacing: 4) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
        Text(key).font(.system(size: 12, weight: .medium)).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
          .background(Color(tones.key), in: RoundedRectangle(cornerRadius: 5))
      }
    }.accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(keys))
  }
  static func spoken(_ keys: [String]) -> String {
    let names = ["⌘": "Command", "⌃": "Control", "⌥": "Option", "⇧": "Shift", "↩": "Return", "⇥": "Tab", ",": "Comma", "/": "Slash", "?": "Question mark"]
    return keys.map { names[$0] ?? $0 }.joined(separator: " ")
  }
}

private struct Spot: ViewModifier {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  @Environment(\.accessibilityReduceMotion) private var still
  let id: String
  func body(content: Content) -> some View {
    content
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(Color(tones.control), lineWidth: 2).padding(-7)
          .opacity(model.spot == id ? 1 : 0).animation(still ? nil : .easeOut(duration: 0.2), value: model.spot)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
      .id(id)
  }
}
extension View {
  /// A row the search can jump to.
  func spot(_ id: String) -> some View { modifier(Spot(id: id)) }
  /// Second to the text beside it, in the theme's own colour. (`.secondary` is only a fainter first one.)
  func quiet() -> some View { modifier(QuietTone()) }
  func box(focused: Bool = false, wrong: Bool = false) -> some View { modifier(FieldBox(focused: focused, wrong: wrong)) }
}
private struct FieldBox: ViewModifier {
  @Environment(\.tones) private var tones
  let focused, wrong: Bool
  func body(content: Content) -> some View {
    content.padding(.horizontal, 8).padding(.vertical, 5)
      .background(Color(tones.key), in: RoundedRectangle(cornerRadius: 6))
      .overlay {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(Color(wrong ? tones.warn : focused ? tones.control : tones.hair), lineWidth: focused || wrong ? 2 : 1)
      }
  }
}
struct SmallButton: ButtonStyle {
  @Environment(\.tones) private var tones
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    configuration.label.font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 10).frame(minHeight: 24)
      .background(Color(tones.key), in: RoundedRectangle(cornerRadius: 6))
      .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(tones.hair)) }
      .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1).contentShape(Rectangle())
  }
}
