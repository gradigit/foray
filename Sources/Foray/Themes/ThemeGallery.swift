import AppKit
import SwiftUI

/// Everything a theme looks like, at once: its scene on a short trip, the launcher by dark and light, the stops of the
/// first run and an update, the hours of the day if the scene follows them, and its icon.
/// The launcher shows it under itself (Tab on a theme); Settings shows it as a sheet.
struct ThemeGalleryView: View {
  static let width: CGFloat = 750
  /// `short` leaves out the lower strip, for a small display.
  static func height(_ theme: Theme, short: Bool) -> CGFloat { theme.scene == nil ? 300 : short ? 614 : 730 }

  let theme: Theme
  let dark: Bool
  var short = false
  @ObservedObject private var stills = GalleryStills.shared
  private var tones: Tones { Tones.of(theme, dark: dark) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if theme.scene != nil {
        ZStack {
          Color(tones.ground)
          if Scenery.still { tile(.found, nil) } else { Trip(theme: theme, dark: dark) }
        }.frame(height: 206).clipped()
          .mask { LinearGradient(stops: [.init(color: .black, location: 0.84), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
          .accessibilityHidden(true)
      }
      HStack(spacing: 13) {
        if let icon = theme.gallerySymbol { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 46, height: 46).accessibilityHidden(true) }
        VStack(alignment: .leading, spacing: 2) {
          Text(theme.name).font(Font(theme.heading(25, .semibold) as CTFont)).foregroundStyle(Color(tones.ink))
          Text(theme.line).font(.system(size: 13)).foregroundStyle(Color(tones.dim))
        }
        Spacer()
        if let mark = theme.mark {
          Image(nsImage: NSImage(size: NSSize(width: 30, height: 30), flipped: false) { mark($0, tones.dim); return true }).renderingMode(.template)
            .foregroundStyle(Color(tones.dim)).accessibilityHidden(true)
        }
      }.padding(.horizontal, 20).padding(.top, theme.scene == nil ? 18 : 2).padding(.bottom, 14)
      HStack(spacing: 12) {
        ForEach([true, false], id: \.self) { dark in
          ZStack {
            Scenery(theme: theme, dark: dark)
            LauncherDrawing(theme: theme, dark: dark, rows: 4, width: 520, scale: 0.6)
          }.frame(height: 190).frame(maxWidth: .infinity).framed(tones)
        }
      }.padding(.horizontal, 20).accessibilityElement(children: .ignore).accessibilityLabel("The launcher in \(theme.name), dark and light")
      if theme.scene != nil {
        strip([(.start, "Welcome"), (.found, "Found"), (.update, "Updating"), (.home, "Ready")]).padding(.top, 14)
        if !short {
          strip(stills.followsTheDay(theme, dark)
            ? [(.dawn, "Dawn"), (.noon, "Midday"), (.dusk, "Dusk"), (.night, "Night")]
            : [(.quarter, "Setting up"), (.half, "Half way"), (.fetched, "Nearly there"), (.night, "At rest")]).padding(.top, 14)
        }
      }
      Spacer(minLength: 0)
    }
    .frame(width: Self.width, height: Self.height(theme, short: short), alignment: .top)
    .background(Color(tones.ground))
    .environment(\.colorScheme, dark ? .dark : .light)
    .environment(\.tones, tones)
  }

  private func strip(_ tiles: [(GalleryStills.Moment, String)]) -> some View {
    HStack(spacing: 12) {
      ForEach(tiles, id: \.1) { moment, name in
        VStack(alignment: .leading, spacing: 5) {
          tile(moment, 168).frame(height: 82).framed(tones)
          Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(tones.dim))
        }
      }
    }.padding(.horizontal, 20)
  }
  @ViewBuilder private func tile(_ moment: GalleryStills.Moment, _ width: CGFloat?) -> some View {
    GeometryReader { room in
      if let image = stills.image(theme, dark, moment) {
        Image(nsImage: image).resizable().scaledToFill().frame(width: room.size.width, height: room.size.height).clipped()
      } else {
        Color(tones.ground)
      }
    }.frame(maxWidth: width.map { _ in .infinity })
  }
}

private extension View {
  func framed(_ tones: Tones) -> some View {
    clipShape(RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(tones.hair)) }
  }
}

extension Theme {
  /// The icon at a size for the gallery: bundled, or from the theme's folder.
  var gallerySymbol: NSImage? {
    if Theme.custom.contains(where: { $0.id == id }) {
      return icon.map { draw in NSImage(size: NSSize(width: 92, height: 92), flipped: false) { draw($0); return true } }
    }
    return Theme.resource("ThemeIcons/\(id).png").flatMap(NSImage.init(contentsOf:))
  }
}

/// The living scene, once through the first run: out, a word found, and home. Then it rests. A click plays it again.
private struct Trip: NSViewRepresentable {
  let theme: Theme
  let dark: Bool
  func makeNSView(context: Context) -> TripView { TripView() }
  func updateNSView(_ view: TripView, context: Context) {
    view.scene.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    view.show(theme)
  }
  static func dismantleNSView(_ view: TripView, coordinator: ()) { view.stop() }

  final class TripView: NSView {
    let scene = SceneView(.firstRun)
    private var steps = [DispatchWorkItem](), shown: String?
    override init(frame: NSRect) {
      super.init(frame: frame)
      scene.autoresizingMask = [.width, .height]
      addSubview(scene)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { play() }
    func show(_ theme: Theme) {
      scene.fixed = theme
      guard shown != theme.id else { return }
      shown = theme.id
      play()
    }
    func stop() { steps.forEach { $0.cancel() }; steps = [] }
    private func play() {
      stop()
      let plan: [(Double, () -> Void)] = [
        (0, { [scene] in scene.happen(""); scene.go(to: 0) }), (0.5, { [scene] in scene.go(to: 0.25) }),
        (1.5, { [scene] in scene.happen("Foray"); scene.go(to: 0.5) }), (3.6, { [scene] in scene.happen(""); scene.go(to: 0.75) }),
        (4.8, { [scene] in scene.go(to: 1) }), (6, { [scene] in scene.happen() }),
      ]
      for (delay, act) in plan {
        let item = DispatchWorkItem(block: act)
        steps.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
      }
    }
  }
}

/// The gallery's small pictures, drawn one after another away from the main thread, with a scene of their own.
final class GalleryStills: ObservableObject {
  enum Moment: CaseIterable { case start, found, update, home, quarter, half, fetched, dawn, noon, dusk, night }
  static let shared = GalleryStills()
  @Published private var made = [String: [Moment: NSImage]]()
  private var follows = [String: Bool](), asked = Set<String>(), round = 0
  private let queue = DispatchQueue(label: "Foray.gallery", qos: .userInitiated)

  private init() {
    NotificationCenter.default.addObserver(forName: Theme.listChanged, object: nil, queue: .main) { [weak self] _ in self?.forget() }
  }
  /// The pictures are only worth their memory while a gallery is open.
  func forget() { (made, follows, asked) = ([:], [:], []); round += 1 }

  static func state(_ moment: Moment, dark: Bool) -> SceneState {
    var s = SceneState()
    (s.dark, s.size, s.time, s.hour) = (dark, CGSize(width: 340, height: 166), 6, 21)
    func run(_ place: SceneState.Place, _ progress: Double, _ text: String = "", event: Double? = nil) { (s.place, s.progress, s.text, s.event) = (place, progress, text, event) }
    switch moment {
    case .start: run(.firstRun, 0)
    case .found: s.size = CGSize(width: 750, height: 206); run(.firstRun, 0.5, "Foray", event: 1.2)
    case .update: run(.update, 0.55)
    case .home: run(.firstRun, 1, event: 0.5)
    case .quarter: run(.firstRun, 0.25)
    case .half: run(.firstRun, 0.5)
    case .fetched: run(.update, 0.9)
    case .dawn: s.hour = 6.5
    case .noon: s.hour = 12.5
    case .dusk: s.hour = 18.7
    case .night: s.hour = 23
    }
    return s
  }
  func image(_ theme: Theme, _ dark: Bool, _ moment: Moment) -> NSImage? {
    let key = "\(theme.id) \(dark)"
    if let hit = made[key]?[moment] { return hit }
    guard let make = theme.scene, let device = SceneView.device, asked.insert(key).inserted else { return nil }
    ThemeFonts.load()
    let round = round
    func draw() {
      guard let scene = try? make(device) else { return }
      var bytes = [Moment: Data]()
      for moment in Moment.allCases {
        guard let picture = SceneView.picture(theme, Self.state(moment, dark: dark), scene: scene) else { continue }
        if [.noon, .night].contains(moment) { bytes[moment] = picture.dataProvider?.data as Data? }
        let day = bytes.count == 2 ? bytes[.noon] != bytes[.night] : nil
        let keep = { [weak self] in
          guard let self, self.round == round else { return }
          self.made[key, default: [:]][moment] = NSImage(cgImage: picture, size: .zero)
          if let day { self.follows[key] = day }
        }
        if Scenery.still { keep() } else { DispatchQueue.main.async(execute: keep) }
      }
    }
    if Scenery.still { draw(); return made[key]?[moment] }
    queue.async(execute: draw)
    return nil
  }
  func followsTheDay(_ theme: Theme, _ dark: Bool) -> Bool { follows["\(theme.id) \(dark)"] ?? false }
}

/// The gallery under the launcher. It never takes the keyboard: the launcher keeps it, so the arrows go on to the next theme.
final class ThemeGallery {
  private final class Pane: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
  }
  private final class Host: NSHostingView<ThemeGalleryView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  }
  static let gap: CGFloat = 10
  private var pane: Pane?, host: Host?
  var isOpen: Bool { pane != nil }

  /// How tall the gallery and its gap will be on a display with this much room under a launcher `above` tall.
  static func fit(_ theme: Theme, room: CGFloat) -> (height: CGFloat, short: Bool) {
    let full = ThemeGalleryView.height(theme, short: false)
    return full + gap <= room ? (full, false) : (ThemeGalleryView.height(theme, short: true), true)
  }

  func show(_ theme: Theme, under launcher: NSPanel, _ size: (height: CGFloat, short: Bool)) {
    let dark = launcher.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let view = ThemeGalleryView(theme: theme, dark: dark, short: size.short)
    let frame = NSRect(x: launcher.frame.minX, y: launcher.frame.minY - Self.gap - size.height, width: ThemeGalleryView.width, height: size.height)
    if let pane, let host {
      host.rootView = view
      pane.setFrame(frame, display: true)
    } else {
      let pane = Pane(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false), host = Host(rootView: view)
      (pane.level, pane.colorSpace, pane.animationBehavior) = (launcher.level, .sRGB, .none)
      pane.collectionBehavior = launcher.collectionBehavior
      (pane.isOpaque, pane.backgroundColor, pane.hasShadow, pane.hidesOnDeactivate) = (false, .clear, true, false)
      host.sizingOptions = []
      host.wantsLayer = true
      host.layer?.masksToBounds = true
      host.layer?.cornerCurve = .continuous
      pane.contentView = host
      (self.pane, self.host) = (pane, host)
      launcher.addChildWindow(pane, ordered: .below)
      if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        pane.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; pane.animator().alphaValue = 1 }
      }
    }
    host?.layer?.cornerRadius = theme.radius
    pane?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    pane?.invalidateShadow()
  }
  func close() {
    guard let pane else { return }
    pane.parent?.removeChildWindow(pane)
    pane.orderOut(nil)
    (self.pane, host) = (nil, nil)
    GalleryStills.shared.forget()
  }
}
