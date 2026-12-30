import AppKit
import SwiftUI

final class UpdateWindow: NSObject, NSWindowDelegate {
  static let size = NSSize(width: 520, height: 500)
  private static var open: UpdateWindow?
  let window: NSWindow
  private let scene = SceneView(.update)

  static func show() {
    if open == nil { open = UpdateWindow() }
    Updates.shared.opened()
    NSApp.activate(ignoringOtherApps: true)
    open?.window.makeKeyAndOrderFront(nil)
  }
  init(_ updates: Updates = .shared) {
    window = PreferencesWindow(
      contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    super.init()
    window.title = "Update Foray"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.contentView = Fixed(rootView: UpdateView(updates: updates, scene: scene) { [weak window] in window?.close() })
    window.contentMinSize = NSSize(width: 440, height: 420)
    window.setContentSize(Self.size)
    window.center()
  }
  /// A download goes on; the footer tells how it ended.
  func windowWillClose(_ note: Notification) {
    window.contentView = nil
    Self.open = nil
  }
}

/// Fills its window and never sizes it. By itself a hosting view makes the window as tall as its content would like, and
/// text that scrolls would like the whole display.
final class Fixed<Content: View>: NSHostingView<Content> {
  required init(rootView: Content) {
    super.init(rootView: rootView)
    sizingOptions = []
  }
  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

struct UpdateView: View {
  @ObservedObject var updates: Updates
  let scene: SceneView
  var still: CGImage?
  let close: () -> Void
  @State private var told: String?

  var body: some View {
    Dressed {
      VStack(spacing: 0) {
        SceneTop(scene: scene, height: 200, still: still)
        VStack(alignment: .leading, spacing: 10) { words }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 36).padding(.top, 12)
        HStack(spacing: 8) { Spacer(); buttons }.padding(.horizontal, 36).padding(.bottom, 22)
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .onChange(of: updates.phase, initial: true) { old, new in follow(old, new) }
  }
  /// The picture shows the real download, and goes back when it fails.
  private func follow(_ old: Updates.Phase, _ new: Updates.Phase) {
    // A scene that spells things spells the new version
    if let version = updates.news?.version, version != told {
      told = version
      scene.happen(version)
    }
    switch new {
    case .getting(let part): scene.go(to: part)
    case .checking: scene.go(to: 1)
    case .installed:
      // Last Light's star is out at 1 and comes home with the new version; the others are home at 1
      scene.go(to: Theme.current.id == Theme.lastLight.id ? 0 : 1)
      scene.happen()
    default: scene.go(to: 0)
    }
  }

  @ViewBuilder private var words: some View {
    switch updates.phase {
    case .looking:
      Heading("Looking for a new version", size: 25)
      Quiet("You have \(updates.current).")
    case .newest:
      Heading("You have the newest version", size: 25)
      Quiet("Foray \(updates.current)")
      Card {
        Choice(title: "Look for new versions once a day", detail: Updates.promise, on: Binding(get: { updates.consent }, set: { updates.consent = $0 }))
      }.padding(.top, 6)
    case .idle:
      if let news = updates.news {
        Heading("Foray \(news.version) is ready", size: 25)
        Quiet("You have \(updates.current). Settings and permissions stay as they are.")
        ScrollView {
          Text(news.notes.isEmpty ? "This release came without notes." : news.notes).font(.system(size: 13)).lineSpacing(4).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
        }
      }
    case .getting(let part): progress(part)
    case .checking: progress(1)
    case .installed(let why):
      Heading("The new version is installed", size: 25)
      Quiet(why)
    case .failed(let why, let looking):
      Heading(looking ? "Foray could not look" : "The update did not go through", size: 25)
      Quiet(why)
      Quiet("You still have \(updates.current), and it works as before.")
    }
  }
  @ViewBuilder private func progress(_ part: Double) -> some View {
    let percent = Int(part * 100)
    HStack(alignment: .firstTextBaseline) {
      Heading(part < 1 ? "Downloading \(updates.news?.version ?? "")" : "Checking the download", size: 25)
      Spacer()
      if part < 1 { Text("\(percent)%").font(.system(size: 15, weight: .medium).monospacedDigit()) }
    }
    ProgressBar(part: part).accessibilityElement().accessibilityLabel("Download").accessibilityValue("\(percent) percent")
    Quiet(part < 1 ? "You can keep using Foray. It relaunches once the download has been checked." : "It has to be signed by the same hand as this one.")
  }

  @ViewBuilder private var buttons: some View {
    switch updates.phase {
    case .idle where updates.news != nil:
      Button("Later", action: close).buttonStyle(.dressed).keyboardShortcut(.cancelAction)
      Button(updates.manual ? "Open the download page" : "Update and relaunch") { updates.install() }
        .buttonStyle(.dressedMain).keyboardShortcut(.defaultAction)
    case .failed(_, let looking):
      if !looking, let news = updates.news { Button("Open the download page") { NSWorkspace.shared.open(news.page) }.buttonStyle(.dressedText) }
      Button("Later", action: close).buttonStyle(.dressed).keyboardShortcut(.cancelAction)
      Button("Try again") { updates.retry(looking: looking) }.buttonStyle(.dressedMain).keyboardShortcut(.defaultAction)
    case .installed:
      Button("Relaunch now") { updates.leave() }.buttonStyle(.dressedMain).keyboardShortcut(.defaultAction)
    case .getting, .checking:
      Button("Hide", action: close).buttonStyle(.dressed).keyboardShortcut(.cancelAction)
    default:
      Button("Close", action: close).buttonStyle(.dressed).keyboardShortcut(.cancelAction)
    }
  }
}

private struct ProgressBar: View {
  let part: Double
  @Environment(\.dress) private var dress
  var body: some View {
    GeometryReader { box in
      Capsule().fill(Color(nsColor: dress.key))
      Capsule().fill(Color(nsColor: dress.good)).frame(width: max(4, box.size.width * part))
    }.frame(height: 4)
  }
}

/// "Foray 1.2.0 is ready" at the left of the launcher's footer. Gives way to the keys of the marked row: with no room
/// for the words, only the dot stays.
final class FooterNews: NSButton {
  private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
  private var line: (text: String, new: Bool)?
  private var short = false

  init() {
    super.init(frame: NSRect(x: 44, y: 6, width: 0, height: 28))
    title = ""
    isBordered = false
    isHidden = true
  }
  required init?(coder: NSCoder) { fatalError() }

  func refresh() { line = Updates.shared.line; isHidden = line == nil }
  /// Called for every key typed, so it measures only when there is news.
  func fit(beside footer: FooterLabel) {
    guard let line else { return }
    let words = ceil((line.text as NSString).size(withAttributes: [.font: Self.font]).width)
    let room = footer.frame.width - footer.text.size().width - 24
    short = words + 16 > room
    frame.size.width = short ? 16 : words + 16
    isEnabled = line.new
    toolTip = line.new ? line.text + ". See what changed" : line.text
    setAccessibilityLabel(toolTip)
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let line else { return }
    if line.new {
      // Amber: news is a warm light in every theme, also where the accent is the blue of everything else
      (Theme.current.dark == nil ? NSColor.controlAccentColor : NSColor(hex: 0xffb347)).setFill()
      NSBezierPath(ovalIn: NSRect(x: 2, y: bounds.midY - 3, width: 6, height: 6)).fill()
    }
    guard !short else { return }
    let text = line.text as NSString, look: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: line.new ? Ink.text : Ink.detail]
    text.draw(at: NSPoint(x: line.new ? 14 : 2, y: bounds.midY - text.size(withAttributes: look).height / 2), withAttributes: look)
  }
}
