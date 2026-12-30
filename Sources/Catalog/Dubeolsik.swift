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
}
