import AppKit

/// The footer's keys: "↩ Play · ⇥ Open · esc Back" becomes labels with small keys, like the ⌘ K beside Actions.
/// The Return action comes last, because the panel draws its ↩ key right after the text.
enum KeyHints {
  static func parts(_ hint: String) -> [(key: String, label: String)] {
    hint.components(separatedBy: " · ").compactMap { part in
      guard let space = part.firstIndex(of: " ") else { return nil }
      return (String(part[..<space]), part[part.index(after: space)...].trimmingCharacters(in: .whitespaces))
    }
  }
  static func name(_ key: String) -> String {
    switch key {
    case "⇥": "Tab"
    case "esc": "Esc"
    case "↑↓": "↑ ↓"
    default: key.map(String.init).joined(separator: " ")
    }
  }
  static func spoken(_ hint: String) -> String {
    parts(hint).map { "\($0.label): \(name($0.key))" }.joined(separator: ", ")
  }

  private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
  private static func style() -> NSParagraphStyle {
    let p = NSMutableParagraphStyle()
    p.alignment = .right
    p.lineBreakMode = .byTruncatingHead
    return p
  }
  static func plain(_ text: String, _ color: NSColor = Ink.text) -> NSAttributedString {
    NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style()])
  }
  static func text(_ hint: String) -> NSAttributedString {
    let all = parts(hint), out = NSMutableAttributedString()
    for part in all where part.key != "↩" {
      out.append(plain(part.label + "\u{2009}\u{2009}", Ink.detail))
      let key = NSTextAttachment(), image = image(name(part.key))
      key.image = image
      key.bounds = NSRect(x: 0, y: -5, width: image.size.width, height: image.size.height)
      out.append(NSAttributedString(attachment: key))
      out.append(plain("     "))
    }
    if let main = all.first(where: { $0.key == "↩" }) {
      out.append(plain(main.label))
    } else if out.length > 0 {
      out.deleteCharacters(in: NSRange(location: out.length - 5, length: 5))
    }
    out.addAttribute(.paragraphStyle, value: style(), range: NSRange(location: 0, length: out.length))
    return out
  }

  static func forget() { images = [:] }
  private static var images: [String: NSImage] = [:]
  private static func image(_ key: String) -> NSImage {
    if let hit = images[key] { return hit }
    let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    let size = (key as NSString).size(withAttributes: [.font: font])
    let box = NSSize(width: max(20, ceil(size.width) + 11), height: 19)
    // Drawn when shown, so it follows light and dark
    let made = NSImage(size: box, flipped: false) { rect in
      Ink.key.setFill()
      NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
      (key as NSString).draw(
        at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2),
        withAttributes: [.font: font, .foregroundColor: Ink.text])
      return true
    }
    images[key] = made
    return made
  }
}

/// Lets the pointer through, so the panel can still be dragged by its footer.
final class FooterLabel: NSView {
  private let words = Still()
  /// `key` names the text's look, so one seen before isn't drawn again.
  private var key = ""
  private(set) var text = NSAttributedString()
  func show(_ key: String, _ text: NSAttributedString) {
    (self.key, self.text) = (key, text)
    setAccessibilityLabel(text.string)
    needsDisplay = true
  }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    layer?.addSublayer(words)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var wantsUpdateLayer: Bool { true }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
  override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }
  override func updateLayer() {
    let appearance = effectiveAppearance, place = Pictures.Place(scale: window?.backingScaleFactor ?? 2, look: appearance.name.rawValue, appearance: appearance)
    let made = Pictures.words("f" + key, place, most: bounds.width, height: bounds.height, right: true, styled: true) { text }
    words.contentsScale = place.scale
    words.contents = made?.image
    // A text field sets its line by the baseline, and small keys make the line taller
    let y: CGFloat = text.containsAttachments(in: NSRange(location: 0, length: text.length)) ? 1 : -1
    words.frame = CGRect(origin: CGPoint(x: bounds.width - (made?.size.width ?? 0), y: y), size: made?.size ?? .zero)
  }
}
