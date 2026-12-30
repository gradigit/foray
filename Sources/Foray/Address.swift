import Catalog
import Foundation

// Real domain endings that are far more often a file name in a launcher query.
// They still open with http(s)://, a www. prefix or a path.
private let fileLikeEndings: Set<String> = ["md", "mov", "py", "zip"]
// Endings shared by real sites (docs.rs, bun.sh) and source files. Only these
// conventional file names stay searches.
private let sourceEndings: Set<String> = ["cc", "rs", "sh"]
private let sourceNames: Set<String> = [
  "build", "deploy", "install", "main", "mod", "run", "setup", "start", "test",
]
// Names that only resolve on this Mac or network, where HTTPS is rarely set up.
private let localEndings: Set<String> = ["internal", "lan", "local", "localhost", "test"]

/// The address to open when `text` is one, or nil when it should stay a search.
/// Without a scheme, public domains get https. Local names and IP addresses get http,
/// which is what dev servers speak.
func typedURL(_ text: String) -> URL? {
  let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
  let scheme = ["https://", "http://"].first {
    text.range(of: $0, options: [.caseInsensitive, .anchored]) != nil
  }
  let body = text.dropFirst(scheme?.count ?? 0)
  let end = body.firstIndex { "/?#".contains($0) } ?? body.endIndex
  let authority = String(body[..<end])
  let rest = body[end...]
  guard !authority.isEmpty, !authority.contains(where: \.isWhitespace) else { return nil }

  let prefix: String
  if let scheme {
    prefix = scheme
  } else {
    // "github.com/foo is down" is a sentence. A query may hold typed spaces.
    let path = rest.prefix { $0 != "?" && $0 != "#" }
    guard !path.contains(where: \.isWhitespace),
      let guess = guessedScheme(authority, hasPath: !path.isEmpty)
    else { return nil }
    prefix = guess
  }
  guard let url = URL(string: prefix + authority.lowercasedHost + escaped(rest)),
    let host = url.host(), host.contains(where: { $0.isLetter || $0.isNumber }),
    (1...65535).contains(url.port ?? 1)
  else { return nil }
  return url
}

private func guessedScheme(_ authority: String, hasPath: Bool) -> String? {
  var host = authority.lowercased()
  var port: Int?
  // The colons inside [::1] belong to the address.
  if let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") {
    let digits = host[host.index(after: colon)...]
    guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
      let number = Int(digits)
    else { return nil }
    port = number
    host = String(host[..<colon])
  }
  let local = port == 443 ? "https://" : "http://"
  if host == "localhost" { return local }
  if host.hasPrefix("["), host.hasSuffix("]") {
    var address = in6_addr()
    return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1 ? local : nil
  }
  if !host.contains("."), let port {
    // devbox:3000 is a server. Makefile:42 and 12:30 are not.
    let name = host.utf8.allSatisfy {
      (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
    }
    return name && host.first?.isLetter == true && (port >= 1024 || port == 80 || port == 443)
      ? local : nil
  }
  guard host.contains("."), !host.contains("@"), !host.contains("%"),
    // Foundation turns names such as 네이버.한국 into their ASCII form.
    let ascii = URL(string: "https://" + host)?.absoluteString.dropFirst(8)
  else { return nil }
  let labels = ascii.split(separator: ".", omittingEmptySubsequences: false)
  guard let ending = labels.last.map(String.init),
    labels.allSatisfy({ label in
      !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
        && label.utf8.allSatisfy {
          (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    })
  else { return nil }
  if ending.allSatisfy(\.isNumber) {
    var address = in_addr()
    return inet_pton(AF_INET, String(ascii), &address) == 1 ? local : nil
  }
  if localEndings.contains(ending) { return local }
  // Registered names cannot contain an underscore, but id_rsa.pub can.
  guard topLevelDomains.contains(ending), !labels.suffix(2).contains(where: { $0.contains("_") }),
    hasPath || labels[0] == "www" || !looksLikeFile(authority, labels.map(String.init), ending)
  else { return nil }
  return "https://"
}

private func looksLikeFile(_ typed: String, _ labels: [String], _ ending: String) -> Bool {
  if fileLikeEndings.contains(ending) { return true }
  guard labels.count == 2 else { return false }
  // Safari.app is a bundle name. linear.app is a site.
  if ending == "app" { return typed.first?.isUppercase == true }
  return sourceEndings.contains(ending) && sourceNames.contains(labels[0])
}

extension String {
  /// Lowercase the host and port, leaving any user:password@ alone.
  fileprivate var lowercasedHost: String {
    let start = lastIndex(of: "@").map { index(after: $0) } ?? startIndex
    return self[..<start] + self[start...].lowercased()
  }
}

/// Percent-encode what a URL cannot hold and keep existing escapes. URL(string:)
/// would encode those a second time as soon as a Korean character sits beside them.
private func escaped(_ text: Substring) -> String {
  let allowed = Set(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~!$&'()*+,;=:@/?".utf8)
  func isHex(_ byte: UInt8) -> Bool {
    (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
  }
  let bytes = Array(text.utf8)
  var out = ""
  var fragment = false
  for (i, byte) in bytes.enumerated() {
    let escape = byte == 37 && i + 2 < bytes.count && isHex(bytes[i + 1]) && isHex(bytes[i + 2])
    let hash = byte == 35 && !fragment
    if hash { fragment = true }
    if escape || hash || allowed.contains(byte) {
      out.unicodeScalars.append(Unicode.Scalar(byte))
    } else {
      out += String(format: "%%%02X", byte)
    }
  }
  return out
}
