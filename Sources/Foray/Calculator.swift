import Catalog
import Foundation

private let posix = Locale(identifier: "en_US_POSIX")

/// Typed math and unit conversions, local and offline; then currency (Extras.swift).
enum Calculator {
  /// "2+2" → "= 4", "5 mi to km" → "= 8.04672 km". Ordinary searches, bare numbers
  /// and unfinished expressions → nil.
  static func row(_ text: String) -> Command? {
    guard Actions.shared.on(.calculator), text.utf16.count <= 200 else { return nil }
    // Typed with the Korean layout still on: "5 ㅏㅡ 새 ㅡㅑ" is the keys 5 km to mi.
    guard let answer = answer(text) ?? Dubeolsik.keys(text).flatMap(answer) ?? Currency.convert(text)
      ?? KoreanSums.readings(text).lazy.compactMap({ answer($0) ?? Currency.convert($0) }).first
    else { return nil }
    return Command("= " + answer, copyTargetPrefix + answer)
  }

  private static func answer(_ raw: String) -> String? {
    // Superscripts first: compatibility mapping would turn 5² into 52.
    var text = raw.replacingOccurrences(of: "²", with: "^2").replacingOccurrences(of: "³", with: "^3")
      .precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    if text.hasPrefix("=") { text.removeFirst() }
    if text.hasSuffix("=") { text.removeLast() }
    text = text.trimmingCharacters(in: .whitespaces)
    if let converted = Units.convert(text) { return converted }
    var parser = Parser(text)
    guard let value = parser.parse(), parser.calculated, !looksLikeDateOrPhone(text) else { return nil }
    return value.formatted
  }

  /// 2026-12-27, 2026/12/27 and 010-1234-5678 are searches, not arithmetic.
  private static func looksLikeDateOrPhone(_ text: String) -> Bool {
    text.range(
      of: #"^((19|20)\d\d([-/])(0[1-9]|1[0-2])\3(0[1-9]|[12]\d|3[01])|0\d+(-\d+)+)$"#,
      options: .regularExpression) != nil
  }
}

/// Decimal arithmetic keeps 0.1 + 0.2 and large integers exact.
/// `exact` turns false once a digit has been rounded away.
private struct Value {
  var decimal: Decimal
  var exact = true
  /// A bare "10%", so that 100 + 10% can mean 110.
  var percent = false

  init(_ decimal: Decimal, exact: Bool = true) {
    self.decimal = decimal
    self.exact = exact
  }
  init?(double: Double) {
    guard double.isFinite, abs(double) < 1e100, let d = Decimal(string: "\(double)", locale: posix)
    else { return nil }
    self.init(d, exact: false)
  }
  var double: Double { Double(decimal.description) ?? .nan }
  private var integer: Int? {
    Int(Self.compact(decimal).description)
  }

  private typealias Operation = (
    UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>, Decimal.RoundingMode
  ) -> Decimal.CalculationError
  private func apply(_ other: Value, _ operation: Operation) -> Value? {
    var a = decimal, b = other.decimal, result = Decimal()
    let status = operation(&result, &a, &b, .plain)
    guard status == .noError || status == .lossOfPrecision, !result.isNaN else { return nil }
    return Value(result, exact: exact && other.exact && status == .noError)
  }
  // Foundation can round the last digits without reporting it (2^128), so exactness is
  // decided by whether every digit fits. Decimal always holds 38.
  private static let capacity = 38
  private static func compact(_ d: Decimal) -> Decimal {
    var d = d
    NSDecimalCompact(&d)
    return d
  }
  func plus(_ other: Value) -> Value? {
    guard var sum = apply(other, NSDecimalAdd) else { return nil }
    if decimal != 0, other.decimal != 0 {
      let a = Self.compact(decimal), b = Self.compact(other.decimal)
      let top = max(Self.magnitude(a), Self.magnitude(b), Self.magnitude(sum.decimal))
      if top - min(a.exponent, b.exponent) >= Self.capacity { sum.exact = false }
    }
    // Rounding residue, e.g. sqrt(2)^2 - 2.
    if !sum.exact, abs(sum.decimal) < abs(decimal) * Decimal(sign: .plus, exponent: -14, significand: 1) {
      sum.decimal = 0
    }
    return sum
  }
  func times(_ other: Value) -> Value? {
    guard var product = apply(other, NSDecimalMultiply) else { return nil }
    if product.decimal != 0 {
      let last = Self.compact(decimal).exponent + Self.compact(other.decimal).exponent
      if Self.magnitude(product.decimal) - last >= Self.capacity { product.exact = false }
    }
    return product
  }
  func over(_ other: Value) -> Value? {
    guard other.decimal != 0, var q = apply(other, NSDecimalDivide) else { return nil }
    // Foundation does not reliably flag a repeating quotient.
    if q.exact, q.times(other).map({ !$0.exact || $0.decimal != decimal }) ?? true { q.exact = false }
    return q
  }
  var negated: Value {
    var v = self
    v.decimal = -decimal
    return v
  }
  func rounded(_ mode: Decimal.RoundingMode) -> Value {
    var from = exact ? decimal : Self.round(decimal, digits: 15)
    var to = Decimal()
    NSDecimalRound(&to, &from, 0, mode)
    return Value(to, exact: exact)
  }
  /// Floored, so -7 mod 3 is 2.
  func modulo(_ other: Value) -> Value? {
    guard other.decimal != 0 else { return nil }
    guard exact && other.exact else {
      // Rounded operands: a large quotient would leave only rounding noise.
      guard let q = over(other), abs(q.decimal) < 1_000_000_000_000 else { return nil }
      return q.rounded(.down).times(other).flatMap { plus($0.negated) }
    }
    // Long division, a few digits at a time, so that every step stays exact.
    var divisor = Self.compact(abs(other.decimal))
    var rest = Value(abs(decimal))
    let keep = max(1, min(18, Self.capacity - Self.digits(divisor)))
    while rest.decimal >= divisor {
      var q = Decimal(), step = Decimal()
      guard NSDecimalDivide(&q, &rest.decimal, &divisor, .down) != .overflow, !q.isNaN else { return nil }
      NSDecimalRound(&step, &q, min(0, keep - 1 - Self.magnitude(q)), .down)
      guard step > 0, let part = Value(step).times(Value(divisor)),
        let next = rest.plus(part.negated), next.exact
      else { return nil }
      rest = next
    }
    if decimal < 0 { rest = rest.negated }
    let crosses = rest.decimal != 0 && (rest.decimal < 0) != (other.decimal < 0)
    return crosses ? rest.plus(other) : rest
  }
  func power(_ other: Value) -> Value? {
    guard let n = other.integer, (-1024...1024).contains(n) else {
      return Value(double: pow(double, other.double))
    }
    var result = Value(1), base = self, left = abs(n)
    while left > 0 {
      if left & 1 == 1 {
        guard let next = result.times(base) else { return nil }
        result = next
      }
      left >>= 1
      if left > 0 {
        guard let next = base.times(base) else { return nil }
        base = next
      }
    }
    return n < 0 ? Value(1).over(result) : result
  }
  var factorial: Value? {
    guard let n = integer, (0...100).contains(n) else { return nil }
    var result = Value(1)
    for i in stride(from: 2, through: n, by: 1) {
      guard let next = result.times(Value(Decimal(i))) else { return nil }
      result = next
    }
    return result
  }

  // MARK: Display

  private static func digits(_ d: Decimal) -> Int { d.significand.description.count }
  /// Power of ten of the leading digit.
  private static func magnitude(_ d: Decimal) -> Int { d.exponent + digits(d) - 1 }
  private static func round(_ d: Decimal, digits: Int) -> Decimal {
    guard d != 0 else { return 0 }
    var from = d
    var to = Decimal()
    NSDecimalRound(&to, &from, digits - 1 - magnitude(d), .plain)
    return compact(to)
  }
  /// Exact results keep their digits. Others show 12, or scientific form at the extremes.
  /// No digit grouping: the same text is copied.
  var formatted: String {
    guard decimal != 0 else { return "0" }
    let d = Self.compact(decimal)
    let size = Self.magnitude(d)
    if exact, size < 40, d.exponent >= 0 || Self.digits(d) <= 20 { return d.description }
    if size >= 15 || size < -9 {
      let r = Self.round(d, digits: 12)
      let power = Self.magnitude(r)
      let mantissa = Decimal(sign: r.sign, exponent: r.exponent - power, significand: r.significand)
      return "\(Self.round(mantissa, digits: 12))e\(power)"
    }
    return Self.round(d, digits: max(12, size + 3)).description
  }
}

/// Recursive descent. Any leftover or unknown text fails the whole parse.
private struct Parser {
  private let chars: [Character]
  private var i = 0
  /// Something was computed, so the answer is more than the number typed.
  private(set) var calculated = false

  init(_ text: String) { chars = Array(text.lowercased()) }

  mutating func parse() -> Value? {
    guard let value = sum() else { return nil }
    skip()
    return i == chars.count ? value : nil
  }

  private mutating func skip() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
  private func peek(_ offset: Int = 0) -> Character? {
    chars.indices.contains(i + offset) ? chars[i + offset] : nil
  }
  private mutating func take(_ options: String) -> Bool {
    skip()
    guard let c = peek(), options.contains(c) else { return false }
    i += 1
    return true
  }
  private static func letter(_ c: Character?) -> Bool { c.map { ("a"..."z").contains($0) } ?? false }
  private static func digit(_ c: Character?) -> Bool { c.map { ("0"..."9").contains($0) } ?? false }
  private static func word(_ text: ArraySlice<Character>) -> String { String(text.prefix { letter($0) }) }
  private static func named(_ word: String) -> Bool {
    word == "pi" || word == "e" || functions[word] != nil
  }
  private mutating func take(word expected: String) -> Bool {
    skip()
    guard Self.word(chars[i...]) == expected else { return false }
    i += expected.count
    return true
  }

  private mutating func sum() -> Value? {
    guard var left = product() else { return nil }
    while true {
      let minus: Bool
      if take("+") { minus = false } else if take("-−–") { minus = true } else { return left }
      guard var right = product() else { return nil }
      if right.percent, !left.percent {
        guard let share = left.times(right) else { return nil }
        right = share
      }
      guard var next = left.plus(minus ? right.negated : right) else { return nil }
      next.percent = false
      left = next
      calculated = true
    }
  }

  private mutating func product() -> Value? {
    guard var left = unary() else { return nil }
    while true {
      var next: Value?
      if takeTimes() || startsImplicitFactor() || (left.percent && take(word: "of")) {
        if let right = unary() { next = left.times(right) }
      } else if take("/÷") {
        if let right = unary() { next = left.over(right) }
      } else if take("%") || take(word: "mod") {
        // postfix() leaves "%" here only when an operand follows it.
        if let right = unary() { next = left.modulo(right) }
      } else if left.percent, take(word: "off") {
        if let right = unary() { next = Value(1).plus(left.negated)?.times(right) }
      } else {
        return left
      }
      guard var value = next else { return nil }
      value.percent = false
      left = value
      calculated = true
    }
  }
  private mutating func takeTimes() -> Bool {
    skip()
    if peek() == "x", !Self.letter(peek(1)) {
      i += 1
      return true
    }
    return take("*×·⋅∙")
  }
  /// 2pi, 2(3+4), 3 sqrt(4)
  private mutating func startsImplicitFactor() -> Bool {
    skip()
    guard let c = peek() else { return false }
    return "(√π".contains(c) || Self.named(Self.word(chars[i...]))
  }

  private mutating func unary() -> Value? {
    if take("-−–") { return unary()?.negated }
    if take("+") { return unary() }
    return power()
  }
  private mutating func power() -> Value? {
    guard let base = postfix() else { return nil }
    skip()
    if peek() == "*", peek(1) == "*" { i += 2 } else if !take("^") { return base }
    calculated = true
    return unary().flatMap { base.power($0) }
  }
  private mutating func postfix() -> Value? {
    guard var value = primary() else { return nil }
    while true {
      if take("!") {
        guard let f = value.factorial else { return nil }
        value = f
        calculated = true
      } else if take("°") || take(word: "deg") || take(word: "degrees") {
        guard let r = value.times(Self.pi)?.over(Value(180)) else { return nil }
        value = r
      } else if atPercent() {
        i += 1
        guard let p = value.over(Value(100)) else { return nil }
        value = p
        value.percent = true
        calculated = true
      } else {
        return value
      }
    }
  }
  /// "%" is a percentage unless an operand follows it: 10% + 1, but 10 % 3.
  private mutating func atPercent() -> Bool {
    skip()
    guard peek() == "%" else { return false }
    let rest = chars[(i + 1)...].drop { $0.isWhitespace }
    guard let c = rest.first else { return true }
    return !Self.digit(c) && !"(.√π".contains(c) && !Self.named(Self.word(rest))
  }

  private typealias Function = (Value) -> Value?
  private static let pi = Value(Decimal.pi, exact: false)
  private static func via(_ f: @escaping (Double) -> Double) -> Function {
    { Value(double: f($0.double)) }
  }
  /// Exact when the root is, so sqrt(144) stays exact.
  private static func root(_ n: Decimal, _ f: @escaping (Double) -> Double) -> Function {
    { x in
      guard var r = Value(double: f(x.double)) else { return nil }
      let check = Value(r.decimal).power(Value(n))
      r.exact = x.exact && check?.exact == true && check?.decimal == x.decimal
      return r
    }
  }
  /// sin(pi) is 0, and tan(90°) has no value.
  private static func trig(_ f: @escaping (Double) -> Double) -> Function {
    { x in
      let y = f(x.double)
      return abs(y) > 1e15 ? nil : Value(double: abs(y) < 1e-15 ? 0 : y)
    }
  }
  /// These also work without parentheses: sqrt 16.
  private static let bare: Set<String> = ["sqrt", "cbrt", "ln", "log", "sin", "cos", "tan"]
  private static let functions: [String: Function] = [
    "sqrt": root(2) { $0.squareRoot() }, "cbrt": root(3) { Foundation.cbrt($0) },
    "abs": { $0.decimal < 0 ? $0.negated : $0 },
    "round": { $0.rounded(.plain) }, "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) },
    "ln": via { Foundation.log($0) }, "log": via { Foundation.log10($0) },
    "exp": via { Foundation.exp($0) },
    "sin": trig { Foundation.sin($0) }, "cos": trig { Foundation.cos($0) },
    "tan": trig { Foundation.tan($0) },
    "asin": via { Foundation.asin($0) }, "acos": via { Foundation.acos($0) },
    "atan": via { Foundation.atan($0) },
  ]

  private mutating func primary() -> Value? {
    skip()
    guard let c = peek() else { return nil }
    if Self.digit(c) || c == "." { return number() }
    if take("(") {
      guard var value = sum(), take(")") else { return nil }
      value.percent = false
      return value
    }
    if take("π") { return Self.pi }
    if take("√") {
      calculated = true
      return postfix().flatMap { Self.functions["sqrt"]?($0) }
    }
    let name = Self.word(chars[i...])
    i += name.count
    if name == "pi" { return Self.pi }
    if name == "e" { return Value(double: M_E) }
    guard var function = Self.functions[name] else { return nil }
    if name == "log" {
      if String(chars[i...].prefix(2)) == "2(" {
        i += 1
        function = Self.via { Foundation.log2($0) }
      } else if String(chars[i...].prefix(3)) == "10(" {
        i += 2
      }
    }
    calculated = true
    skip()
    if peek() == "(" { return primary().flatMap { function($0) } }
    return Self.bare.contains(name) ? postfix().flatMap { function($0) } : nil
  }

  /// The 1/2 in "2 1/2". Only a proper fraction after a space.
  private mutating func properFraction() -> Value? {
    guard
      let match = String(chars[i...]).firstMatch(of: #/^\s+([0-9]{1,4})\/([0-9]{1,4})(?![0-9.,])/#),
      let top = Int(match.1), let bottom = Int(match.2), top > 0, top < bottom
    else { return nil }
    i += match.0.count
    return Value(Decimal(top)).over(Value(Decimal(bottom)))
  }

  private mutating func number() -> Value? {
    if peek() == "0", peek(1) == "x", peek(2)?.isHexDigit == true {
      let hex = String(chars[(i + 2)...].prefix { $0.isHexDigit })
      i += 2 + hex.count
      calculated = true
      return UInt64(hex, radix: 16).map { Value(Decimal($0)) }
    }
    var whole = String(chars[i...].prefix { Self.digit($0) || $0 == "," })
    i += whole.count
    if whole.contains(",") {
      // Thousands separators only; 1,5 is ambiguous.
      let groups = whole.split(separator: ",", omittingEmptySubsequences: false)
      guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 })
      else { return nil }
      whole = groups.joined()
    }
    var fraction = ""
    if peek() == "." {
      i += 1
      fraction = String(chars[i...].prefix { Self.digit($0) })
      i += fraction.count
    }
    guard !whole.isEmpty || !fraction.isEmpty else { return nil }
    if fraction.isEmpty, let part = properFraction() {
      calculated = true
      return Decimal(string: whole, locale: posix).flatMap { Value($0).plus(part) }
    }
    var exponent = ""
    if peek() == "e" {
      let sign = peek(1) == "-" || peek(1) == "+" ? 1 : 0
      let digits = String(chars[(i + 1)...].dropFirst(sign).prefix { Self.digit($0) })
      if !digits.isEmpty {
        guard digits.count <= 2 else { return nil }
        exponent = "e" + (peek(1) == "-" ? "-" : "") + digits
        i += 1 + sign + digits.count
      }
    }
    let significant = (whole + fraction).drop { $0 == "0" }.count
    let literal = (whole.isEmpty ? "0" : whole) + (fraction.isEmpty ? "" : "." + fraction) + exponent
    guard let d = Decimal(string: literal, locale: posix), !d.isNaN else { return nil }
    return Value(d, exact: significant <= 38)
  }
}

private enum Units {
  enum Dimension {
    case length, mass, temperature, volume, area, speed, time, data, rate, energy, power, pressure, angle
  }
  /// base = value * factor + offset
  struct Unit {
    let dimension: Dimension
    let symbol: String
    let factor: Decimal
    let offset: Decimal
  }

  /// "5 mi to km", "72f in c", "5 ft 10 in to cm", "1/2 cup as ml"
  static func convert(_ text: String) -> String? {
    guard text.contains(where: \.isNumber) else { return nil }
    var words = text.replacingOccurrences(of: "->", with: " to ")
      .replacingOccurrences(of: "→", with: " to ").split(whereSeparator: \.isWhitespace).map(String.init)
    if words.first?.lowercased() == "convert" { words.removeFirst() }
    // Last first: in "10 in in cm" the second "in" is the connector.
    for i in words.indices.reversed()
    where i > 0 && ["to", "in", "into", "as"].contains(words[i].lowercased()) {
      guard let named = find(words[(i + 1)...].joined(separator: " ")) else { continue }
      let from = words[..<i].joined(separator: " ")
      var target = named
      var found = quantity(from, for: named)
      if found == nil, let other = alternate(named) {
        target = other
        found = quantity(from, for: other)
      }
      guard let (value, source) = found else { continue }
      let base = value.times(Value(source.factor))?.plus(Value(source.offset - target.offset))
      return base?.over(Value(target.factor)).map { $0.formatted + " " + target.symbol }
    }
    return nil
  }

  private static func quantity(_ text: String, for target: Unit) -> (Value, Unit)? {
    if let total = compound(text, target.dimension) { return total }
    // Longest unit first, so "5 sq ft" is not feet.
    for start in text.indices.dropFirst() where !text[start].isWhitespace {
      guard var unit = find(String(text[start...])) else { continue }
      unit = fitting(unit, target.dimension)
      guard unit.dimension == target.dimension else { continue }
      var parser = Parser(String(text[..<start]))
      if let value = parser.parse() { return (value, unit) }
    }
    return nil
  }

  /// The other reading of an abbreviation: fluid ounces, and m for minutes.
  private static func alternate(_ unit: Unit) -> Unit? {
    switch unit.symbol {
    case "oz": return find("fl oz")
    case "m": return find("min")
    default: return nil
    }
  }
  /// "8 oz to ml" means fluid ounces and "1h 30m to min" means minutes.
  private static func fitting(_ unit: Unit, _ dimension: Dimension) -> Unit {
    guard unit.dimension != dimension, let other = alternate(unit), other.dimension == dimension
    else { return unit }
    return other
  }

  /// 5 ft 10 in, 5'10", 6 lb 3 oz, 1 h 30 min: each unit smaller than the one before.
  /// The inch mark may be left off: 5'11, 5 ft 11.
  private static func compound(_ text: String, _ dimension: Dimension) -> (Value, Unit)? {
    guard dimension != .temperature else { return nil }
    func numeric(_ c: Character) -> Bool { ("0"..."9").contains(c) || c == "." || c == "," }
    var rest = Substring(text), total = Value(0), previous: Unit?, count = 0
    while !rest.isEmpty {
      let number = rest.prefixMatch(of: #/[0-9.,]+(\s+[0-9]+\/[0-9]+)?/#)?.0 ?? ""
      rest = rest.dropFirst(number.count)
      let name = rest.prefix { !numeric($0) }
      rest = rest.dropFirst(name.count)
      var parser = Parser(String(number))
      guard let value = parser.parse() else { return nil }
      let bareInches =
        name.isEmpty && rest.isEmpty && previous?.symbol == "ft" && value.decimal < 12
      guard
        let unit = find(bareInches ? "in" : name.trimmingCharacters(in: .whitespaces))
          .map({ fitting($0, dimension) }),
        unit.dimension == dimension, previous.map({ $0.factor > unit.factor }) ?? true,
        let next = value.times(Value(unit.factor)).flatMap({ total.plus($0) })
      else { return nil }
      total = next
      previous = unit
      count += 1
    }
    return count > 1 ? (total, Unit(dimension: dimension, symbol: "", factor: 1, offset: 0)) : nil
  }

  private static func find(_ name: String) -> Unit? {
    // Case matters for Mb and MB; otherwise fall back to lowercase.
    table[name] ?? table[name.lowercased()]
  }

  private static let table: [String: Unit] = {
    var out = [String: Unit]()
    func d(_ s: String) -> Decimal { Decimal(string: s, locale: posix)! }
    func add(
      _ dimension: Dimension, _ symbol: String, _ factor: Decimal, _ names: String, offset: Decimal = 0
    ) {
      let unit = Unit(dimension: dimension, symbol: symbol, factor: factor, offset: offset)
      for name in names.components(separatedBy: "|") + [symbol] {
        assert(out[name] == nil || out[name]?.symbol == symbol, "Duplicate unit \(name)")
        out[name] = unit
      }
    }
    add(.length, "nm", d("0.000000001"), "nanometer|nanometers|nanometre|nanometres")
    add(.length, "µm", d("0.000001"), "um|μm|micron|microns|micrometer|micrometers|micrometre|micrometres")
    add(.length, "mm", d("0.001"), "millimeter|millimeters|millimetre|millimetres|밀리미터|밀리")
    add(.length, "cm", d("0.01"), "centimeter|centimeters|centimetre|centimetres|센티미터|센티|센치")
    add(.length, "m", 1, "meter|meters|metre|metres|미터")
    add(.length, "km", 1000, "kilometer|kilometers|kilometre|kilometres|kms|킬로미터")
    add(.length, "in", d("0.0254"), "inch|inches|\"|”|″|′′|인치")
    add(.length, "ft", d("0.3048"), "foot|feet|'|’|′|피트")
    add(.length, "yd", d("0.9144"), "yard|yards|yds|야드")
    add(.length, "mi", d("1609.344"), "mile|miles|마일")
    add(.length, "nmi", 1852, "nautical mile|nautical miles|해리")
    add(.mass, "µg", d("0.000001"), "ug|μg|mcg|microgram|micrograms")
    add(.mass, "mg", d("0.001"), "milligram|milligrams|밀리그램")
    add(.mass, "g", 1, "gram|grams|그램|그람")
    add(.mass, "kg", 1000, "kilogram|kilograms|kilo|kilos|kgs|킬로그램|킬로그람")
    add(.mass, "t", 1_000_000, "ton|tons|tonne|tonnes|metric ton|metric tons|톤")
    add(.mass, "oz", d("28.349523125"), "ounce|ounces|온스")
    add(.mass, "lb", d("453.59237"), "lbs|pound|pounds|파운드")
    add(.mass, "st", d("6350.29318"), "stone|stones")
    add(.mass, "US ton", d("907184.74"), "us ton|us tons|short ton|short tons")
    // Fahrenheit is the base because C and K convert to it without repeating decimals.
    add(.temperature, "°F", 1, "f|°f|fahrenheit|deg f|degrees f|degrees fahrenheit|화씨|화씨도")
    add(.temperature, "°C", d("1.8"), "c|°c|celsius|centigrade|deg c|degrees c|degrees celsius|섭씨|섭씨도|도", offset: 32)
    add(.temperature, "K", d("1.8"), "k|kelvin|kelvins|켈빈", offset: d("-459.67"))
    add(.volume, "mL", 1, "ml|cc|cm^3|cm3|milliliter|milliliters|millilitre|millilitres|밀리리터")
    add(.volume, "cL", 10, "cl|centiliter|centiliters|centilitre|centilitres")
    add(.volume, "dL", 100, "dl|deciliter|deciliters|decilitre|decilitres")
    add(.volume, "L", 1000, "l|liter|liters|litre|litres|리터")
    add(.volume, "m³", 1_000_000, "m^3|m3|cubic meter|cubic meters|cubic metre|cubic metres")
    add(.volume, "in³", d("16.387064"), "in^3|in3|cubic inch|cubic inches")
    add(.volume, "ft³", d("28316.846592"), "ft^3|ft3|cubic foot|cubic feet")
    add(.volume, "tsp", d("4.92892159375"), "teaspoon|teaspoons|티스푼|작은술")
    add(.volume, "tbsp", d("14.78676478125"), "tablespoon|tablespoons|테이블스푼|큰술")
    add(.volume, "fl oz", d("29.5735295625"), "floz|fluid ounce|fluid ounces")
    add(.volume, "cup", d("236.5882365"), "cups|컵")
    add(.volume, "pt", d("473.176473"), "pint|pints")
    add(.volume, "qt", d("946.352946"), "quart|quarts")
    add(.volume, "gal", d("3785.411784"), "gallon|gallons|us gal|us gallon|us gallons|갤런")
    add(.volume, "UK gal", d("4546.09"), "uk gal|uk gallon|uk gallons|imperial gallon|imperial gallons")
    add(.area, "mm²", d("0.000001"), "mm^2|mm2|sq mm|square millimeter|square millimeters")
    add(.area, "cm²", d("0.0001"), "cm^2|cm2|sq cm|square centimeter|square centimeters|square centimetres")
    add(.area, "m²", 1, "m^2|m2|sqm|sq m|square meter|square meters|square metre|square metres|제곱미터|평방미터")
    add(.area, "km²", 1_000_000, "km^2|km2|sq km|square kilometer|square kilometers|square kilometres|제곱킬로미터")
    add(.area, "in²", d("0.00064516"), "in^2|in2|sq in|square inch|square inches")
    add(.area, "ft²", d("0.09290304"), "ft^2|ft2|sqft|sq ft|square foot|square feet")
    add(.area, "yd²", d("0.83612736"), "yd^2|yd2|sq yd|square yard|square yards")
    add(.area, "mi²", d("2589988.110336"), "mi^2|mi2|sq mi|square mile|square miles")
    add(.area, "acres", d("4046.8564224"), "acre|ac|에이커")
    add(.area, "ha", 10000, "hectare|hectares|헥타르")
    add(.area, "평", Decimal(400) / Decimal(121), "pyeong|py")
    // Speeds in metres per hour, so km/h is exact.
    add(.speed, "km/h", 1000, "kmh|kph|kmph|kilometers per hour|kilometres per hour")
    add(.speed, "m/s", 3600, "mps|meters per second|metres per second")
    add(.speed, "mph", d("1609.344"), "mi/h|miles per hour")
    add(.speed, "ft/s", d("1097.28"), "fps|feet per second")
    add(.speed, "kn", 1852, "knot|knots|kt|kts")
    add(.time, "ns", d("0.000000001"), "nanosecond|nanoseconds")
    add(.time, "µs", d("0.000001"), "us|μs|microsecond|microseconds")
    add(.time, "ms", d("0.001"), "millisecond|milliseconds")
    add(.time, "s", 1, "sec|secs|second|seconds|초")
    add(.time, "min", 60, "mins|minute|minutes|분")
    add(.time, "h", 3600, "hr|hrs|hour|hours|시간")
    add(.time, "days", 86400, "d|day|일")
    add(.time, "weeks", 604800, "wk|wks|week|주|주일")
    add(.time, "months", 2_628_000, "mo|mos|month|개월|달")
    add(.time, "years", 31_536_000, "yr|yrs|year|년")
    add(.data, "bits", 1, "bit")
    add(.data, "B", 8, "b|byte|bytes")
    add(.rate, "bps", 1, "bit/s|bits/s")
    add(.rate, "B/s", 8, "b/s|bytes/s")
    var decimal: Decimal = 1, binary: Decimal = 1
    for word in ["kilo", "mega", "giga", "tera", "peta"] {
      let low = String(word.prefix(1)), up = low.uppercased(), binaryWord = word.prefix(2) + "bi"
      decimal *= 1000
      binary *= 1024
      // Lowercase "mb" is taken as megabytes; "Mb" is megabits.
      add(.data, up + "B", decimal * 8, "\(low)b|\(low)B|\(word)byte|\(word)bytes")
      add(.data, up + "b", decimal, "\(low)bit|\(word)bit|\(word)bits")
      add(.data, up + "iB", binary * 8, "\(low)ib|\(binaryWord)byte|\(binaryWord)bytes")
      add(.rate, up + "B/s", decimal * 8, "\(low)b/s|\(low)B/s")
      add(.rate, up + "bps", decimal, "\(low)bps|\(up)b/s|\(low)bit/s")
    }
    add(.energy, "J", 1, "j|joule|joules")
    add(.energy, "kJ", 1000, "kj|kilojoule|kilojoules")
    add(.energy, "cal", d("4.184"), "calorie|calories|칼로리")
    add(.energy, "kcal", 4184, "Cal|kilocalorie|kilocalories|킬로칼로리")
    add(.energy, "Wh", 3600, "wh|watt hour|watt hours")
    add(.energy, "kWh", 3_600_000, "kwh|kilowatt hour|kilowatt hours")
    add(.energy, "BTU", d("1055.05585262"), "btu|btus")
    add(.power, "mW", d("0.001"), "mw|milliwatt|milliwatts")
    add(.power, "W", 1, "w|watt|watts")
    add(.power, "kW", 1000, "kw|kilowatt|kilowatts")
    add(.power, "MW", 1_000_000, "megawatt|megawatts")
    add(.power, "hp", d("745.69987158227022"), "horsepower")
    add(.pressure, "Pa", 1, "pa|pascal|pascals")
    add(.pressure, "hPa", 100, "hpa|mbar|millibar|millibars")
    add(.pressure, "kPa", 1000, "kpa|kilopascal|kilopascals")
    add(.pressure, "MPa", 1_000_000, "mpa|megapascal|megapascals")
    add(.pressure, "bar", 100_000, "bars")
    add(.pressure, "atm", 101_325, "atmosphere|atmospheres")
    add(.pressure, "psi", d("6894.757293168361"), "lb/in^2")
    add(.pressure, "mmHg", d("133.322387415"), "mmhg")
    add(.angle, "°", 1, "deg|degree|degrees")
    add(.angle, "rad", Decimal(180) / Decimal.pi, "radian|radians")
    return out
  }()
}

/// Korean sums and conversions, put the way the calculator reads them: "5만원 달러로" → "50000 KRW to USD",
/// "100의 20%" → "20% of 100", "3 더하기 4" → "3 + 4". Several readings when a word means two things.
enum KoreanSums {
  private static func pattern(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
  private static let big = pattern(#"(?:\d[\d,]*(?:\.\d+)?\s?(?:억|천만|백만|십만|만|천|백)\s?)+(?:\d[\d,]*)?(?!\s*(?:분의))"#)
  private static let digits = pattern(#"(\d[\d,]*(?:\.\d+)?)\s?(억|천만|백만|십만|만|천|백)?"#)
  private static let part = pattern(#"^(.+?)의\s*(-?[\d.]+)\s*%$"#)
  private static let degrees = pattern(#"(섭씨|화씨)\s*(-?[\d.]+)\s*도?"#)
  private static let into = pattern(#"^(.*\d.*?)(?:에서|은|는|을|를)?\s+(?:몇\s*)?(\S+)$"#)
  private static let money = pattern(#"^(-?[\d.,]+)\s*(\S+) to (\S+)$"#)
  private static let scale: [String: Decimal] = ["억": 100_000_000, "천만": 10_000_000, "백만": 1_000_000, "십만": 100_000, "만": 10_000, "천": 1000, "백": 100]
  private static let currencies = [
    "원": "KRW", "한국돈": "KRW", "달러": "USD", "불": "USD", "유로": "EUR", "엔": "JPY", "엔화": "JPY", "위안": "CNY", "파운드": "GBP", "프랑": "CHF", "바트": "THB", "루피": "INR",
    "홍콩달러": "HKD", "싱가포르달러": "SGD", "호주달러": "AUD", "캐나다달러": "CAD", "페소": "PHP", "링깃": "MYR", "루피아": "IDR",
  ]
  private static let signs: [(String, String)] = [("더하기", "+"), ("빼기", "-"), ("곱하기", "*"), ("나누기", "/"), ("퍼센트", "%"), ("프로", "%")]

  static func readings(_ typed: String) -> [String] {
    let hangul = typed.unicodeScalars.contains { (0xac00...0xd7a3).contains($0.value) || (0x1100...0x11ff).contains($0.value) }
    guard hangul, typed.contains(where: \.isNumber) else { return [] }
    var text = typed.precomposedStringWithCanonicalMapping.trimmingCharacters(in: CharacterSet(charactersIn: " ?="))
    for end in [" 얼마", "얼마야", " 몇"] where text.hasSuffix(end) { text = String(text.dropLast(end.count)) }
    for (word, sign) in signs where text.contains(word) { text = text.replacingOccurrences(of: word, with: sign) }
    // 1만 5천 is one number
    for m in big.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
      guard let at = Range(m.range, in: text) else { continue }
      let run = String(text[at])
      var total = Decimal(0)
      for d in digits.matches(in: run, range: NSRange(run.startIndex..., in: run)) {
        guard let n = Range(d.range(at: 1), in: run).flatMap({ Decimal(string: run[$0].replacingOccurrences(of: ",", with: "")) }) else { continue }
        total += n * (Range(d.range(at: 2), in: run).flatMap { scale[String(run[$0])] } ?? 1)
      }
      text.replaceSubrange(at, with: "\(total)" + (run.last == " " ? " " : ""))
    }
    func groups(_ p: NSRegularExpression, _ s: String) -> [String]? {
      p.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).map { m in (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" } }
    }
    if let g = groups(part, text) { return ["\(g[1])% of \(g[0])"] }
    text = degrees.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$2 $1")
    var out = [text]
    if let g = groups(into, text) {
      // 로 may end the unit's own name (킬로), so the whole word is tried first
      let ends = [g[1]] + ["으로", "로"].filter { g[1].hasSuffix($0) && g[1].count > $0.count }.map { String(g[1].dropLast($0.count)) }
      for to in ends {
        let both = g[0] + " to " + to
        // 킬로 is a weight or a distance
        if both.range(of: "킬로(?![가-힣])", options: .regularExpression) != nil {
          out += ["kg", "km"].map { both.replacingOccurrences(of: "킬로(?![가-힣])", with: $0, options: .regularExpression) }
        } else { out.append(both) }
        if let m = groups(money, both), let a = currencies[m[1]] ?? code(m[1]), let b = currencies[m[2]] ?? code(m[2]) { out.append("\(m[0]) \(a) to \(b)") }
      }
    }
    return out
  }
  private static func code(_ s: String) -> String? { s.count == 3 && s.allSatisfy { $0.isASCII && $0.isLetter } ? s : nil }
}
