import AppKit
import Catalog
import SwiftUI

/// The first run and the update window for Shots: every step in light and dark, in a window that is never shown.
/// The scene behind them is one still frame.
enum FirstRunShots {
  static func take(_ theme: Theme, _ catalog: Catalog) -> [(String, CGImage?)] {
    var out = [(String, CGImage?)]()
    let host = FirstRun.Host(catalog: { catalog }, shortcut: { "ctrl+option+space" }, use: { _ in }, openLauncher: {})
    let also = "macOS also uses ⌃⌥Space, to switch to the next input source."
    let steps: [(String, (FirstRunModel) -> Void)] = [
      ("1-shortcut", { $0.pose(.shortcut) }),
      ("1-conflict", { $0.pose(.shortcut, note: also) }),
      ("1-choosing", { $0.pose(.shortcut, choosing: true) }),
      ("1-pressed", { $0.pose(.shortcut, hit: true) }),
      ("2-trial", { $0.pose(.trial) }),
      ("2-typo", { $0.pose(.trial, typed: $0.trial.typo?.typed ?? "") }),
      ("2-done", { $0.pose(.trial, typed: $0.trial.typo?.typed ?? ""); $0.trial.query = $0.trial.sum }),
      ("3-permission", { $0.pose(.permission) }),
      ("3-guide", { $0.pose(.permission, guiding: true) }),
      ("3-guide-27.3", { $0.os = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0); $0.pose(.permission, guiding: true) }),
      ("3-allowed", { $0.pose(.permission, allowed: true) }),
      ("4-agent", { $0.pose(.agent) }),
      ("5-done", { $0.pose(.done) }),
    ]
    let notes = "What’s new\n\n• Timers show the time left in the launcher.\n• Korean typed on an English layout finds more apps.\n• A tab no longer opens behind its window."
    let news = Updates.News(version: "1.2.0", notes: notes, page: URL(string: "https://github.com/\(Home.repository)/releases")!)
    let phases: [(String, Updates.Phase, Double)] = [
      ("offer", .idle, 0), ("newest", .newest, 0), ("getting", .getting(0.62), 0.62), ("checking", .checking, 1),
      ("installed", .installed("Foray starts it when you close the launcher."), 1),
      ("failed", .failed("The download could not be verified. Nothing was changed.", looking: false), 0),
    ]
    // One clock for all pictures, and a second of frames for each: a scene remembers what it showed last
    var clock = 4.0
    for (mode, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      func still(_ place: SceneState.Place, _ size: CGSize, _ progress: Double, _ text: String = "") -> CGImage? {
        var s = SceneState()
        (s.place, s.size, s.progress, s.text, s.dark) = (place, size, progress, text, mode == "dark")
        var image: CGImage?
        clock += 10
        for frame in 0...15 {
          let since = Double(frame) * 0.08
          (s.time, s.event) = (clock + since, text.isEmpty ? nil : since)
          image = SceneView.picture(theme, s)
        }
        return image
      }
      for (name, pose) in steps {
        let model = FirstRunModel(host, defaults: UserDefaults(suiteName: "foray-shots")!)
        pose(model)
        let size = model.guiding ? FirstRunWindow.small(model) : FirstRunWindow.size
        let top = still(.firstRun, CGSize(width: size.width, height: model.guiding ? 130 : 320), Double(model.step.rawValue) / 4, model.hit ? MacShortcuts.spoken(model.shortcut) : name.hasPrefix("2-t") && name != "2-typo" ? "" : model.step == .trial ? model.trial.rows.first?.name ?? "" : "")
        out.append(("run-\(mode)-\(name)", picture(FirstRunView(model: model, still: top), size, look, slow: model.step == .trial)))
      }
      for (name, phase, progress) in phases {
        let updates = Updates(defaults: UserDefaults(suiteName: "foray-shots")!, current: "1.1.0") { nil }
        updates.pose(phase, news: news)
        let view = UpdateView(updates: updates, scene: SceneView(.update), still: still(.update, CGSize(width: 520, height: 200), progress, "1.2.0")) {}
        out.append(("update-\(mode)-\(name)", picture(view, UpdateWindow.size, look)))
      }
    }
    UserDefaults().removePersistentDomain(forName: "foray-shots")
    return out
  }

  /// The launcher with news in its footer, beside short and long key hints.
  static func footer(_ palette: Palette) -> [(String, CGImage?)] {
    let updates = Updates.shared, news = Updates.News(version: "1.2.0", notes: "", page: URL(string: "https://github.com")!)
    defer { updates.pose(.idle, news: nil) }
    return [NSAppearance.Name.darkAqua, .aqua].flatMap { look -> [(String, CGImage?)] in
      let mode = look == .aqua ? "light" : "dark"
      updates.pose(.idle, news: news)
      let ready = [("panel-\(mode)-news", palette.picture(typing: "cal", look)), ("panel-\(mode)-news-long", palette.picture(typing: "g slack", look))]
      updates.pose(.idle, news: nil, arrived: "1.2.0")
      return ready + [("panel-\(mode)-updated", palette.picture(typing: "cal", look))]
    }
  }

  static func picture<V: View>(_ view: V, _ size: NSSize, _ look: NSAppearance.Name, slow: Bool = false) -> CGImage? {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: look)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    host.wantsLayer = true
    window.setContentSize(size)
    // Icons arrive from another thread, the first time
    RunLoop.main.run(until: Date().addingTimeInterval(slow ? 0.35 : 0.03))
    host.layoutSubtreeIfNeeded()
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = size
    // SwiftUI splits a view into layers. Drawing the layers leaves out one part and cacheDisplay another, so what is
    // bare ground in the first is taken from the second.
    host.cacheDisplay(in: host.bounds, to: rep)
    let (w, h) = (Int(size.width) * 2, Int(size.height) * 2)
    func canvas() -> CGContext? {
      CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    guard let cached = rep.cgImage, let a = canvas(), let b = canvas(), let layer = host.layer,
      let layers = a.data?.bindMemory(to: UInt32.self, capacity: w * h), let whole = b.data?.bindMemory(to: UInt32.self, capacity: w * h)
    else { return nil }
    a.scaleBy(x: 2, y: 2)
    if layer.contentsAreFlipped() { a.translateBy(x: 0, y: size.height); a.scaleBy(x: 1, y: -1) }
    layer.render(in: a)
    b.draw(cached, in: CGRect(x: 0, y: 0, width: w, height: h))
    let ground = layers[w * h - 1]
    var i = 0
    while i < w * h { if layers[i] == ground { layers[i] = whole[i] }; i += 1 }
    return a.makeImage()
  }
}
