import AppKit
import Metal

/// Themes made of files, so anyone's coding agent can write one: a folder with a theme.json and, if wanted, scene.metal,
/// icon.png, mark.svg and a font. The guide is .claude/skills/foray-theme/SKILL.md, copied beside them as AGENTS.md.
/// They come from the app's own Resources/Themes and from the person's Settings/Themes, and reload when saved.
extension Theme {
  static let folder = Home.settings.appendingPathComponent("Themes", isDirectory: true)
  static var agentLine: String { "Design a Foray theme for me. Read \(folder.appendingPathComponent("AGENTS.md").path) first. I want: " }

  struct Files: Decodable {
    struct Colours: Decodable {
      let tint, ink, dim, hair, key, accent: String
      let selection: [String]
      let selectionEdge, selectedInk, selectedDim, selectionGlow, sheen: String?
      let rim: [String]?
      let selectionVertical: Bool?
    }
    let name, line: String
    let author: String?
    let dark, light: Colours
    let radius, selectionRadius, restAfter: Double?
    static let keys: Set = ["name", "line", "author", "dark", "light", "radius", "selectionRadius", "restAfter"]
    static let colourKeys: Set = [
      "tint", "ink", "dim", "hair", "key", "accent", "selection", "selectionEdge", "selectedInk", "selectedDim", "selectionGlow", "sheen", "rim", "selectionVertical",
    ]
  }

  /// Reads one folder. Throws what is wrong in words an agent can act on.
  init(folder: URL) throws {
    let id = folder.lastPathComponent
    guard id.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil else {
      throw Failure("The folder name \"\(id)\" is the theme's id: use a-z, 0-9 and hyphens.")
    }
    func file(_ name: String, most: Int) throws -> URL? {
      let url = folder.appendingPathComponent(name)
      guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
      guard size <= most else { throw Failure("\(name) is \(size / 1024) KB. The most is \(most / 1024) KB.") }
      return url
    }
    guard let json = try file("theme.json", most: 64 << 10) else { throw Failure("theme.json is missing.") }
    let files: Files
    do { files = try JSONDecoder().decode(Files.self, from: Data(contentsOf: json)) } catch let e as DecodingError { throw Failure("theme.json: " + Self.plain(e)) }
    let dark = try Look(files.dark, "dark"), light = try Look(files.light, "light")
    self.init(id: id, name: files.name, line: files.line, dark: dark, light: light)
    radius = min(28, max(6, files.radius ?? 16))
    selectionRadius = min(19, max(0, files.selectionRadius ?? 11))
    let rims = try [files.dark, files.light].map { ($0.rim ?? [], $0.sheen) }.map { rim, sheen in
      (try rim.map { try NSColor(css: $0) }, try sheen.map { try NSColor(css: $0) })
    }
    let round = radius
    if rims.contains(where: { !$0.0.isEmpty || $0.1 != nil }) {
      edge = { bounds, dark in Self.rim(bounds, round, rims[dark ? 0 : 1].0, sheen: rims[dark ? 0 : 1].1) }
    }
    for name in ["icon.png", "icon.svg"] {
      if let url = try file(name, most: 4 << 20) {
        guard let image = NSImage(contentsOf: url) else { throw Failure("\(name) is not a picture macOS can read.") }
        icon = { image.draw(in: $0) }
        break
      }
    }
    if let url = try file("mark.svg", most: 256 << 10) {
      guard let image = NSImage(contentsOf: url) else { throw Failure("mark.svg is not a picture macOS can read.") }
      mark = { rect, color in
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)  // only its shape is used
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceIn)
        context.endTransparencyLayer()
      }
    }
    for name in ["heading.ttf", "heading.otf"] {
      if let url = try file(name, most: 8 << 20) {
        guard let font = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first,
          let postScript = CTFontDescriptorCopyAttribute(font, kCTFontNameAttribute) as? String
        else { throw Failure("\(name) is not a font.") }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        brandFont = postScript
        break
      }
    }
    if let url = try file("scene.metal", most: 256 << 10) {
      let source = try String(contentsOf: url, encoding: .utf8), rest = min(60, max(0, files.restAfter ?? 8)), font = brandFont
      let ground = [dark.tint, light.tint]
      scene = { try CustomScene($0, source, rest: rest, font: font, ground: ground) }
    }
  }

  private static func plain(_ error: DecodingError) -> String {
    func at(_ c: DecodingError.Context) -> String { c.codingPath.map(\.stringValue).joined(separator: ".") }
    switch error {
    case .keyNotFound(let key, let c): return "\"\((c.codingPath + [key]).map(\.stringValue).joined(separator: "."))\" is missing."
    case .typeMismatch(let type, let c), .valueNotFound(let type, let c): return "\"\(at(c))\" should be a \(type)."
    case .dataCorrupted(let c): return "not valid JSON. " + ((c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? c.debugDescription)
    @unknown default: return "\(error)"
    }
  }

  private static func rim(_ bounds: NSRect, _ radius: CGFloat, _ colours: [NSColor], sheen: NSColor?) {
    if let sheen {
      NSGradient(starting: sheen, ending: sheen.withAlphaComponent(0))?.draw(in: NSRect(x: 0, y: bounds.maxY - 90, width: bounds.width, height: 90), angle: -90)
    }
    guard !colours.isEmpty else { return }
    let ring = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
    ring.append(NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1))
    ring.windingRule = .evenOdd
    NSGradient(colors: colours.count > 1 ? colours : colours + colours)?.draw(in: ring, angle: -90)
  }

  // MARK: The list

  /// Every theme folder, the app's own first. A folder can't take the id of a theme that is already there.
  static func folders(_ own: URL = folder) -> [URL] {
    [resource("Themes"), own].compactMap { $0 }.flatMap { root in
      ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
  }
  /// Changes when any file in the folder does.
  static func signature(_ folder: URL) -> String {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
    return files.sorted { $0.path < $1.path }.map { f in
      let v = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
      return "\(f.lastPathComponent) \(v?.fileSize ?? 0) \(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }.joined(separator: "\n")
  }

  /// Keeps the folders watched while the app runs.
  private static var watch: PathWatch?
  static func watchFolders() {
    let folders = [folder] + folders()
    watch = PathWatch((folders + folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }).map(\.path)) {
      reload()
      DispatchQueue.main.async { watchFolders() }  // files may have come or gone
    }
  }
}

extension Theme.Look {
  init(_ c: Theme.Files.Colours, _ place: String) throws {
    func colour(_ text: String, _ key: String) throws -> NSColor {
      do { return try NSColor(css: text) } catch { throw Failure("theme.json: \"\(place).\(key)\": \(error)") }
    }
    guard !c.selection.isEmpty else { throw Failure("theme.json: \"\(place).selection\" needs at least one colour.") }
    self.init(
      tint: try colour(c.tint, "tint"), ink: try colour(c.ink, "ink"), dim: try colour(c.dim, "dim"), hair: try colour(c.hair, "hair"), key: try colour(c.key, "key"),
      selection: try c.selection.map { try colour($0, "selection") }, selectionEdge: try c.selectionEdge.map { try colour($0, "selectionEdge") } ?? .clear,
      accent: try colour(c.accent, "accent"), selectedInk: try c.selectedInk.map { try colour($0, "selectedInk") },
      selectedDim: try c.selectedDim.map { try colour($0, "selectedDim") },
      selectionStops: c.selectionVertical == true ? (0..<max(2, c.selection.count)).map { NSNumber(value: Double($0) / Double(max(1, c.selection.count - 1))) } : nil,
      selectionGlow: try c.selectionGlow.map { try colour($0, "selectionGlow") })
  }
}

extension NSColor {
  /// "#rrggbb" or "#rrggbbaa".
  convenience init(css text: String) throws {
    let digits = text.dropFirst()
    guard text.hasPrefix("#"), digits.count == 6 || digits.count == 8, let v = UInt32(digits, radix: 16) else {
      throw Failure("\"\(text)\" is not a colour. Write #rrggbb or #rrggbbaa.")
    }
    let whole = digits.count == 6
    self.init(hex: whole ? v : v >> 8, whole ? 1 : CGFloat(v & 255) / 255)
  }
}

/// A scene written by someone else: one function, called for every pixel. The rest is ours, so a theme can't draw too
/// often, and one that is too heavy for the Mac is switched off instead of slowing it down.
final class CustomScene: ThemeScene {
  private struct Values {
    var size = SIMD2<Float>(), pointer = SIMD2<Float>()
    var scale: Float = 2, time: Float = 0, hour: Float = 0, progress: Float = 0, speed: Float = 0, event: Float = 0, place: Int32 = 0, dark: Int32 = 1
    var accent = SIMD4<Float>(), word: Float = 0
  }
  static let prelude = """
    #include <metal_stdlib>
    using namespace metal;
    struct Scene { float2 size, pointer; float scale, time, hour, progress, speed, event; int place, dark; float4 accent; float word; };
    constant int FIRST_RUN = 0, UPDATE = 1, PREVIEW = 2;
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
      float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
      return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }
    static float grain(float2 p, constant Scene &s) { return hash(floor(p * s.scale) + 17.) - .5; }
    static float word(texture2d<float> text, float2 uv) {
      constexpr sampler smooth(filter::linear, address::clamp_to_zero);
      return text.sample(smooth, uv).r;
    }
    #line 1 "scene.metal"

    """
  private static let epilogue = """

    vertex float4 forayCorner(uint i [[vertex_id]]) { return float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1); }
    fragment float4 forayPixel(float4 at [[position]], constant Scene &s [[buffer(0)]], texture2d<float> text [[texture(0)]]) {
      return float4(saturate(scene(at.xy / s.scale, s, text)), 1);
    }
    """
  private let pipeline: MTLRenderPipelineState, text: MTLTexture, rest: Double, font: String?, weight: NSFont.Weight, ground: [NSColor]
  private var spelled: String?, extent: Float = 0
  private let lock = NSLock()
  private var slow = 0, tooHeavy = false
  private(set) var lastMilliseconds = 0.0

  init(_ device: MTLDevice, _ source: String, rest: Double, font: String?, weight: NSFont.Weight = .semibold, ground: [NSColor]) throws {
    let library: MTLLibrary
    do { library = try device.makeLibrary(source: Self.prelude + source + Self.epilogue, options: nil) } catch {
      let said = (error as NSError).localizedDescription.components(separatedBy: "\n").filter { !$0.contains("program_source") || $0.contains("error") }
      throw Failure("scene.metal does not compile:\n" + said.joined(separator: "\n"))
    }
    let pipe = MTLRenderPipelineDescriptor()
    pipe.vertexFunction = library.makeFunction(name: "forayCorner")
    pipe.fragmentFunction = library.makeFunction(name: "forayPixel")
    pipe.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: pipe)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1024, height: 256, mipmapped: false)
    guard let text = device.makeTexture(descriptor: d) else { throw Failure("No memory for the scene.") }
    (self.text, self.rest, self.font, self.weight, self.ground) = (text, rest, font, weight, ground)
  }

  /// Moves while something happens and for `rest` seconds after, then stops. No theme keeps the Mac awake.
  func moves(_ s: SceneState) -> Bool {
    guard !lock.withLock({ tooHeavy }) else { return false }
    return s.time < rest || (s.event ?? .infinity) < rest || s.pointer != nil
  }

  func draw(_ s: SceneState, into target: MTLTexture, with commands: MTLCommandBuffer) {
    let pass = MTLRenderPassDescriptor(), heavy = lock.withLock { tooHeavy }
    let back = (ground[s.dark ? 0 : 1].usingColorSpace(.sRGB) ?? .black)
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: back.redComponent, green: back.greenComponent, blue: back.blueComponent, alpha: 1)
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
    defer { encoder.endEncoding() }
    guard !heavy else { return }
    spell(s.text)
    var v = Values()
    v.size = SIMD2(Float(s.size.width), Float(s.size.height))
    v.pointer = s.pointer.map { SIMD2(Float($0.x), Float($0.y)) } ?? SIMD2(-10000, -10000)
    (v.scale, v.time, v.hour, v.progress, v.speed) = (Float(s.scale), Float(s.time), Float(s.hour), Float(s.progress), Float(s.speed))
    (v.event, v.dark) = (Float(s.event ?? 1000), s.dark ? 1 : 0)
    switch s.place { case .firstRun: v.place = 0; case .update: v.place = 1; case .preview: v.place = 2 }
    let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
    v.accent = SIMD4(Float(accent.redComponent), Float(accent.greenComponent), Float(accent.blueComponent), 1)
    v.word = extent
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&v, length: MemoryLayout<Values>.stride, index: 0)
    encoder.setFragmentTexture(text, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    commands.addCompletedHandler { [weak self] done in
      guard let self else { return }
      let ms = (done.gpuEndTime - done.gpuStartTime) * 1000
      self.lock.withLock {
        self.lastMilliseconds = ms
        self.slow = ms > 12 ? self.slow + 1 : 0
        if done.status == .error || self.slow > 30 { self.tooHeavy = true }
      }
    }
  }

  /// The typed or found text in the theme's heading font, white on black, centred in 1024 x 256.
  private func spell(_ words: String) {
    guard words != spelled else { return }
    (spelled, extent) = (words, 0)
    let w = 1024, h = 256
    var px = [UInt8](repeating: 0, count: w * h)
    if !words.isEmpty, let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) {
      func line(_ size: CGFloat) -> CTLine {
        let f = font.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size, weight: weight)
        return CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: f, .foregroundColor: NSColor.white]))
      }
      let wide = CTLineGetTypographicBounds(line(150), nil, nil, nil), fit = line(min(150, 150 * 980 / max(1, wide)))
      let ink = CTLineGetBoundsWithOptions(fit, .useGlyphPathBounds)
      c.textPosition = CGPoint(x: CGFloat(w) / 2 - ink.midX, y: CGFloat(h) / 2 - ink.midY)
      CTLineDraw(fit, c)
      extent = Float(ink.width) / Float(w)
    }
    text.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w)
  }
}
