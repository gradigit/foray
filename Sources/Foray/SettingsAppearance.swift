import Catalog
import SwiftUI

/// The themes to choose from, how the launcher looks in the one that is on, and the few choices beside it.
struct AppearancePage: View {
  @EnvironmentObject private var model: PreferencesModel
  @ObservedObject private var stills = SceneStills.shared  // a card's picture can arrive later
  private var theme: Theme { Theme.named(model.draft.theme) ?? .classic }

  var body: some View { ThemeWatch { _ in page } }
  @ViewBuilder private var page: some View {
    Section {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 16) {
        ForEach(Theme.all, id: \.id) { theme in
          ThemeCard(theme: theme, chosen: model.draft.theme == theme.id) {
            model.change(Setting.theme.id, "Theme: " + theme.name) { $0.theme = theme.id }
          }
        }
        OwnThemeCard().spot(Setting.ownTheme.id)
      }.padding(.vertical, 6).spot(Setting.theme.id).accessibilityElement(children: .contain).accessibilityLabel("Themes")
      Refusal(row: Setting.theme.id)
    }
    Section {
      HStack(spacing: 12) {
        ForEach([true, false], id: \.self) { dark in
          Preview(theme: theme, dark: dark, draft: model.draft)
        }
      }.padding(.vertical, 6)
      Row(.rows) { Steps(value: model.draft.rows, range: 4...8, step: 1, unit: "", name: Setting.rows.title) { v in model.change(Setting.rows.id, "Visible results: \(v)") { $0.rows = v } } }
      if theme.dark != nil || model.draft.glossy { animations }
    } header: {
      Text("Launcher")
    }
    if theme.dark == nil {
      Section {
        Row(.glossy) {
          Picker(Setting.glossy.title, selection: Binding(get: { model.draft.glossy }, set: { on in model.change(Setting.glossy.id, "Glass finish: " + (on ? "Dark gloss" : "System")) { $0.glossy = on } })) {
            Text("System").tag(false)
            Text("Dark gloss").tag(true)
          }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        if model.draft.glossy {
          Row(.scrim) { Steps(value: model.draft.scrim, range: 40...90, step: 5, unit: "%", name: Setting.scrim.title) { v in model.change(Setting.scrim.id, "Black overlay: \(v)%") { $0.scrim = v } } }
        }
      } header: {
        Text("Classic only")
      } footer: {
        Note("Increase Contrast and Reduce Transparency in System Settings win over these.")
      }
    }
  }
  private var animations: some View {
    Row(.animations) { Switch(.animations, \.animations) }
  }
}

/// A switch that writes at once.
struct Switch: View {
  @EnvironmentObject private var model: PreferencesModel
  let setting: Setting
  let path: WritableKeyPath<SettingsDraft, Bool>
  init(_ setting: Setting, _ path: WritableKeyPath<SettingsDraft, Bool>) { (self.setting, self.path) = (setting, path) }
  var body: some View {
    Toggle(setting.title, isOn: Binding(get: { model.draft[keyPath: path] }, set: { on in model.change(setting.id, "\(setting.title): \(on ? "on" : "off")") { $0[keyPath: path] = on } }))
      .labelsHidden().toggleStyle(.switch)
  }
}

private struct Steps: View {
  let value: Int
  let range: ClosedRange<Int>
  let step: Int
  let unit, name: String
  let set: (Int) -> Void
  var body: some View {
    HStack(spacing: 4) {
      Text("\(value)\(unit)").monospacedDigit().fontWeight(.medium).accessibilityHidden(true)
      Stepper(name, value: Binding(get: { value }, set: set), in: range, step: step).labelsHidden().accessibilityValue("\(value)\(unit)")
    }
  }
}

private struct ThemeCard: View {
  @Environment(\.tones) private var tones
  @Environment(\.colorScheme) private var scheme
  let theme: Theme
  let chosen: Bool
  let choose: () -> Void
  @State private var gallery = false
  var body: some View {
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 0) {
        ZStack {
          Scenery(theme: theme, dark: scheme == .dark)
          LauncherDrawing(theme: theme, dark: scheme == .dark, rows: 3, width: 330, scale: 0.46)
        }.frame(height: 122).clipShape(RoundedRectangle(cornerRadius: 10))
          .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(chosen ? tones.control : tones.hair), lineWidth: chosen ? 3 : 1) }
        HStack(spacing: 5) {
          Text(theme.name).font(Font(theme.heading(15, .semibold) as CTFont))
          if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(tones.control)) }
          Spacer(minLength: 0)
        }.frame(height: 24).padding(.top, 6).padding(.bottom, 2)
        Text(theme.line).font(.caption).quiet().lineLimit(2).multilineTextAlignment(.leading)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel("\(theme.name). \(theme.line)").accessibilityAddTraits(chosen ? .isSelected : [])
      .overlay(alignment: .topTrailing) {
        Button("Preview") { gallery = true }.buttonStyle(SmallButton()).padding(.top, 128).accessibilityLabel("Preview \(theme.name)")
      }
      .sheet(isPresented: $gallery) {
        VStack(spacing: 0) {
          ThemeGalleryView(theme: theme, dark: scheme == .dark, short: ThemeGallery.fit(theme, room: (NSScreen.main?.visibleFrame.height ?? 800) - 120).short)
          HStack {
            Spacer()
            Button("Close") { gallery = false }.keyboardShortcut(.cancelAction)
            Button(chosen ? "In Use" : "Use Theme") { choose(); gallery = false }.keyboardShortcut(.defaultAction).disabled(chosen)
          }.padding(14)
        }.onDisappear { GalleryStills.shared.forget() }
      }
  }
}

/// Themes are folders, so an agent can write one.
private struct OwnThemeCard: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Make your own").font(.system(size: 14, weight: .semibold))
      Text("A coding agent can design a theme and put it here.").font(.callout).quiet().fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      Button("Copy Line for Your Agent") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Theme.agentLine, forType: .string)
        model.say("Copied. Paste it to your agent and say what you want")
      }
      Button("Show Themes Folder") {
        do {
          try FileManager.default.createDirectory(at: Theme.folder, withIntermediateDirectories: true)
          NSWorkspace.shared.open(Theme.folder)
        } catch { model.say("Can’t make the folder. " + error.localizedDescription) }
      }
    }.buttonStyle(SmallButton()).padding(12).frame(maxWidth: .infinity, minHeight: 166, alignment: .topLeading)
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(tones.dim).opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
      .accessibilityElement(children: .contain).accessibilityLabel("Make your own theme")
  }
}

private struct Preview: View {
  @Environment(\.tones) private var tones
  let theme: Theme
  let dark: Bool
  let draft: SettingsDraft
  var body: some View {
    ZStack {
      Scenery(theme: theme, dark: dark)
      if theme.scene != nil, !Scenery.still { LiveScene(dark: dark) }
      LauncherDrawing(
        theme: theme, dark: dark || (theme.dark == nil && draft.glossy), rows: draft.rows, width: 520, scale: 0.54,
        scrim: theme.dark == nil && draft.glossy ? draft.scrim : nil)
    }.frame(height: 250).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 10))
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(tones.hair)) }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("The launcher in \(theme.name), \(dark ? "dark" : "light"), with \(draft.rows) results")
  }
}

/// What is behind a drawn launcher: the theme's own scene, or its colours until that is there.
struct Scenery: View {
  /// Shots draws off screen, where nothing live appears.
  static var still = false
  let theme: Theme
  let dark: Bool
  var body: some View {
    let tones = Tones.of(theme, dark: dark)
    ZStack {
      LinearGradient(
        colors: theme.dark == nil
          ? (dark ? [Color(NSColor(hex: 0x1d2b4d)), Color(NSColor(hex: 0x0b0f1a))] : [Color(NSColor(hex: 0xa9c4ee)), Color(NSColor(hex: 0xe6edf8))])
          : [Color(tones.ground), tones.light.opacity(dark ? 0.55 : 0.35)], startPoint: .top, endPoint: .bottom)
        .background(Color(tones.ground))
      if let still = SceneStills.shared.image(theme, dark) {
        GeometryReader { Image(nsImage: still).resizable().scaledToFill().frame(width: $0.size.width, height: $0.size.height).clipped() }
      }
    }
  }
}
private struct LiveScene: NSViewRepresentable {
  let dark: Bool
  func makeNSView(context: Context) -> SceneView { SceneView(.preview) }
  func updateNSView(_ view: SceneView, context: Context) { view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }
}

/// A still of each theme's scene. Foray's own come with it, from scripts/theme-icons. Anyone else's is drawn when it is
/// first wanted, one after another and away from the main thread, because the first can take most of a second.
final class SceneStills: ObservableObject {
  static let shared = SceneStills()
  static func state(_ dark: Bool) -> SceneState {
    var state = SceneState()
    (state.dark, state.time, state.hour, state.size, state.scale) = (dark, 6, 21, CGSize(width: 420, height: 260), 1)
    return state
  }
  @Published private var made = [String: NSImage]()
  private var bundled = [String: NSImage](), asked = Set<String>(), round = 0
  private let queue = DispatchQueue(label: "Foray.stills", qos: .userInitiated)

  private init() {
    // A folder may have been edited, or the accent colour changed, which Classic follows: draw what is true now
    for name in [Theme.listChanged, NSColor.systemColorsDidChangeNotification] {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.round += 1
        self?.asked = []
        self?.made = [:]
      }
    }
  }
  func image(_ theme: Theme, _ dark: Bool) -> NSImage? {
    let name = "\(theme.id)-\(dark ? "dark" : "light")"
    if let hit = bundled[name] ?? made[name] { return hit }
    // A scene that looks the same by day has only the dark one
    if let file = Theme.resource("ThemeIcons/\(name).jpg") ?? Theme.resource("ThemeIcons/\(theme.id)-dark.jpg"), let image = NSImage(contentsOf: file) {
      bundled[name] = image
      return image
    }
    guard let make = theme.scene, let device = SceneView.device, asked.insert(name).inserted else { return nil }
    ThemeFonts.load()
    let round = round
    queue.async { [weak self] in
      guard let scene = try? make(device), let picture = SceneView.picture(theme, Self.state(dark), scene: scene) else { return }
      DispatchQueue.main.async {
        if self?.round == round { self?.made[name] = NSImage(cgImage: picture, size: .zero) }
      }
    }
    return nil
  }
}

/// The launcher, drawn small: the theme's real colours, shapes, rim and mark, with made-up results.
struct LauncherDrawing: View {
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var plain
  let theme: Theme
  let dark: Bool
  let rows: Int
  /// In launcher points, before `scale`.
  let width, scale: CGFloat
  /// Dark gloss, with this much black.
  var scrim: Int?
  private static let list: [(String, String, String)] = [
    ("Team calendar", "Quicklink", "link"), ("Calendar", "Application", "Calendar"), ("Calculator", "Application", "Calculator"),
    ("California trip", "Project", "folder.fill"), ("Notes", "Application", "Notes"), ("Contacts", "Application", "Contacts"),
    ("Music", "Application", "Music"), ("Search Google for “cal”", "Web Search", "magnifyingglass"),
  ]
  private static let icons: [String: NSImage] = Dictionary(uniqueKeysWithValues: list.filter { $0.1 == "Application" }.map {
    ($0.2, rowIcon(NSWorkspace.shared.icon(forFile: "/System/Applications/\($0.2).app")))
  })
  private var height: CGFloat { 48 + 8 + CGFloat(rows) * 38 + 8 + 38 }

  var body: some View {
    let look = theme.look(dark)
    let ink = Color(look?.ink ?? NSColor(white: dark ? 1 : 0, alpha: 0.88)), dim = Color(look?.dim ?? NSColor(white: dark ? 1 : 0, alpha: dark ? 0.6 : 0.62))
    let hair = Color(look?.hair ?? NSColor(white: dark ? 1 : 0, alpha: 0.12)), key = Color(look?.key ?? NSColor(white: dark ? 1 : 0, alpha: 0.1))
    let radius: CGFloat = scrim == nil ? theme.radius : 28
    let solid = plain || contrast == .increased
    // There is no blur behind a drawing, so a clear glass is drawn a little denser than it is
    let tint = look.map { $0.tint.withAlphaComponent(solid ? 1 : max($0.tint.alphaComponent, 0.95)) }
      ?? (scrim.map { NSColor(white: 0, alpha: solid ? 1 : CGFloat($0) / 100) } ?? NSColor(white: dark ? 0.13 : 0.98, alpha: solid ? 1 : theme.glass ? 0.62 : 0.9))
    Canvas { all, _ in
      all.scaleBy(x: scale, y: scale)
      let bounds = CGRect(x: 0, y: 0, width: width, height: height)
      var g = all
      g.clip(to: Path(roundedRect: bounds, cornerRadius: radius, style: .continuous))
      g.fill(Path(bounds), with: .color(Color(tint)))
      if let edge = theme.edge { appKit(g, bounds) { edge($0, dark) } }
      func text(_ s: String, _ size: CGFloat, _ color: Color, _ at: CGPoint, _ anchor: UnitPoint, _ weight: Font.Weight = .regular) {
        g.draw(Text(s).font(.system(size: size, weight: weight)).foregroundColor(color), at: at, anchor: anchor)
      }
      text("cal", 17, ink, CGPoint(x: 18, y: 24), .leading)
      g.fill(Path(CGRect(x: 47, y: 15, width: 1.5, height: 18)), with: .color(Color(look?.accent ?? .controlAccentColor)))
      g.fill(Path(CGRect(x: 0, y: 48, width: width, height: 1)), with: .color(hair))
      for (i, row) in Self.list.prefix(rows).enumerated() {
        let r = CGRect(x: 8, y: 56 + CGFloat(i) * 38, width: width - 16, height: 38)
        if i == 0 {
          let path = Path(roundedRect: r, cornerRadius: scrim == nil ? theme.selectionRadius : 18.5, style: .continuous)
          let colors = look?.selection.map(Color.init) ?? [scrim == nil ? ink.opacity(0.12) : Color(NSColor.controlAccentColor).opacity(0.55)]
          let stops = look?.selectionStops.map { zip(colors, $0).map { Gradient.Stop(color: $0, location: $1.doubleValue) } }
          g.fill(
            path,
            with: .linearGradient(
              stops.map(Gradient.init(stops:)) ?? Gradient(colors: colors), startPoint: r.origin,
              endPoint: stops == nil ? CGPoint(x: r.maxX, y: r.minY) : CGPoint(x: r.minX, y: r.maxY)))
          if let edge = look?.selectionEdge { g.stroke(path, with: .color(Color(edge)), lineWidth: 0.8) }
        }
        let box = CGRect(x: 15, y: r.minY + 8, width: 22, height: 22)
        if let icon = Self.icons[row.2] {
          g.draw(Image(nsImage: icon), in: box)
        } else {
          let color: Color = row.2 == "link" ? .teal : row.2 == "folder.fill" ? .blue : .indigo
          g.fill(Path(roundedRect: box.insetBy(dx: 1, dy: 1), cornerRadius: 5.5), with: .color(color))
          g.draw(Text(Image(systemName: row.2)).font(.system(size: 10, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: box.midX, y: box.midY))
        }
        text(row.0, 13.5, i == 0 ? look?.selectedInk.map(Color.init) ?? ink : ink, CGPoint(x: 46, y: r.midY), .leading, .medium)
        text(row.1, 13, i == 0 ? look?.selectedDim.map(Color.init) ?? dim : dim, CGPoint(x: width - 18, y: r.midY), .trailing)
      }
      let foot = height - 38
      g.fill(Path(CGRect(x: 0, y: foot, width: width, height: 1)), with: .color(hair))
      let mark = CGRect(x: 8, y: foot + 4, width: 30, height: 30)
      if let draw = theme.mark {
        appKit(g, mark) { draw($0, look?.dim ?? .secondaryLabelColor) }
      } else {
        g.draw(Text(Image(systemName: "square.stack.3d.up.fill")).font(.system(size: 12)).foregroundColor(dim), at: CGPoint(x: mark.midX, y: mark.midY))
      }
      var x = width - 14
      for (cap, label) in [("K", ""), ("⌘", "Actions"), ("↩", "Open Link")] {
        g.fill(Path(roundedRect: CGRect(x: x - 22, y: foot + 9, width: 22, height: 20), cornerRadius: 5), with: .color(key))
        text(cap, 12, cap == "↩" ? ink : dim, CGPoint(x: x - 11, y: foot + 19), .center, .medium)
        x -= 25
        if !label.isEmpty {
          text(label, 12, cap == "↩" ? ink : dim, CGPoint(x: x - 4, y: foot + 19), .trailing, .medium)
          x -= label == "Actions" ? 66 : 0
        }
      }
      all.stroke(Path(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius, style: .continuous), with: .color(hair), lineWidth: 1)
    }
    .frame(width: width * scale, height: height * scale)
    .shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 12, y: 6)
  }
  /// The theme's own drawing, which counts up from the bottom as AppKit does.
  private func appKit(_ g: GraphicsContext, _ rect: CGRect, _ draw: @escaping (NSRect) -> Void) {
    g.withCGContext { cg in
      cg.saveGState()
      cg.translateBy(x: rect.minX, y: rect.maxY)
      cg.scaleBy(x: 1, y: -1)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
      draw(NSRect(origin: .zero, size: rect.size))
      NSGraphicsContext.restoreGraphicsState()
      cg.restoreGState()
    }
  }
}
