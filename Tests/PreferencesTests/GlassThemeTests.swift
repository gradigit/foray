import AppKit
import Metal
import XCTest

@testable import Foray

final class GlassThemeTests: XCTestCase {
  private typealias RGB = SIMD3<Double>
  private func parts(_ c: NSColor) -> (RGB, Double) {
    let c = c.usingColorSpace(.sRGB)!
    return (RGB(c.redComponent, c.greenComponent, c.blueComponent), c.alphaComponent)
  }
  private func over(_ top: NSColor, _ under: RGB) -> RGB { let (c, a) = parts(top); return c * a + under * (1 - a) }
  private func luminance(_ c: RGB) -> Double {
    func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
  }
  private func contrast(_ text: NSColor, _ ground: RGB) -> Double {
    let a = luminance(over(text, ground)), b = luminance(ground)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }

  func testTextReadsOnAnyDesktop() {
    for (name, look) in [("dark", Theme.glass.dark!), ("light", Theme.glass.light!)] {
      for desktop in [0.0, 1] {
        let tint = over(look.tint, RGB(repeating: desktop))
        let foot = over(NSColor(hex: name == "dark" ? 0x96b4ff : 0x143282, 0.045), tint)
        // The search words sit 30 points down, where the sheen is about 0.03.
        let head = over(NSColor(hex: 0xffffff, name == "dark" ? 0.03 : 0.4), tint)
        var grounds = [(tint, look.ink, look.dim), (foot, look.ink, look.dim), (head, look.ink, look.dim)]
        for c in look.selection.dropFirst().dropLast() { grounds.append((over(c, tint), look.selectedInk ?? look.ink, look.selectedDim ?? look.dim)) }
        for (i, (ground, ink, dim)) in grounds.enumerated() {
          for (kind, text) in [("ink", ink), ("dim", dim)] {
            let c = contrast(text, ground)
            print(String(format: "%@ desktop %.0f ground %d %@ %.2f", name, desktop, i, kind, c))
            XCTAssertGreaterThanOrEqual(c, 4.5, "\(name) \(desktop) \(i) \(kind)")
          }
        }
      }
    }
  }

  func testHeadingFontIsTheOneNamed() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Fonts/ForayGlassDisplay.ttf").standardized
    let fonts = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor]
    let font = CTFontCreateWithFontDescriptor(try XCTUnwrap(fonts?.first), 32, nil)
    XCTAssertEqual(CTFontCopyPostScriptName(font) as String, Theme.glass.brandFont)
    var glyphs = [CGGlyph](repeating: 0, count: 16)
    XCTAssertTrue(CTFontGetGlyphsForCharacters(font, Array("Out & back, ’“”–".utf16), &glyphs, 16))
  }

  func testRestsWhenNothingChanges() throws {
    let device = try graphics()
    let scene = try GlassScene(device)
    var s = SceneState()
    (s.place, s.time) = (.preview, 5)
    XCTAssertTrue(scene.moves(s))
    s.time = 100
    XCTAssertFalse(scene.moves(s))
    s.event = 0.2
    XCTAssertTrue(scene.moves(s))
    (s.place, s.event) = (.update, 5)
    XCTAssertFalse(scene.moves(s))
  }

  /// GLASS_SHOTS=<folder> also saves pictures and prints what a frame costs.
  func testCost() throws {
    guard let folder = ProcessInfo.processInfo.environment["GLASS_SHOTS"] else { throw XCTSkip("set GLASS_SHOTS") }
    let device = try graphics(), queue = device.makeCommandQueue()!
    func ms(_ t: CFTimeInterval) -> String { String(format: "%.2f ms", t * 1000) }
    var t = CACurrentMediaTime()
    let scene = try GlassScene(device)
    print("compile", ms(CACurrentMediaTime() - t))
    for (w, h) in [(760, 300), (920, 580)] {
      var s = SceneState()
      (s.place, s.size, s.progress, s.pointer) = (.firstRun, CGSize(width: w, height: h), 1, CGPoint(x: 300, y: 60))
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w * 2, height: h * 2, mipmapped: false)
      d.usage = [.renderTarget, .shaderRead]
      let target = device.makeTexture(descriptor: d)!, before = device.currentAllocatedSize
      var gpu = [Double](), cpu = [Double]()
      for i in 0..<120 {
        (s.time, s.event) = (Double(i) / 60, Double(i) / 90)
        t = CACurrentMediaTime()
        let commands = queue.makeCommandBuffer()!
        scene.draw(s, into: target, with: commands)
        commands.commit()
        cpu.append(CACurrentMediaTime() - t)
        commands.waitUntilCompleted()
        gpu.append(commands.gpuEndTime - commands.gpuStartTime)
        if i == 0 { print(w, h, "first frame", ms(CACurrentMediaTime() - t)) }
        usleep(12000)
      }
      gpu.sort(); cpu.sort()
      print(w, h, "gpu median", ms(gpu[60]), "95%", ms(gpu[114]), "best", ms(gpu[0]), "cpu", ms(cpu[60]), "textures MB", Double(device.currentAllocatedSize - before) / 1e6)
    }
    for px in [16, 32, 64, 256, 512, 1024] {
      t = CACurrentMediaTime()
      XCTAssertNotNil(GlassIcon.image(px, points: CGFloat(px) / 2))
      print("icon", px, ms(CACurrentMediaTime() - t))
    }
    func save(_ image: CGImage?, _ name: String) throws {
      try NSBitmapImageRep(cgImage: XCTUnwrap(image)).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    for (name, place, dark, progress, pointer, event) in [
      ("day-first", SceneState.Place.firstRun, false, 0.6, CGPoint?.none, 0.4), ("day-update", .update, false, 0.6, nil, nil),
      ("night-pointer", .firstRun, true, 0.6, CGPoint(x: 300, y: 50), nil), ("night-rest", .firstRun, true, 0.6, nil, nil),
    ] as [(String, SceneState.Place, Bool, Double, CGPoint?, Double?)] {
      var s = SceneState()
      (s.place, s.dark, s.progress, s.pointer, s.event, s.time) = (place, dark, progress, pointer, event, 5)
      s.size = CGSize(width: 760, height: 300)
      for _ in 0..<30 { _ = SceneView.picture(.glass, s); usleep(10000) }
      try save(SceneView.picture(.glass, s), name)
    }
    for dark in [true, false] {  // what the launcher's still parts cost each time it changes height
      let c = CGContext(
        data: nil, width: 1500, height: 948, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
      c.scaleBy(x: 2, y: 2)
      NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
      var each = [Double]()
      for _ in 0..<40 { t = CACurrentMediaTime(); GlassEdge.draw(NSRect(x: 0, y: 0, width: 750, height: 474), dark); each.append(CACurrentMediaTime() - t) }
      print("edge", dark, ms(each.sorted()[20]))
    }
  }
}
