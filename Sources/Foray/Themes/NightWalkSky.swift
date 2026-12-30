import Foundation
import simd

@inline(__always) private func cl(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { v < a ? a : v > b ? b : v }
@inline(__always) private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = cl((x - a) / (b - a)); return t * t * (3 - 2 * t) }

/// The colours and lights of an hour. Between two rows of the table everything blends, in Oklab.
struct NightWalkSky {
  static let steps = 12, rows = 8
  private typealias Lab = SIMD3<Double>
  private struct Hour {
    let hour, day, ambient: Double, ramps: [[Lab]]
    init(_ hour: Double, day: Double, ambient: Double, _ ramps: [String]) { (self.hour, self.day, self.ambient, self.ramps) = (hour, day, ambient, ramps.map(ramp)) }
  }
  // Each ramp runs dark to light: sky (zenith to horizon), clouds, far range, middle hills, near land, buildings.
  private static let night = [
    "03071f 061142 0a1c66 102c8c 1a44b4 3163cc",
    "081548 0f2670 1c3f9c 3f68c8",
    "071246 0c1f68 16358e 2a55b8",
    "040a2a 081646 0f2868 2147a0",
    "02041a 050d34 0a1c5e 15379a 3a66de 8db4ff",
    "070d2c 10204f 24408a 6b93e6",
  ]
  private static let hours: [Hour] = [
    Hour(0, day: 0, ambient: 0.62, night),
    Hour(4, day: 0, ambient: 0.62, night),
    Hour(5.1, day: 0.25, ambient: 0.5, [
      "07124a 0c237a 1640aa 3268cc 6c9ade c8c8c0",
      "122c78 234c9e 4f7fc4 b4b8b8",
      "0c1f66 16378c 2b57b0 6088cc",
      "060f38 0c2058 1a3c84 4a72b4",
      "02051e 06123e 0d256c 1f48a8 5583e2 b4ccf4",
      "0a1236 18305f 3a5fa0 94b4e4",
    ]),
    Hour(6.3, day: 1.0, ambient: 0.36, [
      "1643a4 2f6cca 6aa2e0 b4cede f8d9a4 ffb45e",
      "4a6ca8 90a4c0 ecc49c ffe9b8",
      "24509e 4577bc 93a9c2 f2c594",
      "122c66 27508c 60809e e8b780",
      "060d34 0f2562 1f4d8c 56809c dcae78 ffe6a8",
      "1a2450 3f5480 b08a70 ffdca0",
    ]),
    Hour(8.5, day: 1.0, ambient: 0.42, [
      "1552b4 3a88e0 72b4ee a8d6f4 d6ecee fdf0c8",
      "6c9ccc a8cce4 e2eee8 fffbe6",
      "2660a4 5c9cd0 8ec0dc d0e4dc",
      "1b4c80 2f7094 5c9ea4 b0d0ac",
      "08204c 103f6a 1d6a7c 4a9a86 a8cc8a fbf2b0",
      "24406a 56789a b4bcb4 fff4d4",
    ]),
    Hour(13.0, day: 1.0, ambient: 0.46, [
      "104cb0 2a7ade 5ca8f0 94ccf6 c4e6f4 e8f6ee",
      "74a8d4 acd0e8 dceef0 ffffff",
      "205ca4 569ad4 88c0e2 c8e4e6",
      "164a80 2a7096 549ea6 a4d0b0",
      "08204e 0f436e 1a6e80 429c88 98cc90 eef6b4",
      "223e6a 54789c b0c0c0 fffbe6",
    ]),
    Hour(16.4, day: 1.0, ambient: 0.36, [
      "144aa8 3a7cd2 7cacdc c0cccc f6d08c ffb44e",
      "6088b4 a8b4b8 f0cc94 fff0c0",
      "2c5ca4 4e80ba 949fac f0bc7e",
      "143668 2c5884 787c80 eeb064",
      "07123c 10305e 27587c 7c7a6c eaa850 ffe696",
      "1c2850 4c5470 c48a54 ffdc90",
    ]),
    Hour(18.0, day: 0.7, ambient: 0.4, [
      "0e2474 1c469e 5078b4 b09c98 f2944c ff7a22",
      "223c78 6c6c80 dc7e4a ffc06a",
      "16307a 2f5290 7c7486 ea8444",
      "0a1a4a 18346a 545670 dc763a",
      "030824 091a4c 15346e 46506e cc6c30 ffb858",
      "0c1436 242e54 8c5438 ffb060",
    ]),
    Hour(19.0, day: 0.25, ambient: 0.45, [
      "07124c 0d267e 1c48a8 5078b4 b88c7c f08a3c",
      "0e2260 24448c 6a7498 e09058",
      "0c2064 1a3c88 40609c a07c74",
      "060f38 0c2056 20407c 7a6c70",
      "02051c 05103a 0b2464 1c489e 6c84b4 f0b078",
      "080f2e 162850 38568c d09468",
    ]),
    Hour(20.0, day: 0.05, ambient: 0.58, [
      "040c3c 081c6c 0f35a0 1f58cc 4a86e6 8cb8f4",
      "0a1c60 143486 2a5cb8 6490dc",
      "081858 0e2a80 1a48aa 3c70cc",
      "040c34 091a50 123278 2c5cb4",
      "02041c 050f3a 0a2168 1642ac 4676ec a0c4ff",
      "070e30 112354 284c98 7ca4f0",
    ]),
    Hour(22, day: 0, ambient: 0.62, night),
    Hour(24, day: 0, ambient: 0.62, night),
  ]
  private static let warm = ramp("1d0c12 45190f 7d300d bb5411 ec8526 ffb347 ffd888 fff4d6").map(rgb)
  // Stars, sun and moon, and the light itself.
  private static let lights = ["ffffff", "fff6d8", "bcd2ff", "6f96ee", "cfe4ff", "fff1cf", "ffe08a", "7fc4ff"].map(hex)

  /// Eight rows of twelve colours: the six ramps, the warm one, and the lights.
  private(set) var palette = [SIMD4<Float>](repeating: [0, 0, 0, 1], count: rows * steps)
  let day, ambient: Double

  init(hour: Double) {
    let i = max(0, min(Self.hours.count - 2, (Self.hours.lastIndex { $0.hour <= hour } ?? 0)))
    let a = Self.hours[i], b = Self.hours[i + 1], f = cl((hour - a.hour) / (b.hour - a.hour))
    (day, ambient) = (mix(a.day, b.day, f), mix(a.ambient, b.ambient, f))
    func put(_ row: Int, _ column: Int, _ c: SIMD3<Double>) { palette[row * Self.steps + column] = SIMD4(SIMD3<Float>(c), 1) }
    for row in 0..<6 { for k in 0..<Self.steps { put(row, k, Self.rgb(a.ramps[row][k] + (b.ramps[row][k] - a.ramps[row][k]) * f)) } }
    for k in 0..<Self.steps { put(6, k, Self.warm[k]) }
    for (k, c) in Self.lights.enumerated() { put(7, k, c) }
  }

  private static func hex(_ s: Substring) -> SIMD3<Double> { let v = Int(s, radix: 16)!; return SIMD3(Double(v >> 16), Double(v >> 8 & 255), Double(v & 255)) / 255 }
  private static func hex(_ s: String) -> SIMD3<Double> { hex(Substring(s)) }
  private static func ramp(_ s: String) -> [Lab] {
    let stops = s.split(separator: " ").map { lab(hex($0)) }
    return (0..<steps).map { i in
      let x = Double(i) / Double(steps - 1) * Double(stops.count - 1), k = min(stops.count - 2, Int(x))
      return stops[k] + (stops[k + 1] - stops[k]) * (x - Double(k))
    }
  }
  private static func lab(_ c: SIMD3<Double>) -> Lab {
    func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    let (r, g, b) = (linear(c.x), linear(c.y), linear(c.z))
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    return [
      0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
    ]
  }
  private static func rgb(_ c: Lab) -> SIMD3<Double> {
    let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3), m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3)
    let s = pow(c.x - 0.0894841775 * c.y - 1.291485548 * c.z, 3)
    func shown(_ v: Double) -> Double { let v = cl(v); return cl(v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) }
    return [
      shown(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), shown(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
      shown(-0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s),
    ]
  }
}

extension NightWalkSky {
  /// Where the sun and moon stand in a picture `width` cells wide, and how much of each light there is.
  struct Lights { var sun, moon, toward: SIMD2<Float>; var sunlight, moonlight, windows, stars, lamps: Double }
  /// `top` is the first row of the land in view: in a low picture the moon stays under it instead of leaving.
  /// `right` is where they rise, as a part of the width.
  static func lights(_ h: Double, width: Double, top: Double, right: Double) -> Lights {
    let left = right > 0.9 ? 0.73 : 0.55
    let shore = Double(Land.shore), day = (h - 6.1) / (18.3 - 6.1), up = h > 5.5 && h < 19, arc = Double.pi * cl(day, -0.06, 1.06)
    let night = (h + 24 - 18.6).truncatingRemainder(dividingBy: 24) / 11.6, turn = Double.pi * cl(night)
    let sun = SIMD2((width * (right - (right - left) * cl(day, -0.06, 1.06))).rounded(), (shore + 6 - sin(arc) * 232).rounded())
    let climb = min(160, shore - 24 - top)  // In a low picture it also comes up sooner, clear of the peaks.
    let moon = SIMD2((width * (right - 0.02 - (right - left - 0.02) * night)).rounded(), (shore - 8 - pow(sin(turn), climb / 160) * climb).rounded())
    let windows = h > 12
      ? smooth(17.4, 20.2, h) * (1 - 0.55 * smooth(22.3, 24, h))
      : 0.45 * (1 - smooth(1, 3, h)) + (h < 5 ? 0.12 : 0) + 0.4 * smooth(4.6, 6, h) * (1 - smooth(6.3, 7.6, h))
    return Lights(
      sun: SIMD2<Float>(sun), moon: SIMD2<Float>(moon),
      toward: up && h > 5.9 && h < 18.7
        ? [Float(cos(arc) * 0.95), Float(max(0.32, sin(arc)))] : [Float(cos(turn) * 0.9), Float(max(0.35, sin(turn) * 0.9))],
      sunlight: up ? smooth(5.5, 6.4, h) * (1 - smooth(18.4, 19, h)) : 0,
      moonlight: night < 1.02 ? smooth(0, 0.09, night) * (1 - smooth(0.88, 1, night)) : 0,
      windows: windows, stars: cl(1 - smooth(4.4, 5.5, h) + smooth(19.3, 20.8, h)), lamps: cl(1 - smooth(6.3, 7.6, h) + smooth(16.8, 18.2, h)))
  }
}
