import Network
import XCTest

@testable import Foray

/// SpotifyAccount against a pretend Spotify on this Mac. No real account, Keychain, browser or player is touched.
final class SpotifyAccountTests: XCTestCase {
  private final class Pretend {
    struct Ask { let method, path: String, query: [String: String], body, token: String }
    private let listener: NWListener, lock = NSLock()
    private var all: [Ask] = []
    var asks: [Ask] { lock.withLock { all } }
    func count(_ path: String) -> Int { asks.filter { $0.path == path }.count }
    var answer: (Ask) -> (Int, Any, [String: String]) = { _ in (200, [:], [:]) }
    private(set) var base = URL(string: "http://127.0.0.1")!
    init() throws {
      let p = NWParameters.tcp
      p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
      listener = try NWListener(using: p)
      let ready = DispatchSemaphore(value: 0), queue = DispatchQueue(label: "pretend", attributes: .concurrent)
      listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
      listener.newConnectionHandler = { [weak self] c in c.start(queue: queue); self?.read(c, Data()) }
      listener.start(queue: queue)
      ready.wait()
      base = URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!
    }
    func stop() { listener.cancel() }
    private func read(_ c: NWConnection, _ had: Data) {
      c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
        guard let self, let data else { return c.cancel() }
        let now = had + data, text = String(decoding: now, as: UTF8.self)
        guard let end = text.range(of: "\r\n\r\n") else { return self.read(c, now) }
        let lines = text[..<end.lowerBound].components(separatedBy: "\r\n"), body = String(text[end.upperBound...])
        func header(_ n: String) -> String? { lines.first { $0.lowercased().hasPrefix(n + ":") }.map { $0.dropFirst(n.count + 1).trimmingCharacters(in: .whitespaces) } }
        if body.utf8.count < Int(header("content-length") ?? "0")! { return self.read(c, now) }
        let first = lines[0].split(separator: " ").map(String.init), url = URLComponents(string: first[1])!
        let ask = Ask(method: first[0], path: url.path, query: Dictionary(uniqueKeysWithValues: (url.queryItems ?? []).map { ($0.name, $0.value ?? "") }), body: body, token: header("authorization") ?? "")
        self.lock.withLock { self.all.append(ask) }
        let (code, json, extra) = self.answer(ask), out = try! JSONSerialization.data(withJSONObject: json)
        let head = "HTTP/1.1 \(code) X\r\nContent-Length: \(out.count)\r\nConnection: close\r\n" + extra.map { "\($0): \($1)\r\n" }.joined() + "\r\n"
        c.send(content: Data(head.utf8) + out, completion: .contentProcessed { _ in c.cancel() })
      }
    }
  }
  private final class Box { var value: String?; init(_ v: String?) { value = v } }
  private let id = String(repeating: "a1", count: 16)
  private var spotify: Pretend!, kept: Box!, played: [[String?]] = []
  override func setUpWithError() throws { (spotify, kept, played) = (try Pretend(), Box(id + " r1"), []) }
  override func tearDown() { spotify.stop() }

  private func account() -> SpotifyAccount {
    let kept = kept!
    var player = SpotifyPlayer()
    player.name = { "This Mac" }
    player.open = { nil }
    player.play = { [unowned self] in self.played.append([$0, $1]); return nil }
    player.shuffle = { $0 ?? true }
    let a = SpotifyAccount(store: .init(read: { kept.value }, write: { kept.value = $0; return 0 }), accounts: spotify.base, api: spotify.base.appendingPathComponent("v1"), player: player)
    a.use(clientID: id)
    return a
  }
  private func error(_ code: Int, _ reason: String, _ headers: [String: String] = [:]) -> (Int, Any, [String: String]) { (code, ["error": ["status": code, "message": "m", "reason": reason]], headers) }
  private func token(_ n: String = "t1", refresh: String? = nil) -> (Int, Any, [String: String]) { (200, ["access_token": n, "expires_in": 3600].merging(refresh.map { ["refresh_token": $0] } ?? [:]) { $1 }, [:]) }
  /// The main thread keeps running, as in the app.
  private func wait(_ what: String = "", _ until: () -> Bool) {
    let end = Date().addingTimeInterval(8)
    while !until(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    XCTAssertTrue(until(), what)
  }

  // MARK: Signing in

  func testSigningIn() throws {
    kept.value = nil
    let a = account()
    var page: URL?, changes = 0
    a.changed = { changes += 1 }
    spotify.answer = { _ in self.token(refresh: "fresh") }
    a.signIn(port: 0) { page = $0 }
    wait("the browser opens") { page != nil }
    XCTAssertEqual(a.state, .waiting)
    let q = Dictionary(uniqueKeysWithValues: URLComponents(url: page!, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
    XCTAssertEqual(q["client_id"], id)
    XCTAssertEqual(q["code_challenge_method"], "S256")
    let back = q["redirect_uri"]!
    XCTAssertTrue(back.hasPrefix("http://127.0.0.1:") && back.hasSuffix("/callback"), back)
    func visit(_ query: String) -> Int {
      var code = 0
      URLSession.shared.dataTask(with: URL(string: back + query)!) { _, r, _ in DispatchQueue.main.async { code = (r as? HTTPURLResponse)?.statusCode ?? -1 } }.resume()
      wait("a page") { code != 0 }
      return code
    }
    XCTAssertEqual(visit("?code=stolen&state=wrong"), 404, "someone else's answer")
    XCTAssertEqual(a.state, .waiting)
    XCTAssertEqual(spotify.asks.count, 0)
    XCTAssertEqual(visit("?code=good&state=\(q["state"]!)"), 200)
    wait("connected") { a.state == .connected }
    XCTAssertEqual(kept.value, id + " fresh")
    XCTAssertEqual(changes, 1)
    let form = Dictionary(uniqueKeysWithValues: spotify.asks[0].body.split(separator: "&").map { ($0.split(separator: "=")[0].description, $0.split(separator: "=")[1].removingPercentEncoding!) })
    XCTAssertEqual(form["code"], "good")
    XCTAssertEqual(form["redirect_uri"], back)
    XCTAssertEqual(SpotifyAccount.challenge(form["code_verifier"]!), q["code_challenge"])
    XCTAssertNil(form["client_secret"])
  }
  func testNotAllowedOnSpotifysPage() {
    let a = account()
    var page: URL?
    a.signIn(port: 0) { page = $0 }
    wait { page != nil }
    let q = URLComponents(url: page!, resolvingAgainstBaseURL: false)!.queryItems!
    func q_(_ n: String) -> String { q.first { $0.name == n }!.value! }
    URLSession.shared.dataTask(with: URL(string: q_("redirect_uri") + "?error=access_denied&state=" + q_("state"))!).resume()
    wait("says so") { a.state == .failed("You didn’t allow it on Spotify’s page") }
    a.signIn(port: 0) { _ in }
    a.cancel()
    XCTAssertEqual(a.state, .off)
  }
  func testABusyPortIsNoProblem() throws {
    let p = NWParameters.tcp
    p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let other = try NWListener(using: p)
    other.newConnectionHandler = { $0.cancel() }
    other.start(queue: .global())
    defer { other.cancel() }
    wait { (other.port?.rawValue ?? 0) != 0 }
    let a = account(), busy = other.port!.rawValue
    var page: URL?
    a.signIn(port: busy) { page = $0 }
    wait("another port") { page != nil }
    XCTAssertFalse(page!.absoluteString.contains("%3A\(busy)") || page!.absoluteString.contains(":\(busy)/"), page!.absoluteString)
    a.cancel()
  }

  // MARK: Staying signed in

  func testOneRefreshForMany() {
    let a = account()
    spotify.answer = { $0.path == "/api/token" ? { Thread.sleep(forTimeInterval: 0.1); return self.token(refresh: "r2") }() : (200, [:], [:]) }
    DispatchQueue.concurrentPerform(iterations: 8) { _ in XCTAssertNotNil(a.answer(["do": "search", "q": "x"])["rows"]) }
    XCTAssertEqual(spotify.count("/api/token"), 1)
    XCTAssertEqual(kept.value, id + " r2", "the old one no longer works")
    XCTAssertEqual(Set(spotify.asks.filter { $0.path == "/v1/search" }.map(\.token)), ["Bearer t1"])
  }
  func testATokenTurnedDownIsReplacedOnce() {
    let a = account()
    var n = 0
    spotify.answer = { ask in
      if ask.path == "/api/token" { n += 1; return self.token("t\(n)") }
      return ask.token == "Bearer t2" ? (200, [:], [:]) : self.error(401, "")
    }
    XCTAssertNotNil(a.answer(["do": "search", "q": "x"])["rows"])
    XCTAssertEqual(n, 2)
    spotify.answer = { $0.path == "/api/token" ? self.token("t9") : self.error(401, "") }
    XCTAssertEqual(a.answer(["do": "search", "q": "x"])["error"] as? String, "Spotify answered with error 401")
    XCTAssertEqual(spotify.count("/api/token"), 3, "not for ever")
  }
  func testSignedOutBySpotify() {
    let a = account()
    a.look()
    wait { a.state == .connected }
    spotify.answer = { _ in (400, ["error": "invalid_grant", "error_description": "Refresh token revoked"], [:]) }
    let said = a.answer(["do": "library"])
    XCTAssertEqual(said["fix"] as? String, SpotifyAccount.settingsID)
    wait("says why") { a.state == .failed("Spotify signed Foray out. Connect again") }
    XCTAssertNil(kept.value)
    let before = spotify.asks.count
    XCTAssertEqual(a.answer(["do": "library"])["fix"] as? String, SpotifyAccount.settingsID)
    XCTAssertEqual(spotify.asks.count, before, "and doesn't ask again")
  }
  func testDisconnectedWhileSpotifyAnswers() {
    let a = account(), asked = expectation(description: "asked")
    spotify.answer = { _ in asked.fulfill(); Thread.sleep(forTimeInterval: 0.3); return self.token(refresh: "late") }
    let done = expectation(description: "done")
    DispatchQueue.global().async { XCTAssertNotNil(a.answer(["do": "search", "q": "x"])["error"]); done.fulfill() }
    wait(for: [asked], timeout: 5)
    a.disconnect()
    wait(for: [done], timeout: 5)
    XCTAssertNil(kept.value, "it stays signed out")
  }
  func testAnotherClientIDIsSignedOutAndTheFirstComesBack() {
    let a = account()
    a.look()
    wait { a.state == .connected }
    a.use(clientID: String(repeating: "b", count: 32))
    XCTAssertEqual(a.state, .off)
    XCTAssertEqual(a.answer(["do": "library"])["fix"] as? String, SpotifyAccount.settingsID)
    a.use(clientID: id)
    wait("undone in Settings") { a.state == .connected }
  }

  // MARK: When Spotify says no

  func testToldToWaitItWaits() {
    let a = account()
    spotify.answer = { $0.path == "/api/token" ? self.token() : self.error(429, "QUOTA_EXCEEDED", ["Retry-After": "7200"]) }
    let first = a.answer(["do": "search", "q": "x"])["error"] as? String
    XCTAssertEqual(first, "Your Spotify app has used up its requests. Again in 2 hours")
    XCTAssertEqual(a.answer(["do": "search", "q": "y"])["error"] as? String, first)
    XCTAssertEqual(spotify.count("/v1/search"), 1)
    XCTAssertEqual(SpotifyAccount.problem(429, Data(), 30).text, "Too many requests to Spotify. Again in 30 seconds")
  }
  func testTheRecordExplainsAndKeepsSecrets() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("spotify-\(UUID()).txt"), old = Record.file
    Record.file = file
    defer { Record.file = old; try? FileManager.default.removeItem(at: file) }
    let a = account()
    spotify.answer = { $0.path == "/api/token" ? self.token("secrettoken") : self.error(403, "SOMETHING_NEW") }
    _ = a.answer(["do": "search", "q": "private words"])
    _ = a.answer(["do": "open", "uri": "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M"])
    Record.flush()
    let text = try String(contentsOf: file, encoding: .utf8)
    XCTAssertTrue(text.contains("GET v1/search 403 SOMETHING_NEW"), text)
    XCTAssertTrue(text.contains("v1/playlists/…/items 403"), text)
    for secret in ["private", "secrettoken", "r1", "37i9dQ", id] { XCTAssertFalse(text.contains(secret), secret) }
  }
  func testNobodyThere() {
    let a = account()
    spotify.stop()
    Thread.sleep(forTimeInterval: 0.1)
    XCTAssertEqual(a.answer(["do": "search", "q": "x"])["error"] as? String, "Spotify can’t be reached")
  }

  // MARK: Lists and playing

  func testPlaylists() {
    let a = account()
    spotify.answer = { ask in
      switch ask.path {
      case "/api/token": return self.token()
      case "/v1/me": return (200, ["id": "me"], [:])
      default:
        let from = Int(ask.query["offset"]!)!
        return (200, ["total": 120, "items": (from..<min(120, from + 50)).map { ["name": "L\($0)", "uri": "spotify:playlist:\($0)", "owner": ["id": $0 == 3 ? "me" : "x", "display_name": "X"]] as [String: Any] } + [NSNull()]], [:])
      }
    }
    let rows = a.answer(["do": "library"])["rows"] as! [[String: String]]
    XCTAssertEqual(rows.map { $0["name"]! }, (0..<120).map { "L\($0)" }, "in their order")
    XCTAssertEqual(rows.filter { $0["mine"] == "1" }.map { $0["name"] }, ["L3"])
    XCTAssertEqual(rows[4]["detail"], "By X")
    let before = spotify.asks.count
    _ = a.answer(["do": "library"])
    XCTAssertEqual(spotify.asks.count, before, "from memory")
  }
  func testSongsAndSearch() {
    let a = account()
    let song: [String: Any] = ["name": "S", "uri": "spotify:track:1", "artists": [["name": "A"], ["name": "B"]]]
    spotify.answer = { ask in
      switch ask.path {
      case "/api/token": return self.token()
      case "/v1/search": return (200, ["tracks": ["items": [song, song]], "albums": ["items": [["name": "Al", "uri": "spotify:album:2", "artists": [["name": "A"]]]]], "playlists": ["items": [NSNull()]]], [:])
      case "/v1/playlists/p/items": return (200, ["items": [["item": song], ["track": NSNull()]], "next": "more"], [:])
      case "/v1/playlists/made/items": return self.error(404, "")
      default: return (200, ["items": [["track": song], ["track": song]]], [:])
      }
    }
    XCTAssertEqual((a.answer(["do": "search", "q": "a+b & c"])["rows"] as! [[String: String]]).map { $0["detail"]! }, ["A, B", "Album by A"])
    XCTAssertEqual(spotify.asks.last?.query["q"], "a+b & c")
    let page = a.answer(["do": "open", "uri": "spotify:playlist:p", "from": 100])
    XCTAssertEqual((page["rows"] as! [Any]).count, 1)
    XCTAssertEqual(page["next"] as? Int, 200)
    XCTAssertEqual((a.answer(["do": "open", "uri": "recent"])["rows"] as! [Any]).count, 1, "each song once")
    XCTAssertTrue((a.answer(["do": "open", "uri": "spotify:playlist:made"])["error"] as! String).contains("keeps the songs"))
    for bad in [["do": "open", "uri": "spotify:playlist:../me"], ["do": "add", "uri": "spotify:track:1", "to": "liked"], ["do": "zz"], [:]] { XCTAssertEqual(a.answer(bad)["error"] as? String, "unknown request") }
  }
  func testPlaying() throws {
    let a = account()
    spotify.answer = { ask in
      ask.path == "/api/token" ? self.token() : ask.path.hasSuffix("devices") ? (200, ["devices": [["id": "phone", "type": "Smartphone", "name": "This Mac", "is_active": true], ["id": "mac", "type": "Computer", "name": "This Mac"]]], [:]) : (200, [:], [:])
    }
    XCTAssertEqual(a.answer(["do": "play", "uri": "spotify:track:1", "in": "spotify:album:2"])["ok"] as? Bool, true)
    XCTAssertEqual(played, [["spotify:track:1", "spotify:album:2"]])
    XCTAssertEqual(spotify.asks.count, 0, "no need to ask the web")
    XCTAssertNotNil(a.answer(["do": "play", "uri": "spotify:track:1", "then": ["spotify:track:2", "no"]])["ok"])
    XCTAssertEqual(spotify.asks.last?.query, ["device_id": "mac"])
    XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(spotify.asks.last!.body.utf8)) as? [String: [String]], ["uris": ["spotify:track:1", "spotify:track:2"]])
    XCTAssertEqual(played.count, 1)
    spotify.answer = { _ in self.error(403, "PREMIUM_REQUIRED") }
    XCTAssertNotNil(a.answer(["do": "play", "uri": "spotify:track:5", "then": ["spotify:track:6"]])["ok"])
    XCTAssertEqual(played.last, ["spotify:track:5", nil], "at least the song itself")
    XCTAssertEqual(a.answer(["do": "queue", "uri": "spotify:track:5"])["error"] as? String, "Spotify allows this only with Premium")
    XCTAssertEqual(a.answer(["do": "shuffle", "to": false])["on"] as? Bool, false)
  }
  func testClientIDs() throws {
    XCTAssertTrue(SpotifyAccount.valid(clientID: id))
    for bad in ["", "abc", String(repeating: "g", count: 32), String(repeating: "é", count: 16), id + "0"] { XCTAssertFalse(SpotifyAccount.valid(clientID: bad), bad) }
    func config(_ v: String) throws -> Configuration { try Configuration(path: "local.json", data: Data(#"{"toggle":"cmd+space","folders":[],"commands":[],"spotifyClientID":"\#(v)"}"#.utf8)) }
    XCTAssertThrowsError(try config("secret"))
    var draft = SettingsDraft(try config(id))
    XCTAssertEqual(draft.spotifyClientID, id)
    draft.spotifyClientID = "  "
    XCTAssertNil(try draft.proposal(from: config(id)).settings.spotifyClientID)
  }
}
