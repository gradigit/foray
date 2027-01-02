import AppKit
import Catalog

/// `Foray --shot <theme> <folder>`: how a theme looks, drawn off screen with made-up rows. Takes no focus.
enum Shots {
  static func take(_ theme: Theme, to folder: URL, _ config: Configuration) throws {
    _ = NSApplication.shared
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    Theme.choose(theme.id)
    func save(_ image: CGImage?, _ name: String) throws {
      guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("no picture:", name) }
      try data.write(to: folder.appendingPathComponent(name + ".png"))
    }
    let a = "/System/Applications/"
    let items = [
      Command("Calendar", a + "Calendar.app"), Command("Calculator", a + "Calculator.app"), Command("Team calendar", "https://calendar.example.com", aliases: ["cal"]),
      Command("Caffeinate", actionTargetPrefix + "caffeinate"), Command("Notes", a + "Notes.app"), Command("California trip", "/tmp/california-trip"),
      Command("Contacts", a + "Contacts.app"), Command("Music", a + "Music.app"),
    ]
    Controls.shared.pretend(["volumeup": "40%", "volumedown": "40%", "mute": "Sound on", "micmute": "Microphone on", "brightnessup": "75%", "brightnessdown": "75%", "autobrightness": "On", "truetone": "On"])
    let controls = Controls.shared.rows
    _ = Emoji.search("")
    let palette = Palette(Catalog(items), [])
    palette.reload(Catalog(items), config.settings)
    for (mode, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      for (name, text) in [("search", "cal"), ("empty", ""), ("themes", "theme"), ("nothing", "zzzz")] {
        try save(palette.picture(typing: text, look), "panel-\(mode)-\(name)")
      }
      palette.reload(Catalog(controls), config.settings)
      for (name, text) in [("controls", "o"), ("korean", "밝기"), ("emoji", ":하트"), ("timer", "타이머 25분 녹차")] { try save(palette.picture(typing: text, look), "panel-\(mode)-\(name)") }
      palette.reload(Catalog(items), config.settings)
    }
    for (name, image) in FirstRunShots.take(theme, Catalog(items)) { try save(image, name) }
    for (name, image) in FirstRunShots.footer(palette) { try save(image, name) }
    if let icon = theme.icon {
      for side in [512, 128, 32, 16] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon(NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        try save(rep.cgImage, "icon-\(side)")
      }
    }
    if theme.scene != nil {  // before Settings, whose cards show these once scripts/theme-icons has kept them
      for dark in [true, false] { try save(SceneView.picture(theme, SceneStills.state(dark)), "card-\(dark ? "dark" : "light")") }
    }
    Scenery.still = true
    for dark in [true, false] {
      let size = NSSize(width: ThemeGalleryView.width, height: ThemeGalleryView.height(theme, short: false))
      try save(FirstRunShots.picture(ThemeGalleryView(theme: theme, dark: dark), size, dark ? .darkAqua : .aqua), "gallery-\(dark ? "dark" : "light")")
    }
    try settings(save)
    guard theme.scene != nil else { return }
    for (name, place) in [("first", SceneState.Place.firstRun), ("update", .update), ("preview", .preview)] {
      for step in [0.0, 0.5, 1] {
        var s = SceneState()
        (s.place, s.progress, s.time, s.text, s.event) = (place, step, 3 + step * 4, step == 0.5 ? "gohstty" : "", step == 0 ? nil : 0.45)
        s.size = place == .preview ? CGSize(width: 480, height: 300) : CGSize(width: 760, height: 300)
        try save(SceneView.picture(theme, s), "scene-\(name)-\(Int(step * 100))")
      }
    }
    var touched = SceneState()
    (touched.place, touched.progress, touched.time, touched.size, touched.pointer) = (.firstRun, 0.5, 5, CGSize(width: 760, height: 300), CGPoint(x: 480, y: 130))
    try save(SceneView.picture(theme, touched), "scene-pointer")
    for hour in [6.5, 12, 18.5, 23] {
      var s = SceneState()
      (s.hour, s.time) = (hour, 4)
      try save(SceneView.picture(theme, s), "scene-hour-\(hour)")
    }
  }
}
