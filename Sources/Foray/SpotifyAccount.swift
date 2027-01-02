import AppKit
import CryptoKit
import Network
import Security

/// Spotify for "sp ". It signs in as an app that each person registers at Spotify (docs/spotify.md), so there is no key or server of Foray's.
/// PKCE: the client ID isn't a secret, and there is no other. Nothing runs or is read until "sp " or its settings page is used.
/// `answer` and everything it calls waits for the network: never on the main thread.
final class SpotifyAccount: ObservableObject {
  static let shared = SpotifyAccount()
  enum State: Equatable { case off, waiting, connected, failed(String) }
  /// For the settings page. On the main thread.
  @Published private(set) var state = State.off
  /// Signed in, signed out, or another app's ID: what was looked up is someone else's now.
  var changed: (() -> Void)?

  struct Problem: Error, Equatable { var text: String, code = 0, signedOut = false, fix: String? = nil }
  static let settingsID = "spotify:settings"
  private static let connect = Problem(text: "Connect Spotify to search and play", signedOut: true, fix: settingsID)

  static let port: UInt16 = 43821, redirect = address(port)
  static func address(_ port: UInt16) -> String { "http://127.0.0.1:\(port)/callback" }
  /// No more than is used. One more later means that everyone signs in again.
  static let scopes = "user-library-read user-read-recently-played playlist-read-private playlist-modify-private playlist-modify-public "
    + "user-read-playback-state user-modify-playback-state"
  static func valid(clientID: String) -> Bool { clientID.utf8.count == 32 && clientID.utf8.allSatisfy { ($0 | 32 >= 97 && $0 | 32 <= 102) || (48...57).contains($0) } }

  /// Where the sign-in is kept, and who is asked. Tests bring their own.
  struct Store { var read: () -> String?, write: (String?) -> OSStatus }
  private let store: Store, accounts: URL, api: URL, player: SpotifyPlayer
  private let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    (c.urlCache, c.httpCookieStorage, c.requestCachePolicy) = (nil, nil, .reloadIgnoringLocalCacheData)
    (c.timeoutIntervalForRequest, c.timeoutIntervalForResource) = (10, 20)
    return URLSession(configuration: c)
  }()
  init(
    store: Store = .keychain, accounts: URL = URL(string: "https://accounts.spotify.com")!, api: URL = URL(string: "https://api.spotify.com/v1")!,
    player: SpotifyPlayer = SpotifyPlayer()
  ) { (self.store, self.accounts, self.api, self.player) = (store, accounts, api, player) }

  private struct Kept {
    var clientID = "", epoch = 0
    var refresh: String?, looked = false
    var access: (token: String, until: Date)?
    var quiet: (until: Date, why: String)?
    var me: String?, lists: (rows: [[String: String]], at: Date)?
  }
  private var kept = Kept()
  private let lock = NSLock(), refreshing = NSLock()
  private func with<T>(_ work: (inout Kept) -> T) -> T { lock.withLock { work(&kept) } }

  /// From the settings, at launch and after each change. Reads nothing.
  func use(clientID: String) {
    let new = with { k -> Bool in
      guard k.clientID != clientID else { return false }
      let first = k.clientID.isEmpty && !k.looked
      k = Kept(clientID: clientID, epoch: k.epoch + 1)
      return !first
    }
    guard new else { return }
    stopWaiting()
    state = .off
    changed?()
    look()
  }
  /// Is there a sign-in? Asks the Keychain once, off the main thread.
  func look() {
    DispatchQueue.global(qos: .userInitiated).async {
      let signedIn = self.refreshToken() != nil
      DispatchQueue.main.async { if signedIn, self.state == .off, self.refreshToken() != nil { self.state = .connected } }
    }
  }
  /// One item, and only for the app it came from: `clientID token`.
  private func refreshToken() -> String? {
    let (id, known, looked, epoch) = with { ($0.clientID, $0.refresh, $0.looked, $0.epoch) }
    if looked || id.isEmpty { return known }
    let parts = (store.read() ?? "").split(separator: " ", maxSplits: 1).map(String.init)
    let token = parts.count == 2 && parts[0] == id ? parts[1] : nil
    return with { k in
      guard k.epoch == epoch else { return nil }
      if !k.looked { (k.refresh, k.looked) = (token, true) }
      return k.refresh
    }
  }

  func disconnect() {
    stopWaiting()
    with { $0 = Kept(clientID: $0.clientID, epoch: $0.epoch + 1, looked: true) }
    let status = store.write(nil)
    if status != errSecSuccess, status != errSecItemNotFound { Record.note("spotify: sign-in not removed from the Keychain: \(status)") }
    Record.note("spotify: disconnected")
    state = .off
    changed?()
  }

  // MARK: Asking Spotify

  private func send(_ r: URLRequest) throws -> Data {
    let done = DispatchSemaphore(value: 0)
    var got: (Data?, URLResponse?, Error?)
    session.dataTask(with: r) { got = ($0, $1, $2); done.signal() }.resume()
    done.wait()
    let http = got.1 as? HTTPURLResponse, code = http?.statusCode ?? 0
    if (200..<300).contains(code) { return got.0 ?? Data() }
    let wait = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
    let problem = Self.problem(code, got.0 ?? Data(), wait)
    // Its path without IDs, and never the query: what was typed is in there
    let path = (r.url?.path ?? "").split(separator: "/").map { $0.count > 18 && $0.rangeOfCharacter(from: .decimalDigits) != nil ? "…" : String($0) }.joined(separator: "/")
    let reason = Self.reason(got.0 ?? Data())
    Record.note("spotify: \(r.httpMethod ?? "") \(path) \(code) \(reason ?? got.2.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "")\(wait.map { " wait \(Int($0))s" } ?? "")")
    if code == 429 { with { $0.quiet = (Date().addingTimeInterval(max(1, wait ?? 5)), problem.text) } }
    throw problem
  }
  private static func object(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }
  private static func objects(_ a: Any?) -> [[String: Any]] { (a as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
  /// Its word for what went wrong: "invalid_grant", "NO_ACTIVE_DEVICE". Not its sentence, which may repeat what was asked.
  private static func reason(_ data: Data) -> String? {
    let error = object(data)["error"]
    return error as? String ?? (error as? [String: Any])?["reason"] as? String
  }
  static func problem(_ code: Int, _ data: Data, _ wait: Double?) -> Problem {
    let why = reason(data)
    switch code {
    case 0: return Problem(text: "Spotify can’t be reached")
    case 429:
      let time = wait.map { $0 < 90 ? "\(max(1, Int($0.rounded(.up)))) seconds" : $0 < 5400 ? "\(Int(($0 / 60).rounded(.up))) minutes" : "\(Int(($0 / 3600).rounded(.up))) hours" } ?? "a few seconds"
      return Problem(text: why == "QUOTA_EXCEEDED" ? "Your Spotify app has used up its requests. Again in \(time)" : "Too many requests to Spotify. Again in \(time)", code: code)
    case 400 where why == "invalid_grant": return Problem(text: "Spotify signed Foray out. Connect again", code: code, signedOut: true, fix: settingsID)
    case 400 where why == "invalid_client", 401 where why == "invalid_client": return Problem(text: "Spotify doesn’t know this Client ID", code: code, fix: settingsID)
    case 403 where why == "PREMIUM_REQUIRED": return Problem(text: "Spotify allows this only with Premium", code: code)
    case 403: return Problem(text: "Spotify refused. Is your account under User Management of your Spotify app?", code: code, fix: settingsID)
    default: return Problem(text: why == "NO_ACTIVE_DEVICE" ? "Nothing is playing on Spotify" : "Spotify answered with error \(code)", code: code)
    }
  }

  /// One refresh at a time; who comes meanwhile gets its result. `not`: the one that Spotify just turned down.
  private func token(not bad: String? = nil) throws -> String {
    refreshing.lock()
    defer { refreshing.unlock() }
    if let access = with({ $0.access }), access.until > Date(), access.token != bad { return access.token }
    guard let refresh = refreshToken() else { throw Self.connect }
    let (id, epoch) = with { ($0.clientID, $0.epoch) }
    do { return try exchange(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": id], epoch) } catch let p as Problem {
      if p.signedOut, with({ $0.epoch }) == epoch {
        DispatchQueue.main.async { if self.with({ $0.epoch }) == epoch { self.disconnect(); self.state = .failed(p.text) } }
      }
      throw p
    }
  }
  private func exchange(_ form: [String: String], _ epoch: Int) throws -> String {
    var r = URLRequest(url: accounts.appendingPathComponent("api/token"))
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    r.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&").utf8)
    let json = Self.object(try send(r))
    guard let token = json["access_token"] as? String else { throw Problem(text: "Spotify’s answer made no sense") }
    let new = json["refresh_token"] as? String
    // Disconnected, or another Client ID, while Spotify answered: then this is nobody's
    let id = with { k -> String? in
      guard k.epoch == epoch else { return nil }
      k.access = (token, Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60))
      if let new { (k.refresh, k.looked) = (new, true) }
      return k.clientID
    }
    guard let id else { throw Self.connect }
    // Spotify may send a new one, and then the old one stops working
    if let new {
      let status = store.write(id + " " + new)
      if status != errSecSuccess { Record.note("spotify: sign-in not kept in the Keychain: \(status). It lasts until Foray quits") }
    }
    return token
  }

  @discardableResult func ask(_ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil) throws -> [String: Any] {
    if let quiet = with({ $0.quiet }), quiet.until > Date() { throw Problem(text: quiet.why, code: 429) }
    func go(_ token: String) throws -> Data {
      var url = URLComponents(url: api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
      if !query.isEmpty { url.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
      url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
      var r = URLRequest(url: url.url!)
      r.httpMethod = method
      r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      if let body {
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      }
      return try send(r)
    }
    let first = try token()
    do { return Self.object(try go(first)) } catch let p as Problem where p.code == 401 { return Self.object(try go(try token(not: first))) }
  }

  // MARK: What the list wants

  static func known(_ uri: String) -> Bool { uri.range(of: #"^spotify:(track|album|playlist|artist|episode|show):[A-Za-z0-9]+$"#, options: .regularExpression) != nil }
  private static func id(_ uri: String) -> String { uri.split(separator: ":").last.map(String.init) ?? "" }

  /// One request of SpotifySearch: `rows`, `ok`, or `error` with what to open about it (`fix`).
  func answer(_ r: [String: Any]) -> [String: Any] {
    autoreleasepool {
      do { return try reply(r) } catch let p as Problem {
        var out: [String: Any] = ["error": p.text]
        out["fix"] = p.fix
        return out
      } catch { return ["error": "Spotify’s answer made no sense"] }
    }
  }
  private func reply(_ r: [String: Any]) throws -> [String: Any] {
    let uri = r["uri"] as? String ?? "", known = Self.known(uri)
    switch r["do"] as? String {
    case "search": return ["rows": try search(r["q"] as? String ?? "")]
    case "library": return ["rows": try library()]
    case "open" where known || uri == "liked" || uri == "recent": return try open(uri, from: max(0, r["from"] as? Int ?? 0))
    case "add" where known:
      guard let list = r["to"] as? String, Self.known(list), list.hasPrefix("spotify:playlist:") else { break }
      try ask("POST", "playlists/\(Self.id(list))/items", body: ["uris": [uri]])
      return ["ok": true]
    case "queue" where known:
      try ask("POST", "me/player/queue", ["uri": uri])
      return ["ok": true]
    case "shuffle":
      guard let on = player.shuffle(r["to"] as? Bool) else { return ["ok": false] }
      return ["ok": true, "on": on]
    case "play" where known:
      let then = (r["then"] as? [String] ?? []).filter(Self.known)
      if !then.isEmpty {
        do { try play([uri] + then); return ["ok": true] } catch let p as Problem {
          Record.note("spotify: only the one song, not the \(then.count) after it: \(p.code)")  // it has said more above
        }
      }
      let list = (r["in"] as? String).flatMap { Self.known($0) ? $0 : nil }
      if let why = player.play(uri, in: list) { throw Problem(text: why) }
      return ["ok": true]
    default: break
    }
    return ["error": "unknown request"]
  }

  private static func artists(_ o: [String: Any]) -> String { objects(o["artists"]).compactMap { $0["name"] as? String }.joined(separator: ", ") }
  private static func track(_ o: [String: Any]) -> [String: String]? { row(o, artists(o)) }
  private static func row(_ o: [String: Any], _ detail: String) -> [String: String]? {
    guard let name = o["name"] as? String, let uri = o["uri"] as? String, !name.isEmpty else { return nil }
    return ["name": name, "detail": detail, "uri": uri]
  }

  private func search(_ q: String) throws -> [[String: String]] {
    let j = try ask("GET", "search", ["q": q, "type": "track,album,playlist", "limit": "8"])
    func items(_ k: String) -> [[String: Any]] { Self.objects((j[k] as? [String: Any])?["items"]) }
    var seen = Set<String>()
    return (items("tracks").compactMap(Self.track) + items("albums").prefix(4).compactMap { Self.row($0, "Album by \(Self.artists($0))") }
      + items("playlists").prefix(3).compactMap { Self.row($0, "Playlist") }).filter { seen.insert($0["uri"]!).inserted }
  }

  /// Your playlists, 400 at most: from memory, and looked up again behind your back once they are ten minutes old.
  private func library() throws -> [[String: String]] {
    guard refreshToken() != nil else { throw Self.connect }
    if let lists = with({ $0.lists }) {
      if lists.at.timeIntervalSinceNow < -600 {
        with { $0.lists?.at = Date() }
        DispatchQueue.global(qos: .utility).async { _ = try? self.loadLibrary() }
      }
      return lists.rows
    }
    return try loadLibrary()
  }
  private func loadLibrary() throws -> [[String: String]] {
    let epoch = with { $0.epoch }
    // Who you are and the first page together, then the other pages together
    var me = with { $0.me }, pages = [Int: [String: Any]](), problem: Error?
    let guardian = NSLock()
    func page(_ i: Int) {
      do {
        let j = try ask("GET", "me/playlists", ["limit": "50", "offset": "\(i * 50)"])
        guardian.withLock { pages[i] = j }
      } catch { guardian.withLock { problem = error } }
    }
    DispatchQueue.concurrentPerform(iterations: me == nil ? 2 : 1) { i in
      if i == 0 { return page(0) }
      let id = (try? ask("GET", "me"))?["id"] as? String
      guardian.withLock { me = id }
    }
    guard let first = pages[0] else { throw problem ?? Self.connect }
    let count = min(8, ((first["total"] as? Int ?? 0) + 49) / 50)
    if count > 1 { DispatchQueue.concurrentPerform(iterations: count - 1) { page($0 + 1) } }
    let rows = pages.sorted { $0.key < $1.key }.flatMap { Self.objects($0.value["items"]) }.compactMap { o -> [String: String]? in
      let owner = o["owner"] as? [String: Any], mine = me != nil && owner?["id"] as? String == me
      var row = Self.row(o, mine ? "Your playlist" : "By \(owner?["display_name"] as? String ?? "someone else")")
      row?["mine"] = mine || o["collaborative"] as? Bool == true ? "1" : ""
      return row
    }
    // A page that failed is asked for again next time
    with { k in if k.epoch == epoch { k.me = me; if problem == nil, me != nil { k.lists = (rows, Date()) } } }
    return rows
  }

  /// One page of a playlist, an album, Liked Songs or your recent plays, and where the next page starts.
  private func open(_ what: String, from offset: Int) throws -> [String: Any] {
    let o = "\(offset)", song = "uri,name,artists(name)"  // only these, or a page of 100 songs is hundreds of KB
    let (path, query, size): (String, [String: String], Int)
    switch what {
    case "liked": (path, query, size) = ("me/tracks", ["limit": "50", "offset": o], 50)
    case "recent": (path, query, size) = ("me/player/recently-played", ["limit": "50"], 50)
    case _ where what.hasPrefix("spotify:album:"): (path, query, size) = ("albums/\(Self.id(what))/tracks", ["limit": "50", "offset": o], 50)
    default: (path, query, size) = ("playlists/\(Self.id(what))/items", ["limit": "100", "offset": o, "fields": "next,items(item(\(song)),track(\(song)))"], 100)
    }
    let j: [String: Any]
    do { j = try ask("GET", path, query) } catch let p as Problem where what.hasPrefix("spotify:playlist:") && [403, 404].contains(p.code) {
      throw Problem(text: "Spotify keeps the songs of this playlist to itself. ↩ on its row plays it", code: p.code)
    }
    var seen = Set<String>()
    let rows = Self.objects(j["items"]).compactMap { o in ((o["item"] ?? o["track"]) as? [String: Any]).flatMap(Self.track) ?? (o["uri"] != nil ? Self.track(o) : nil) }
      .filter { what != "recent" || seen.insert($0["uri"]!).inserted }
    var out: [String: Any] = ["rows": rows]
    if what != "recent", j["next"] is String { out["next"] = offset + size }
    return out
  }

  /// Songs that are no list of Spotify's own, one after the other, on this Mac if Spotify lists it.
  private func play(_ uris: [String]) throws {
    guard refreshToken() != nil else { throw Self.connect }
    if let why = player.open() { throw Problem(text: why) }
    let name = player.name()
    var device: String?
    for i in 0..<4 {  // just opened, it takes a moment to be listed
      if i > 0 { Thread.sleep(forTimeInterval: 1) }
      let all = Self.objects(try ask("GET", "me/player/devices")["devices"])
      device = all.first { $0["type"] as? String == "Computer" && $0["name"] as? String == name }?["id"] as? String
      if device != nil || all.contains(where: { $0["is_active"] as? Bool == true }) { break }
    }
    try ask("PUT", "me/player/play", device.map { ["device_id": $0] } ?? [:], body: ["uris": Array(uris.prefix(100))])
  }

  // MARK: Signing in

  private var listener: NWListener?
  private func stopWaiting() {
    listener?.cancel()
    listener = nil
    if state == .waiting { state = .off }
  }
  func cancel() { stopWaiting() }
  static func random() -> String {
    var b = [UInt8](repeating: 0, count: 48)
    precondition(SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess)
    return base64(Data(b))
  }
  private static func base64(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  static func challenge(_ verifier: String) -> String { base64(Data(SHA256.hash(data: Data(verifier.utf8)))) }

  /// Opens Spotify's page in the browser, which then comes back to an address only this Mac has. On the main thread.
  func signIn(port: UInt16 = SpotifyAccount.port, open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
    let (id, epoch) = with { ($0.clientID, $0.epoch) }
    guard !id.isEmpty else { return }
    stopWaiting()
    let verifier = Self.random(), secret = Self.random()
    let p = NWParameters.tcp
    p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
    p.allowLocalEndpointReuse = true
    guard let l = try? NWListener(using: p) else { return fail("macOS didn’t let Foray wait for Spotify’s answer") }
    (listener, state) = (l, .waiting)
    var address = ""
    l.stateUpdateHandler = { [weak self, weak l] now in
      guard let self, let l, self.listener === l else { return }
      switch now {
      case .ready:
        address = Self.address(l.port?.rawValue ?? port)
        var url = URLComponents(url: self.accounts.appendingPathComponent("authorize"), resolvingAgainstBaseURL: false)!
        url.queryItems = [
          "client_id": id, "response_type": "code", "redirect_uri": address, "scope": Self.scopes, "code_challenge_method": "S256",
          "code_challenge": Self.challenge(verifier), "state": secret,
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        open(url.url!)
      case .failed(let error):
        // Someone else has the port: Spotify accepts any other for this kind of sign-in
        Record.note("spotify: waiting on port \(port) failed: \(error)")
        if port != 0 { self.signIn(port: 0, open: open) } else { self.fail("macOS didn’t let Foray wait for Spotify’s answer") }
      default: break
      }
    }
    l.newConnectionHandler = { [weak self, weak l] c in
      c.start(queue: .main)
      c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
        let path = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let q = URLComponents(string: path)
        func item(_ n: String) -> String? { q?.queryItems?.first { $0.name == n }?.value }
        let ours = q?.path == "/callback" && item("state") == secret && self?.listener != nil && self?.listener === l, code = item("code")
        let words = !ours ? "Nothing here." : code != nil ? "Done. Close this tab and go back to Foray." : "Not connected. Close this tab and try again in Foray."
        let head = "HTTP/1.1 \(ours ? "200 OK" : "404 Not Found")\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(words.utf8.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data((head + words).utf8), completion: .contentProcessed { _ in c.cancel() })
        guard let self, ours else { return }
        self.listener?.cancel()
        self.listener = nil
        guard let code else { return self.fail(item("error") == "access_denied" ? "You didn’t allow it on Spotify’s page" : "Spotify’s page reported a problem") }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            _ = try self.exchange(["grant_type": "authorization_code", "code": code, "redirect_uri": address, "client_id": id, "code_verifier": verifier], epoch)
            Record.note("spotify: connected")
            DispatchQueue.main.async {
              guard self.with({ $0.epoch }) == epoch else { return }
              self.state = .connected
              self.changed?()
            }
          } catch {
            DispatchQueue.main.async { if self.with({ $0.epoch }) == epoch { self.fail((error as? Problem)?.text ?? "Spotify’s answer made no sense") } }
          }
        }
      }
    }
    l.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, weak l] in
      guard let self, let l, self.listener === l else { return }
      self.listener?.cancel()
      self.listener = nil
      self.fail("Nothing came back from Spotify’s page in five minutes")
    }
  }
  private func fail(_ why: String) {
    Record.note("spotify: not connected: \(why)")
    state = .failed(why)
  }
}

extension SpotifyAccount.Store {
  private static let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.gradigit.Foray.spotify", kSecAttrAccount as String: "sign-in",
  ]
  static let keychain = Self(
    read: {
      var out: CFTypeRef?
      let status = SecItemCopyMatching(item.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &out)
      if status != errSecSuccess, status != errSecItemNotFound { Record.note("spotify: the Keychain didn’t give the sign-in: \(status)") }
      return (out as? Data).flatMap { String(data: $0, encoding: .utf8) }
    },
    write: { value in
      guard let value else { return SecItemDelete(item as CFDictionary) }
      let data = [kSecValueData as String: Data(value.utf8)]
      let status = SecItemUpdate(item as CFDictionary, data as CFDictionary)
      return status == errSecItemNotFound ? SecItemAdd(item.merging(data) { $1 } as CFDictionary, nil) : status
    })
}

/// The Spotify app on this Mac, through its own scripting commands. Not on the main thread.
struct SpotifyPlayer {
  private static let app = "com.spotify.client"
  /// The app's name among Spotify's devices.
  var name: () -> String? = { Host.current().localizedName }
  /// Nil when it plays; otherwise why not.
  var play: (_ uri: String, _ list: String?) -> String? = { uri, list in
    if let why = Self.launch() { return why }
    let e = NSAppleEventDescriptor(
      eventClass: AE.code("spfy"), eventID: AE.code("PCtx"), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: app),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    e.setParam(NSAppleEventDescriptor(string: uri), forKeyword: AE.code("----"))
    if let list { e.setParam(NSAppleEventDescriptor(string: list), forKeyword: AE.code("cotx")) }
    do {
      let code = try e.sendEvent(options: [.waitForReply], timeout: 10).paramDescriptor(forKeyword: AE.code("errn"))?.int32Value ?? 0
      return code == 0 ? nil : Self.refused(Int(code))
    } catch { return Self.refused((error as NSError).code) }
  }
  func play(_ uri: String, in list: String?) -> String? { play(uri, list) }
  var open: () -> String? = { Self.launch() }
  /// Sets it, or reads it. Nil when the app isn't running.
  var shuffle: (Bool?) -> Bool? = { to in
    guard Self.running else { return nil }
    let it = AE.prop("pShu", of: AE.app)
    if let to { return AE.set(app, it, to: NSAppleEventDescriptor(boolean: to)) ? to : nil }
    return AE.get(app, it)?.booleanValue
  }

  private static var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty }
  private static func refused(_ code: Int) -> String {
    Record.note("spotify: the app refused: \(code)")
    return code == -1743 ? "Allow Foray to control Spotify: System Settings → Privacy & Security → Automation" : "The Spotify app didn’t answer"
  }
  /// The first time macOS asks you, and this waits for your answer, so that the song isn't lost meanwhile.
  private static func allowed() -> String? {
    var to = NSAppleEventDescriptor(bundleIdentifier: app).aeDesc!.pointee
    let status = AEDeterminePermissionToAutomateTarget(&to, AEEventClass(typeWildCard), AEEventID(typeWildCard), true)
    return status == errAEEventNotPermitted ? refused(Int(status)) : nil  // anything else shows when it is told to play
  }
  /// Opens it behind your windows, and waits until it can be told something.
  private static func launch() -> String? {
    if running { return allowed() }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return "The Spotify app isn’t installed" }
    let quiet = NSWorkspace.OpenConfiguration(), opened = DispatchSemaphore(value: 0)
    quiet.activates = false
    NSWorkspace.shared.openApplication(at: url, configuration: quiet) { _, _ in opened.signal() }
    _ = opened.wait(timeout: .now() + 10)
    if let why = allowed() { return why }
    for _ in 0..<20 {
      if AE.get(app, AE.prop("pPlS", of: AE.app)) != nil { return nil }
      Thread.sleep(forTimeInterval: 0.25)
    }
    return running ? nil : "The Spotify app didn’t open"
  }
}
