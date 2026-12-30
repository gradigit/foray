// swift scripts/make-icon.swift : draws Resources/Foray.icns
import AppKit
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Foray.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px), tile = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
  let shape = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
  NSGradient(starting: NSColor(srgbRed: 0.33, green: 0.72, blue: 1, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.42, blue: 0.96, alpha: 1))!
    .draw(in: shape, angle: -90)
  let line = CTLineCreateWithAttributedString(NSAttributedString(
    string: "⌘", attributes: [.font: NSFont.systemFont(ofSize: s * 0.56, weight: .semibold), .foregroundColor: NSColor.white]))
  let context = NSGraphicsContext.current!.cgContext
  context.textPosition = .zero
  let ink = CTLineGetImageBounds(line, context)       // what is drawn, not the line's box, so it sits in the middle
  context.textPosition = CGPoint(x: s / 2 - ink.midX, y: s / 2 - ink.midY)
  CTLineDraw(line, context)
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
  try! draw(size * scale).write(to: set.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
} }
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/Foray.icns"]
try! p.run(); p.waitUntilExit()
print("Resources/Foray.icns", p.terminationStatus)
