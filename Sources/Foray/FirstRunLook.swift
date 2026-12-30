import AppKit
import SwiftUI

/// The theme's colours for the first run and the update window. Classic takes the system's.
struct Dress {
  /// `selected`: words on a marked row.
  let ground, main, mainText, key, hair, selection, selected, good: NSColor
  let text = Ink.text, dim = Ink.detail

  init(dark: Bool, theme: Theme = .current) {
    guard let look = theme.look(dark) else {
      let base = NSColor(white: dark ? 0.11 : 0.97, alpha: 1), accent = NSColor.controlAccentColor
      ground = base
      // White on the accent colour, which is a little too pale for it
      main = Self.under(.white, accent)
      mainText = .white
      key = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.10 : 0.06)
      hair = NSColor(white: dark ? 1 : 0, alpha: 0.13)
      selection = accent.withAlphaComponent(0.25)
      selected = NSColor(white: dark ? 1 : 0, alpha: 1)
      good = accent
      return
    }
    ground = look.tint.withAlphaComponent(1)
    // The launcher's selection, solid: each theme's own blue. Its text is whichever of white and ink reads better.
    main = (look.selection.first ?? look.accent).withAlphaComponent(1)
    mainText = Self.readable(on: main, dark ? ground : look.ink)
    key = look.key
    hair = look.hair
    let card = Self.over(look.key, ground), words = look.selectedInk ?? look.ink
    func reads(_ fill: NSColor) -> Double { Self.contrast(words, Self.over(fill, card)) }
    selected = words
    selection = look.selection.max { reads($0) < reads($1) } ?? look.key  // one colour here, so the one the words read best on
    good = look.accent
  }

  static func readable(on fill: NSColor, _ deep: NSColor) -> NSColor {
    contrast(.white, fill) >= contrast(deep, fill) || luminance(deep) > 0.2 ? .white : deep
  }
  /// `fill`, darkened until `text` reads on it.
  static func under(_ text: NSColor, _ fill: NSColor) -> NSColor {
    let steps = stride(from: 0, through: 0.9, by: 0.05).lazy.map { fill.usingColorSpace(.sRGB)?.blended(withFraction: $0, of: .black) ?? fill }
    return steps.first { contrast(text, $0) >= 4.5 } ?? .black
  }
  static func luminance(_ color: NSColor) -> Double {
    guard let c = color.usingColorSpace(.sRGB) else { return 0 }
    func line(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
    return 0.2126 * line(c.redComponent) + 0.7152 * line(c.greenComponent) + 0.0722 * line(c.blueComponent)
  }
  /// As WCAG counts it; both colours solid.
  static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
  }
  /// `top` as it looks over a solid `below`.
  static func over(_ top: NSColor, _ below: NSColor) -> NSColor {
    guard let t = top.usingColorSpace(.sRGB), let b = below.usingColorSpace(.sRGB) else { return below }
    let a = t.alphaComponent
    func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * a + y * (1 - a) }
    return NSColor(
      srgbRed: mix(t.redComponent, b.redComponent), green: mix(t.greenComponent, b.greenComponent),
      blue: mix(t.blueComponent, b.blueComponent), alpha: 1)
  }
}

private struct DressKey: EnvironmentKey { static let defaultValue = Dress(dark: true) }
extension EnvironmentValues {
  var dress: Dress { get { self[DressKey.self] } set { self[DressKey.self] = newValue } }
}

/// The living top of a window. Until there is a scene, a calm glow in the accent colour.
struct SceneTop: View {
  let scene: SceneView
  let height: CGFloat
  /// One still frame instead, for pictures: a Metal layer can't be drawn off screen.
  var still: CGImage?
  @Environment(\.dress) private var dress
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ZStack(alignment: .bottom) {
      LinearGradient(
        colors: [Color(nsColor: Dress.over(dress.main.withAlphaComponent(0.42), dress.ground)), Color(nsColor: dress.ground)],
        startPoint: .top, endPoint: .bottom)
      if let still {
        Image(decorative: still, scale: 2).resizable()
      } else if Theme.current.scene != nil {
        Living(scene: scene, ground: dress.ground)
      }
      // The picture ends in the ground, so the words below have an even one. Above a light one some scenes stay night,
      // and a clean edge looks better than black fading to white.
      let own = Theme.current.look(true) == nil  // Classic melts into the window, by day too
      if scheme == .dark || own || Theme.current.scene == nil {
        LinearGradient(colors: [Color(nsColor: dress.ground.withAlphaComponent(0)), Color(nsColor: dress.ground)], startPoint: .top, endPoint: .bottom)
          .frame(height: own ? height * 0.34 : 36).allowsHitTesting(false)
      }
    }
    .frame(height: height).clipped().accessibilityHidden(true)
  }
  private struct Living: NSViewRepresentable {
    let scene: SceneView
    /// Seen for the moment a shader takes to compile.
    let ground: NSColor
    func makeNSView(context: Context) -> SceneView { scene }
    func updateNSView(_ view: SceneView, context: Context) { view.layer?.backgroundColor = ground.cgColor }
  }
}

/// Puts the ground behind a window's content and follows the theme and light or dark.
struct Dressed<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.colorScheme) private var scheme
  @State private var turn = 0
  var body: some View {
    let dress = Dress(dark: scheme == .dark)
    content
      .environment(\.dress, dress)
      .foregroundStyle(Color(nsColor: dress.text))
      .tint(Color(nsColor: dress.main))
      .background(Color(nsColor: dress.ground))
      .ignoresSafeArea()
      .onReceive(NotificationCenter.default.publisher(for: Theme.changed)) { _ in turn += 1 }
      .environment(\.themeTurn, turn)
  }
}
private struct TurnKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
  /// Changes with the theme, so views that read Theme.current draw again.
  var themeTurn: Int { get { self[TurnKey.self] } set { self[TurnKey.self] = newValue } }
}

struct Heading: View {
  let text: String
  var size: CGFloat = 27
  @Environment(\.themeTurn) private var turn
  init(_ text: String, size: CGFloat = 27) { (self.text, self.size) = (text, size) }
  var body: some View {
    Text(text).font(Font(Theme.current.heading(size))).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
  }
}
struct Quiet: View {
  let text: String
  var size: CGFloat = 13
  @Environment(\.dress) private var dress
  init(_ text: String, size: CGFloat = 13) { (self.text, self.size) = (text, size) }
  var body: some View {
    Text(text).font(.system(size: size)).lineSpacing(2.5).foregroundStyle(Color(nsColor: dress.dim)).fixedSize(horizontal: false, vertical: true)
  }
}

struct DressedButton: ButtonStyle {
  enum Kind { case main, plain, text }
  var kind = Kind.plain
  func makeBody(configuration: ButtonStyleConfiguration) -> some View { Face(kind: kind, configuration: configuration) }
  private struct Face: View {
    let kind: Kind
    let configuration: ButtonStyleConfiguration
    @Environment(\.dress) private var dress
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var over = false
    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      configuration.label
        .font(.system(size: 13, weight: .medium)).lineLimit(1)
        .foregroundStyle(Color(nsColor: kind == .main ? dress.mainText : kind == .text ? dress.dim : dress.text))
        .padding(.horizontal, kind == .text ? 8 : 15).frame(height: 32)
        .background(Color(nsColor: kind == .main ? dress.main : kind == .plain ? dress.key : .clear), in: shape)
        .overlay(shape.fill(.white.opacity(over && enabled ? 0.07 : 0)))
        .overlay(shape.strokeBorder(Color(nsColor: dress.text), lineWidth: 2).opacity(focused ? 0.85 : 0))
        .opacity(enabled ? configuration.isPressed ? 0.7 : 1 : 0.45)
        .contentShape(shape).onHover { over = $0 }
    }
  }
}
extension ButtonStyle where Self == DressedButton {
  static var dressedMain: DressedButton { DressedButton(kind: .main) }
  static var dressed: DressedButton { DressedButton() }
  static var dressedText: DressedButton { DressedButton(kind: .text) }
}

struct Card<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.dress) private var dress
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    content.frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(nsColor: dress.key.withAlphaComponent(dress.key.alphaComponent * 0.5)), in: shape)
      .overlay(shape.strokeBorder(Color(nsColor: dress.hair)))
  }
}

/// A switch with a line of explanation.
struct Choice: View {
  let title, detail: String
  @Binding var on: Bool
  var body: some View {
    Toggle(isOn: $on) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13, weight: .medium))
        Quiet(detail, size: 12)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
    .toggleStyle(.switch).controlSize(.small).padding(.horizontal, 16).padding(.vertical, 11)
  }
}
