import AppKit
import Catalog

/// The icon of a row that isn't an app: Foray's own for what belongs to Foray, and for the rest a tile in the proportions
/// of Apple's. The colour says what kind of thing it is, the sign says which one:
///   gray    the Mac              red     closes or deletes something
///   brown   keeps it awake       orange  time and evening light
///   pink    media                purple  windows
///   green   meetings
///   blue    folders and files    teal    links        indigo  searches        dark  agents
/// Web links never fetch a site's icon.
enum Icons {
  static func image(for item: Command, ext: String) -> NSImage {
    let t = item.target
    if [Updates.target, FirstRun.target, settingsTarget].contains(t), let foray { return foray }
    if t.hasPrefix(copyTargetPrefix) { return item.name.hasPrefix("= ") ? tile("equal", .systemGray) : character(String(t.dropFirst(copyTargetPrefix.count))) }
    if t.hasPrefix("https://") { return item.template ? tile("magnifyingglass", .systemIndigo) : tile("link", .systemTeal) }
    if t.hasPrefix(urlTargetPrefix) { return tile("globe", .systemTeal) }
    if t.hasPrefix(searchTargetPrefix) { return tile("magnifyingglass", .systemIndigo) }
    if t.hasPrefix(agentTargetPrefix) { return tile("terminal.fill", NSColor(hex: 0x3a3a40)) }
    if t.hasPrefix(themeTargetPrefix) { return tile("paintpalette.fill", .systemPink) }
    if let own = Addons.of(t)?.icon(t) { return tile(own.sign, own.color) }
    if t.hasPrefix(meetingTargetPrefix) { return tile("video.fill", .systemGreen) }
    if t.hasPrefix(snippetTargetPrefix) { return tile("text.quote", .systemBlue) }
    if t.hasPrefix(askTargetPrefix) { return tile("questionmark.bubble.fill", NSColor(hex: 0x3a3a40)) }
    if t.hasPrefix(timerTargetPrefix) { return tile("timer", .systemOrange) }
    if t.hasPrefix(processTargetPrefix) { return tile("cpu.fill", .systemGray) }
    if t.hasPrefix(settingsPanePrefix) {
      let (sign, color) = panes[String(t.dropFirst(settingsPanePrefix.count))] ?? ("gearshape.fill", .systemGray)
      return tile(sign, color)
    }
    if t == Files.offer { return tile("doc.text.magnifyingglass", .systemBlue) }
    if t.hasPrefix(actionTargetPrefix) { return action(String(t.dropFirst(actionTargetPrefix.count))) }
    if item.name == "Screenshots", t.hasPrefix("/") { return tile("camera.viewfinder", .systemBlue) }
    if let sign = places[t] { return tile(sign, .systemBlue) }
    switch ext {
    case "": return tile("folder.fill", .systemBlue)
    case "json", "html", "htm", "swift", "py": return tile("chevron.left.forwardslash.chevron.right", .systemOrange)
    case "md", "markdown", "txt", "mdx": return tile("text.alignleft", .systemBlue)
    case "jpg", "jpeg", "png", "heic", "gif": return tile("photo.fill", .systemPink)
    case "pdf": return tile("doc.richtext.fill", .systemRed)
    default: return tile("doc.fill", .systemCyan)
    }
  }
  /// Until an app's own icon has been read.
  static var app: NSImage { tile("square.grid.2x2.fill", purple) }

  static let signs: [String: (String, NSColor)] = [
    "lock": ("lock.fill", .systemGray), "sleep": ("moon.fill", .systemGray), "displayoff": ("display", .systemGray),
    "darkmode": ("circle.lefthalf.filled", .systemGray), "eject": ("eject.fill", .systemGray), "hiddenfiles": ("eye.fill", .systemGray),
    "hideothers": ("square.on.square.dashed", .systemGray),
    "restart": ("arrow.clockwise", .systemRed), "shutdown": ("power", .systemRed), "logout": ("rectangle.portrait.and.arrow.right", .systemRed),
    "emptytrash": ("trash.fill", .systemRed), "quitall": ("xmark", .systemRed),
    "meeting": ("video.fill", .systemGreen), "screensaver": ("sparkles.tv.fill", .systemGray),
    "volumeup": ("speaker.plus.fill", .systemGray), "volumedown": ("speaker.minus.fill", .systemGray), "volume": ("speaker.wave.2.fill", .systemGray),
    "mute": ("speaker.slash.fill", .systemGray), "micmute": ("mic.slash.fill", .systemGray),
    "output": ("hifispeaker.fill", .systemGray), "input": ("mic.fill", .systemGray),
    "brightnessup": ("sun.max", .systemGray), "brightnessdown": ("sun.min", .systemGray), "brightness": ("sun.min.fill", .systemGray),
    "autobrightness": ("sun.righthalf.filled", .systemGray), "truetone": ("circle.hexagongrid.fill", .systemGray),
    "keyslightup": ("light.max", .systemGray), "keyslightdown": ("light.min", .systemGray), "keyslight": ("keyboard.fill", .systemGray),
    "wifi": ("wifi", .systemGray), "bluetooth": ("dot.radiowaves.left.and.right", .systemGray),
    "nightshift": ("sunset.fill", .systemOrange),
    "caffeinate": ("cup.and.saucer.fill", .systemBrown), "lidawake": ("laptopcomputer", .systemBrown), "keepdisplay": ("sun.max.fill", .systemBrown),
    "media:play": ("playpause.fill", .systemPink), "media:next": ("forward.fill", .systemPink), "media:previous": ("backward.fill", .systemPink),
  ]
  private static func action(_ id: String) -> NSImage {
    if id.hasPrefix("window:") { return layout(String(id.dropFirst(7))) }
    // "caffeinate:90" is caffeinate for 90 minutes
    let (sign, color) = signs[id] ?? signs[String(id.prefix { $0 != ":" })] ?? Addons.all.lazy.compactMap { $0.signs[id] }.first ?? ("command", .systemGray)
    return tile(sign, color)
  }
  /// The pages of System Settings that come without an icon to read.
  static let panes: [String: (String, NSColor)] = [
    "com.apple.Battery-Settings.extension": ("battery.100percent", .systemGreen),
    "com.apple.Time-Machine-Settings.extension": ("clock.arrow.circlepath", .systemGreen),
    "com.apple.Siri-Settings.extension": ("waveform", .systemIndigo), "com.apple.Spotlight-Settings.extension": ("magnifyingglass", .systemGray),
    "com.apple.Family-Settings.extension": ("person.3.fill", .systemBlue), "com.apple.WalletSettingsExtension": ("creditcard.fill", NSColor(hex: 0x3a3a40)),
    "com.apple.Game-Center-Settings.extension": ("trophy.fill", .systemGray), "com.apple.HeadphoneSettings": ("headphones", .systemGray),
  ]
  /// Quieter than the system's purple, of which there would be a lot.
  private static let purple = NSColor(hex: 0x8b63ea)
  static let places: [String: String] = {
    let home = NSHomeDirectory()
    return [
      home: "house.fill", home + "/Desktop": "menubar.dock.rectangle", home + "/Documents": "doc.fill", "/Applications": "square.grid.2x2.fill",
      home + "/Library/Mobile Documents/com~apple~CloudDocs": "icloud.fill", home + "/.Trash": "trash.fill", home + "/Library": "books.vertical.fill",
      home + "/Downloads": "arrow.down",
    ]
  }()

  /// Where a window goes, as a part of the display: x, y from the top, width, height.
  static func part(_ layout: String) -> CGRect? {
    let third = 1.0 / 3
    let parts: [String: (Double, Double, Double, Double)] = [
      "left_half": (0, 0, 0.5, 1), "right_half": (0.5, 0, 0.5, 1), "top_half": (0, 0, 1, 0.5), "bottom_half": (0, 0.5, 1, 0.5),
      "left_third": (0, 0, third, 1), "center_third": (third, 0, third, 1), "right_third": (2 * third, 0, third, 1),
      "left_two_thirds": (0, 0, 2 * third, 1), "right_two_thirds": (third, 0, 2 * third, 1),
      "top_left_quarter": (0, 0, 0.5, 0.5), "top_right_quarter": (0.5, 0, 0.5, 0.5),
      "bottom_left_quarter": (0, 0.5, 0.5, 0.5), "bottom_right_quarter": (0.5, 0.5, 0.5, 0.5),
      "first_fourth": (0, 0, 0.25, 1), "second_fourth": (0.25, 0, 0.25, 1), "third_fourth": (0.5, 0, 0.25, 1), "last_fourth": (0.75, 0, 0.25, 1),
      "maximize": (0, 0, 1, 1), "center": (0.2, 0.2, 0.6, 0.6), "reasonable_size": (0.12, 0.12, 0.76, 0.76),
    ]
    return parts[layout].map { CGRect(x: $0.0, y: $0.1, width: $0.2, height: $0.3) }
  }
  private static func layout(_ id: String) -> NSImage {
    let others = ["undo": "arrow.uturn.backward", "send_left": "arrow.left", "send_right": "arrow.right"]
    guard let part = part(id) else { return tile(others[id] ?? "macwindow", purple) }
    return drawn("window:" + id, purple) { box in
      let screen = NSRect(x: box.midX - 6, y: box.midY - 4.5, width: 12, height: 9)
      NSColor.white.setStroke()
      let edge = NSBezierPath(roundedRect: screen, xRadius: 1.8, yRadius: 1.8)
      edge.lineWidth = 1
      edge.stroke()
      let room = screen.insetBy(dx: 1.5, dy: 1.5)
      NSColor.white.setFill()
      NSBezierPath(roundedRect: NSRect(
        x: room.minX + part.minX * room.width, y: room.maxY - part.maxY * room.height, width: part.width * room.width, height: part.height * room.height), xRadius: 0.6, yRadius: 0.6).fill()
    }
  }

  // MARK: Drawing

  private static let side: CGFloat = 22
  private static let kept: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 160; return c }()

  private static let foray: NSImage? = Theme.resource("Foray.icns").flatMap(NSImage.init(contentsOf:)).map { rowIcon($0) }

  /// The character itself, as large as an icon.
  private static func character(_ text: String) -> NSImage {
    let key = "character:" + text as NSString
    if let hit = kept.object(forKey: key) { return hit }
    let made = NSImage(size: NSSize(width: side, height: side), flipped: false) { box in
      var size: CGFloat = 17
      func words() -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: Ink.text]) }
      while words().size().width > side, size > 6 { size -= 1 }
      let room = words().size()
      words().draw(at: NSPoint(x: box.midX - room.width / 2, y: box.midY - room.height / 2))
      return true
    }
    kept.setObject(made, forKey: key)
    return made
  }
  static func tile(_ sign: String, _ color: NSColor) -> NSImage {
    drawn(sign, color) { box in
      func glyph(_ size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: sign, accessibilityDescription: nil)?
          .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [.white])))
      }
      // Wide signs are set smaller, so all weigh about the same
      var size: CGFloat = 10.5
      while let g = glyph(size), g.size.width > 14 || g.size.height > 13.5, size > 6 { size -= 0.5 }
      guard let g = glyph(size) else { return }
      g.draw(in: NSRect(x: box.midX - g.size.width / 2, y: box.midY - g.size.height / 2, width: g.size.width, height: g.size.height))
    }
  }
  private static func drawn(_ name: String, _ color: NSColor, _ sign: @escaping (NSRect) -> Void) -> NSImage {
    let key = "\(name) \(color)" as NSString
    if let hit = kept.object(forKey: key) { return hit }
    let made = NSImage(size: NSSize(width: side, height: side), flipped: false) { box in
      let plate = box.insetBy(dx: 1.75, dy: 1.75), shape = NSBezierPath(roundedRect: plate, xRadius: 4.6, yRadius: 4.6)
      NSGradient(starting: color.blended(withFraction: 0.08, of: .white) ?? color, ending: color.blended(withFraction: 0.16, of: .black) ?? color)?.draw(in: shape, angle: -90)
      sign(box)
      return true
    }
    kept.setObject(made, forKey: key)
    return made
  }
}
