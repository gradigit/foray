import Foundation

// Physical US keys on a standard Korean two-set layout. Canonical decomposition
// splits syllables. Compound vowels and final clusters still need two keys.
// Shift is folded just like case in the launcher's ordinary search.
public enum Dubeolsik {
  private static let leading = "rrseefaqqttdwwczxvg".map(String.init)
  private static let vowels = [
    "k", "o", "i", "o", "j", "p", "u", "p", "h", "hk", "ho", "hl", "y", "n", "nj", "np", "nl", "b",
    "m", "ml", "l",
  ]
  private static let finals = [
    "r", "r", "rt", "s", "sw", "sg", "e", "f", "fr", "fa", "fq", "ft", "fx", "fv", "fg", "a", "q",
    "qt", "t", "t", "d", "w", "c", "z", "x", "v", "g",
  ]
  private static let consonants = [
    "r", "r", "rt", "s", "sw", "sg", "e", "e", "f", "fr", "fa", "fq", "ft", "fx", "fv", "fg", "a",
    "q", "q", "qt", "t", "t", "d", "w", "w", "c", "z", "x", "v", "g",
  ]

  public static func keys(_ text: String) -> String? {
    guard
      text.unicodeScalars.contains(where: {
        switch $0.value {
        case 0xac00...0xd7a3, 0x1100...0x1112, 0x1161...0x1175, 0x11a8...0x11c2, 0x3131...0x3163:
          return true
        default: return false
        }
      })
    else { return nil }
    var result = ""
    for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
      let n = Int(scalar.value)
      switch n {
      case 0x1100...0x1112: result += leading[n - 0x1100]
      case 0x1161...0x1175: result += vowels[n - 0x1161]
      case 0x11a8...0x11c2: result += finals[n - 0x11a8]
      case 0x3131...0x314e: result += consonants[n - 0x3131]
      case 0x314f...0x3163: result += vowels[n - 0x314f]
      default: result.unicodeScalars.append(scalar)
      }
    }
    return result
  }

  private static let places: [Character: UInt32] = [
    "r": 0, "R": 1, "s": 2, "e": 3, "E": 4, "f": 5, "a": 6, "q": 7, "Q": 8, "t": 9, "T": 10, "d": 11, "w": 12, "W": 13, "c": 14, "z": 15, "x": 16, "v": 17, "g": 18,
  ]
  /// What these keys write with the Korean layout on: ghldml → 회의. Nil unless it is whole syllables.
  public static func hangul(_ keys: String) -> String? {
    let k = Array(keys), vowel = Set("koiOjpuPhynbml")
    func sound(_ i: Int, _ n: Int, _ table: [String]) -> Int? { i + n <= k.count ? table.firstIndex(of: String(k[i..<i + n])) : nil }
    var out = "", i = 0
    while i < k.count {
      guard let first = places[k[i]] else { return nil }
      i += 1
      let middle: Int
      if let two = sound(i, 2, vowels) { (middle, i) = (two, i + 2) } else if i < k.count, k[i] == "O" || k[i] == "P" { (middle, i) = (k[i] == "O" ? 3 : 7, i + 1) } else if let one = sound(i, 1, vowels) { (middle, i) = (one, i + 1) } else { return nil }
      func free(_ at: Int) -> Bool { at >= k.count || !vowel.contains(k[at]) }
      var last = 0
      for n in [2, 1] where free(i + n) {
        // ㄲ and ㅆ have keys of their own
        let found = n == 1 && i < k.count && k[i] == "R" ? 1 : n == 1 && i < k.count && k[i] == "T" ? 19 : sound(i, n, finals)
        if let found { (last, i) = (found + 1, i + n); break }
      }
      out.unicodeScalars.append(Unicode.Scalar(0xac00 + (first * 21 + UInt32(middle)) * 28 + UInt32(last))!)
    }
    return out.isEmpty ? nil : out
  }

  // MARK: First consonants (초성): ㅅㅈ finds 설정

  private static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)
  /// Typing ㄱ and ㅅ shows ㄳ.
  private static let pairs: [Unicode.Scalar: String] = [
    "ㄳ": "ㄱㅅ", "ㄵ": "ㄴㅈ", "ㄶ": "ㄴㅎ", "ㄺ": "ㄹㄱ", "ㄻ": "ㄹㅁ", "ㄼ": "ㄹㅂ", "ㄽ": "ㄹㅅ", "ㄾ": "ㄹㅌ", "ㄿ": "ㄹㅍ", "ㅀ": "ㄹㅎ", "ㅄ": "ㅂㅅ",
  ]
  /// The typed consonants one by one, if there are two or more and nothing else.
  static func consonants(_ text: String) -> String? {
    var out = ""
    for s in text.unicodeScalars where !s.properties.isWhitespace {
      guard (0x3131...0x314e).contains(s.value) else { return nil }
      if let pair = pairs[s] { out += pair } else { out.unicodeScalars.append(s) }
    }
    return out.unicodeScalars.count > 1 ? out : nil
  }
  /// The first consonants of a name, from each of its words on: "시스템 설정" → ㅅㅅㅌㅅㅈ, ㅅㅈ.
  static func initials(of text: String) -> [String] {
    var words = [String]()
    for word in text.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace || "-_./".contains($0) }) {
      var out = ""
      for s in word.unicodeScalars {
        if (0xac00...0xd7a3).contains(s.value) { out.unicodeScalars.append(initials[Int(s.value - 0xac00) / 588]) } else { out += s.properties.lowercaseMapping }
      }
      words.append(out)
    }
    return words.indices.filter { words[$0].unicodeScalars.contains { (0x3131...0x314e).contains($0.value) } }.map { words[$0...].joined() }
  }
}
