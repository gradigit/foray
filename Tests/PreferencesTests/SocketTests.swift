import Foundation
import XCTest
@testable import Foray

/// On a socket in a folder of its own, over made-up state: nothing on this Mac is kept awake.
final class SocketTests: XCTestCase {
  private var folder: URL!
  private var awake: Date?, lid: Date?, display = false, timers = [Timers.Item](), off = Set<Feature>(), lidWhy: String?
  override func setUpWithError() throws {
    folder = URL(fileURLWithPath: "/tmp/foray-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }
  override func tearDown() { try? FileManager.default.removeItem(at: folder) }
  private func host() -> ControlRequests.Host {
    func end(_ m: Int?) -> Date { m.map { Date(timeIntervalSince1970: 1000 + Double($0) * 60) } ?? .distantFuture }
    return .init(
      on: { !self.off.contains($0) }, caffeinated: { self.awake }, lid: { self.lid }, display: { self.display }, timers: { self.timers },
      caffeinate: { on, m in self.awake = on ? end(m) : nil; return nil },
      setLid: { on, m, done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if self.lidWhy == nil { self.lid = on ? end(m) : nil }; done(self.lidWhy) } },
      keepDisplay: { self.display = $0; return nil },
      startTimer: { s, l in self.timers.append(.init(id: self.timers.count + 1, end: Date(timeIntervalSince1970: Double(s)), label: l, seconds: s)) },
      cancelTimer: { id in self.timers.removeAll { $0.id == id } })
  }
  private func serve() -> ControlSocket {
    let requests = ControlRequests(host: host()), s = ControlSocket(folder) { requests.answer($0, $1) }
    s.start()
    return s
  }
  /// The run loop goes on meanwhile, as in the app.
  private func ask(_ text: String) -> [String: Any]? {
    var out: Data?, done = false
    let folder = folder!
    DispatchQueue.global().async { let d = ControlSocket.ask(Data(text.utf8), folder); DispatchQueue.main.async { (out, done) = (d, true) } }
    let limit = Date().addingTimeInterval(5)
    while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
    return out.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
  }
  private func waitForIt() { let limit = Date().addingTimeInterval(3); while ask(#"{"do":"state"}"#) == nil, Date() < limit { usleep(20_000) } }

  func testRequests() throws {
    let s = serve()
    defer { s.stop() }
    waitForIt()
    var a = try XCTUnwrap(ask(#"{"do":"caffeinate","on":true,"minutes":120}"#))
    XCTAssertEqual(a["ok"] as? Bool, true)
    XCTAssertEqual(a["v"] as? Int, 1)
    XCTAssertEqual((a["caffeinate"] as? [String: Any])?["until"] as? Int, 8200)
    a = try XCTUnwrap(ask(#"{"do":"caffeinate","on":true}"#))
    XCTAssertTrue((a["caffeinate"] as? [String: Any])?["until"] is NSNull, "on again stays on, now until stopped")
    a = try XCTUnwrap(ask(#"{"do":"caffeinate","on":false}"#))
    XCTAssertEqual((a["caffeinate"] as? [String: Any])?["on"] as? Bool, false)
    a = try XCTUnwrap(ask(#"{"do":"lidAwake","on":true,"minutes":1}"#))
    XCTAssertEqual((a["lidAwake"] as? [String: Any])?["until"] as? Int, 1060, "answered once it is on")
    a = try XCTUnwrap(ask(#"{"do":"keepDisplayOn","on":true}"#))
    XCTAssertTrue(display)
    _ = ask(#"{"do":"timer","minutes":1.5,"label":"tea: green\nhot"}"#)
    a = try XCTUnwrap(ask(#"{"do":"timer","minutes":10}"#))
    XCTAssertEqual(timers.map(\.seconds), [90, 600])
    XCTAssertEqual((a["timers"] as? [[String: Any]])?.first?["label"] as? String, "tea: green hot")
    a = try XCTUnwrap(ask(#"{"do":"cancelTimer","id":1}"#))
    XCTAssertEqual(timers.map(\.id), [2])
    _ = ask(#"{"do":"cancelTimer","id":"all"}"#)
    XCTAssertTrue(timers.isEmpty)
  }
  func testSaysWhyNot() throws {
    let s = serve()
    defer { s.stop() }
    waitForIt()
    lidWhy = "Battery is at 9%."
    XCTAssertEqual(ask(#"{"do":"lidAwake","on":true}"#)?["why"] as? String, "Battery is at 9%.")
    for bad in ["", "hello", "[]", #"{"do":"shutdown"}"#, #"{"do":"caffeinate"}"#, #"{"do":"caffeinate","on":1}"#, #"{"do":"caffeinate","on":true,"minutes":-5}"#, #"{"do":"timer"}"#, #"{"do":"timer","minutes":"ten"}"#, #"{"do":"timer","minutes":true}"#, #"{"do":"timer","minutes":1e99}"#, #"{"do":"cancelTimer","id":7}"#] {
      let a = ask(bad)
      XCTAssertEqual(a?["ok"] as? Bool, false, bad)
      XCTAssertFalse((a?["why"] as? String ?? "").isEmpty, bad)
    }
    XCTAssertNil(awake)
    XCTAssertTrue(timers.isEmpty)
    off = [.timers]
    XCTAssertTrue((ask(#"{"do":"timer","minutes":1}"#)?["why"] as? String)?.contains("turned off") == true)
  }
  func testOnlyOneHasTheSocketAndTheNextTakesOver() throws {
    try Data("left by a crash".utf8).write(to: folder.appendingPathComponent("control.sock"))
    let first = serve()
    waitForIt()
    let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("control.sock").path)[.posixPermissions] as? Int
    XCTAssertEqual(mode, 0o600)
    var second = 0
    let other = ControlSocket(folder) { _, reply in second += 1; reply(Data("{}".utf8)) }
    other.start()
    usleep(200_000)
    XCTAssertEqual(ask(#"{"do":"state"}"#)?["v"] as? Int, 1)
    XCTAssertEqual(second, 0)
    first.stop()
    waitForIt()
    _ = ask(#"{"do":"state"}"#)
    XCTAssertGreaterThan(second, 0)
    other.stop()
  }
  func testAFolderOthersMayWriteInGetsNone() throws {
    XCTAssertEqual(chmod(folder.path, 0o777), 0)
    let s = serve()
    defer { s.stop() }
    usleep(200_000)
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("control.sock").path))
  }
  func testAnswersFast() throws {
    let s = serve()
    defer { s.stop() }
    waitForIt()
    let folder = folder!
    var times = [Double](), done = false
    DispatchQueue.global(qos: .userInitiated).async {
      for _ in 0..<300 {
        let t = DispatchTime.now().uptimeNanoseconds
        _ = ControlSocket.ask(Data(#"{"do":"state"}"#.utf8), folder)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
      }
      DispatchQueue.main.async { done = true }
    }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    times.sort()
    print("state request ms, p50 p99:", times[150], times[297])
    XCTAssertLessThan(times[150], 5)
  }
}
