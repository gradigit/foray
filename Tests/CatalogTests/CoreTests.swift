import XCTest
@testable import Catalog
final class CoreTests: XCTestCase {
  func testTheCSearchFollowsTheRules() {
    var g = SystemRandomNumberGenerator(); let syl = ["ca","len","dar","ter","mi","nal","sys","tem","go","ph","er","캘","린","더","메모","ㅎ","é","X","Pro ","-","_"," ","/","\u{3000}",".","3","1","+","#","ß","님","ㅅ","ㄳ","설정"]
    func word(_ n: Int) -> String { (0..<Int.random(in: 1...n, using: &g)).map { _ in syl.randomElement(using: &g)! }.joined() }
    var checked = 0, hits = 0
    for round in 0..<120 {
      let items = (0..<Int.random(in: 0...180, using: &g)).map { Command(word(5) + ($0 % 3 == 0 ? " App" : ""), "/t/\($0 / 2)", aliases: Bool.random(using: &g) ? nil : (0..<Int.random(in: 0...2, using: &g)).map { _ in word(2) }) }
      var c = Catalog(items, matchLayouts: round % 4 != 0)
      if round % 2 == 0 { c.setBoosts(Dictionary(uniqueKeysWithValues: (0..<20).map { ("/t/\($0)", Int.random(in: 0...120, using: &g)) })) }
      for _ in 0..<60 {
        var q = word(3); if Bool.random(using: &g), let n = items.randomElement(using: &g)?.name { q = String(n.prefix(Int.random(in: 1...8, using: &g))); if q.count > 3 && Bool.random(using: &g) { var a = Array(q); a.swapAt(1, 2); q = String(a) } }
        let learned = Bool.random(using: &g) ? [:] : Dictionary(uniqueKeysWithValues: (0..<5).map { ("/t/\($0 * 7)", Int.random(in: -3...40, using: &g)) }), limit = [1, 8, 128].randomElement(using: &g)!
        let a = c.reference(q, limit: limit, learned: learned), b = c.search(q, limit: limit, learned: learned)
        checked += 1; hits += a.count
        if a.map({ $0.name + $0.target }) != b.map({ $0.name + $0.target }) { XCTFail("differs for [\(q)] limit \(limit): \(a.prefix(4).map(\.name)) / \(b.prefix(4).map(\.name))"); return }
      }
    }
    XCTAssertGreaterThan(hits, 5000)
    XCTAssertEqual(checked, 7200)
  }
}
