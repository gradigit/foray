import AppKit

/// Classic and Clear have no colours of their own, so their scene hasn't either: soft folds in the Mac's accent colour, a
/// light that travels behind them with the progress, and the launcher in front. Classic's is a frosted panel. Clear's is
/// one piece of glass that bends what is behind it.
extension Theme {
  static let classic = Theme(
    id: "classic", name: "Classic", line: "The Mac’s own colours, frosted", icon: { FoldsIcon.draw($0, clear: false) },
    scene: { try FoldsScene.make($0, clear: false) })
  static let clear = Theme(
    id: "clear", name: "Clear", line: "One piece of glass", radius: 28, selectionRadius: 19, icon: { FoldsIcon.draw($0, clear: true) },
    scene: { try FoldsScene.make($0, clear: true) }, glass: true)
}

private enum FoldsIcon {
  static func draw(_ rect: NSRect, clear: Bool) {
    let s = rect.width / 512, plate = NSBezierPath(roundedRect: rect.insetBy(dx: 50 * s, dy: 50 * s), xRadius: 92 * s, yRadius: 92 * s)
    func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
    NSGraphicsContext.saveGraphicsState()
    plate.addClip()
    NSGradient(starting: NSColor(hex: 0x7fbcff), ending: NSColor(hex: 0x2f7ff0))?.draw(in: rect, angle: -90)
    for (y, light, deep) in [(330.0, 0x5aa6ff as UInt32, 0x1d62d8 as UInt32), (230, 0x3f8ffb, 0x144bb4), (130, 0x2b78ee, 0x0c3688)] {
      let fold = NSBezierPath()
      fold.move(to: at(0, y))
      fold.curve(to: at(512, y + 40), controlPoint1: at(170, y + 110), controlPoint2: at(330, y - 70))
      fold.line(to: at(512, 0))
      fold.line(to: at(0, 0))
      fold.close()
      NSGradient(starting: NSColor(hex: light), ending: NSColor(hex: deep))?.draw(in: fold, angle: -90)
    }
    let box = clear ? NSRect(x: 102, y: 206, width: 308, height: 100) : NSRect(x: 112, y: 146, width: 288, height: 220), r: CGFloat = clear ? 50 : 34
    let front = NSBezierPath(roundedRect: NSRect(x: rect.minX + box.minX * s, y: rect.minY + box.minY * s, width: box.width * s, height: box.height * s), xRadius: r * s, yRadius: r * s)
    NSColor(white: 1, alpha: clear ? 0.34 : 0.90).setFill()
    front.fill()
    NSColor(white: 1, alpha: 0.95).setStroke()
    front.lineWidth = 7 * s
    front.stroke()
    let ink = clear ? NSColor.white : NSColor(hex: 0x1f6fea)
    ink.setStroke()
    ink.setFill()
    if clear {
      let ring = NSBezierPath(ovalIn: NSRect(x: rect.minX + 136 * s, y: rect.minY + 240 * s, width: 40 * s, height: 40 * s))
      ring.move(to: at(172, 244))
      ring.line(to: at(186, 230))
      (ring.lineWidth, ring.lineCapStyle) = (10 * s, .round)
      ring.stroke()
      NSBezierPath(rect: NSRect(x: rect.minX + 212 * s, y: rect.minY + 230 * s, width: 10 * s, height: 52 * s)).fill()
    } else {
      NSBezierPath(rect: NSRect(x: rect.minX + 142 * s, y: rect.minY + 300 * s, width: 10 * s, height: 42 * s)).fill()
      for (y, alpha) in [(232.0, 1.0), (170, 0.25)] {
        ink.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 134 * s, y: rect.minY + y * s, width: 244 * s, height: 44 * s), xRadius: 14 * s, yRadius: 14 * s).fill()
      }
    }
    NSGraphicsContext.restoreGraphicsState()
  }
}

private enum FoldsScene {
  static func make(_ device: MTLDevice, clear: Bool) throws -> ThemeScene {
    try CustomScene(
      device, "constant bool CLEAR = \(clear);\n" + source, rest: 9, font: nil, weight: .regular,
      ground: [NSColor(white: 0.11, alpha: 1), NSColor(white: 0.97, alpha: 1)])
  }
  static let source = """
    // The accent in three depths, for dark and light.
    struct Paint { float3 deep, mid, pale, base; };
    static Paint paint(constant Scene &s) {
      float3 a = s.accent.rgb, near = mix(a, a.brg, .22);        // a neighbour of it, so the folds aren't all one hue
      if (s.dark) return { a * .10 + .012, mix(a, near, .5) * .50, mix(a, float3(1), .30), a * .05 + .03 };
      return { mix(a, float3(1), .52), mix(near, float3(1), .66), float3(1), mix(a, float3(1), .80) };
    }
    static float fold(int i, float x, float t) {
      float k = float(i);
      return .16 + k * .19 + .13 * sin(x * (.95 + .13 * k) + k * 1.9 + t * (.5 + .1 * k)) + .045 * sin(x * 2.1 - k * 1.3 - t * .7);
    }
    static float2 lamp(constant Scene &s) { return float2(mix(.10, .90, s.progress) * s.size.x, s.size.y * (.46 - .10 * sin(3.1416 * s.progress))); }

    // `soft`: how many points an edge is blurred over, as frosted glass would. Costs nothing, unlike sampling.
    static float3 wall(float2 p, constant Scene &s, Paint c, float soft) {
      float t = 2.6 * (1 - exp(-s.time / 2.6));                  // settles before the scene rests
      float x = (p.x - s.size.x * .5) / 320 * 1.25, y = p.y / s.size.y;
      float2 to = (p - lamp(s)) / float2(190, 120);
      float glow = exp(-dot(to, to));
      float3 out = mix(c.base, c.deep, .5);
      for (int i = 0; i < 5; i++) {
        float e = y - fold(i, x, t);
        out *= 1 - (s.dark ? .55 : .10) * exp(min(e, 0.) * 11);      // the shadow it throws on the one behind
        float lit = exp(-max(e, 0.) * 5.5) * mix(1., .72, saturate(soft / 16));
        float3 sheet = mix(c.deep, c.mid, lit * (.55 + .45 * sin(x * 1.3 + float(i) * 2.2)));
        sheet = mix(sheet, c.pale, lit * lit * (s.dark ? .12 + .80 * glow : .26 + .74 * glow));
        out = mix(out, sheet, smoothstep(-.7 - soft, .7 + soft, e * s.size.y));
      }
      return mix(out, c.pale, glow * (s.dark ? .34 : .60));
    }

    static float pill(float2 q, float2 half_) { q = abs(q) - half_ + half_.y; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - half_.y; }

    static float box(float2 q, float2 half_, float r) { q = abs(q) - half_ + r; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - r; }
    static float cover(float d) { return 1 - smoothstep(-.5, .5, d); }

    // The typed or found word from `x` on, with the cursor behind it. `u` is its size, 1 for 17 pt letters.
    static float3 typed(float3 c, float2 q, float x, float u, float room, float3 ink, constant Scene &s, texture2d<float> text) {
      float2 to = float2(4, 1) * 42 * u;
      to *= min(1., room / max(s.word * to.x, 1.));
      float wide = s.word * to.x, came = s.word > 0 ? smoothstep(0., .22, s.event) : 1;
      c = mix(c, ink, word(text, (q - float2(x + wide * .5, 0)) / to + .5) * came * .94);
      return mix(c, s.accent.rgb * (s.dark ? 1.15 : 1), cover(box(q - float2(x + wide + (s.word > 0 ? 5 : 0) * u, 0), float2(1, 11 * u), 0)));
    }

    // Classic's launcher: a frosted panel, the field, and one marked row without words, so nothing has to be read twice.
    static float3 panel(float3 out, float2 p, constant Scene &s, Paint c, texture2d<float> text) {
      bool low = s.size.y < 150, small = low || s.place == UPDATE;
      float u = s.size.x < 400 ? .62 : small ? .9 : 1, field = 46 * u, row = low ? 0 : 54 * u;
      float2 h = float2(min(s.size.x * .32, small ? 172. : 214.), (field + row) * .5);
      float2 q = p - float2(s.size.x * .5, s.size.y * (low ? .46 : .44));
      float d = box(q, h, 15 * u);
      out *= 1 - (s.dark ? .55 : .22) * exp(-max(box(q - float2(0, 10), h, 15 * u), 0.) / 18) * step(0., d);
      if (d > 1) return out;
      float3 ink = s.dark ? float3(1) : float3(.09);
      float3 g = mix(wall(p, s, c, 46), s.dark ? float3(.13) : float3(.985), s.dark ? .62 : .66);
      float top = -h.y + field;
      g = typed(g, q - float2(0, -h.y + field * .5), -h.x + 17 * u, u, h.x * 2 - 40 * u, ink, s, text);
      if (!low) {
        g = mix(g, ink, .12 * cover(abs(q.y - top) - .5));
        float2 m = q - float2(0, top + row * .5);
        g = mix(g, ink, .105 * cover(box(m, float2(h.x - 7 * u, 19 * u), 10 * u)));
        float mark = cover(box(m - float2(-h.x + 25 * u, 0), float2(10 * u), 5.5 * u));
        g = mix(g, mix(s.accent.rgb, float3(1), .22 - m.y / (60 * u)), mark);
        g = mix(g, ink, .50 * cover(box(m - float2(-h.x + 76 * u, 0), float2(33, 3.5) * u, 3.5 * u)));
        g = mix(g, ink, .22 * cover(box(m - float2(h.x - 40 * u, 0), float2(22, 3.5) * u, 3.5 * u)));
      }
      float sweep = exp(-pow((q.x / (2 * h.x) + .5 - s.event * 1.35 + .15) / .16, 2.));
      g += cover(abs(d + .8) - .4) * (s.dark ? .13 : .30) + sweep * .05;
      return mix(out, g, cover(d));
    }

    float3 scene(float2 p, constant Scene &s, texture2d<float> text) {
      Paint c = paint(s);
      float3 out = wall(p, s, c, 0);
      if (!CLEAR && s.place != PREVIEW) out = panel(out, p, s, c, text);
      if (CLEAR && s.place != PREVIEW) {
        bool low = s.size.y < 150;                               // the narrow strip beside System Settings
        float2 h = low ? float2(min(s.size.x * .36, 150.), 20) : s.place == UPDATE ? float2(158, 27) : float2(min(s.size.x * .29, 200.), 33);
        float2 mid = float2(s.size.x * .5, s.size.y * (low ? .46 : s.place == UPDATE ? .47 : .42)), q = p - mid;
        float d = pill(q, h);
        out *= 1 - (s.dark ? .50 : .20) * exp(-max(pill(q - float2(0, 9), h), 0.) / 15) * step(0., d);
        if (d < 1) {
          float2 n = normalize(float2(pill(q + float2(.5, 0), h) - pill(q - float2(.5, 0), h), pill(q + float2(0, .5), h) - pill(q - float2(0, .5), h)) + 1e-5);
          float in = max(-d, 0.), bend = pow(saturate(1 - in / (h.y * .62)), 2.4);
          float2 at = mid + q * .90 - n * bend * h.y * 1.5;      // a lens: a little larger, and turned over at the rim
          // Frosted enough for words to read: the folds behind are softened, and keep an edge only at the rim
          float3 glass = wall(at, s, c, h.y * mix(.60, .08, bend));
          glass = s.dark ? glass * .80 + .055 : mix(glass, float3(1), .46);
          // Light on the rim, from the upper left or from the pointer
          float2 aim = p - s.pointer;
          float close = exp(-length(aim) / 160);
          float facing = pow(abs(dot(n, normalize(float2(.45, .9)))), 3.), toward = pow(saturate(dot(n, -normalize(aim + 1e-4))), 2.) * close;
          float rim = exp(-pow((in - .9) / .75, 2.));
          float x = (q.x + h.x) / (2 * h.x);
          float sweep = exp(-pow((x - s.event * 1.35 + .15) / .16, 2.));
          glass += rim * (s.dark ? .16 + .50 * facing : .30 + .55 * facing) + rim * (toward + sweep) * .8 + sweep * .07 + bend * .05;

          // The field itself: a magnifier, what was typed, and the cursor behind it
          float3 ink = s.dark ? float3(1) : float3(.09);
          float u = h.y / 33, start = -h.x + 58 * u;
          float2 m = (q - float2(-h.x + 31 * u, -1.5 * u)) / u, k = m - float2(5.2, 5.2);
          float along = clamp(dot(k, float2(.7071)), 0., 6.5);
          float sign_ = min(abs(length(m) - 7.2), length(k - along * .7071)) - 1.05;
          glass = mix(glass, ink, .62 * (1 - smoothstep(-.5, .5, sign_ * u)));
          glass = typed(glass, q, start, u * 1.147, h.x * 2 - 84 * u, ink, s, text);
          out = mix(out, glass, 1 - smoothstep(-.5, .5, d));
        }
      }
      return out + grain(p, s) * .012;
    }
    """
}
