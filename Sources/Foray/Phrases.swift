import Catalog
import Foundation

/// What people say instead of a command's name: "dim the screen", "turn it up", "too loud", "소리 좀 줄여줘". Each word is
/// looked up; one that isn't known ends it, so names of apps and files never turn into a command. Saying on or off sets
/// that, whatever it was before. Opposites cancel out: with both up and down there is no answer.
enum Phrases {
  private enum Thing { case volume, screen, brightness, keys, mic, wifi, bluetooth, trueTone, auto, dark, light, night }
  private enum Word { case thing(Thing), up, down, bright, dim, loud, quiet, max, min, half, on, off, mute, unmute, noisy, too, less, more, turn, to, filler }

  private static let words: [(Word, String)] = [
    (.thing(.volume), "volume vol sound sounds audio speaker speakers 볼륨 소리 음량 사운드 스피커"),
    (.thing(.screen), "screen display monitor 화면 디스플레이 모니터 스크린"),
    (.thing(.brightness), "brightness 밝기 화면밝기 screenbrightness displaybrightness"),
    (.thing(.keys), "keyboardlight keyboardlights keyboardbrightness keyboardbacklight backlight keyboard 키보드 키보드밝기 키보드조명 키보드불"),
    (.thing(.mic), "mic microphone 마이크"), (.thing(.wifi), "wifi wi-fi wireless 와이파이"), (.thing(.bluetooth), "bluetooth bt 블루투스"),
    (.thing(.trueTone), "truetone 트루톤"), (.thing(.auto), "autobrightness automaticbrightness 자동밝기"),
    (.thing(.dark), "darkmode darktheme 다크모드 어두운모드"), (.thing(.light), "lightmode lighttheme 라이트모드 밝은모드"), (.thing(.night), "nightshift 나이트시프트 야간모드"),
    (.up, "up raise increase higher boost"), (.down, "down lower decrease reduce"),
    (.bright, "bright brighter brighten"), (.dim, "dim dimmer darker darken dark"),
    (.loud, "loud louder"), (.quiet, "quiet quieter softer"),
    (.max, "max maximum full maximize 최대 최대로 끝까지"), (.min, "min minimum 최소 최소로"), (.half, "half halfway 절반 절반으로 반 반으로"),
    (.on, "on enable connect"), (.off, "off disable disconnect kill"), (.mute, "mute silence silent 음소거 무음"), (.unmute, "unmute 음소거해제 음소거풀기 음소거취소"),
    (.noisy, "noisy"), (.too, "too 너무"), (.less, "less 덜"), (.more, "more 더"), (.turn, "turn"), (.to, "to"),
    (.filler, "the my this that it a please make set put bit little just can you switch 좀 조금 제발 지금 해 해줘 해주세요 줘 주세요 으로 로"),
  ]
  /// Korean verbs by how they begin: 줄여, 줄여줘, 줄이기.
  private static let stems: [(Word, [String])] = [
    (.up, ["올려", "올리", "높여", "높이", "키워", "키우", "크게"]), (.down, ["내려", "내리", "낮춰", "낮추", "줄여", "줄이", "작게"]),
    (.bright, ["밝게", "밝아", "밝혀", "밝히"]), (.dim, ["어둡", "어두"]), (.quiet, ["조용"]), (.noisy, ["시끄러"]),
    (.on, ["켜"]), (.off, ["꺼", "끄"]),
  ]
  private static let known: [String: Word] = {
    var out = [String: Word]()
    for (word, list) in words { for w in list.split(separator: " ") { out[String(w)] = word } }
    // The same words with the other keyboard layout on. Short ones could be anything.
    for (w, word) in out { if let keys = Dubeolsik.keys(w), keys.count > 3, out[keys] == nil { out[keys] = word } }
    return out
  }()
  private static func look(_ w: String) -> Word? {
    if let hit = known[w] { return hit }
    guard w.utf8.contains(where: { $0 > 127 }) else { return nil }
    if let keys = Dubeolsik.keys(w), let hit = known[keys] { return hit }
    if w.count > 1, "을를은는이가도".contains(w.last!), let hit = known[String(w.dropLast())] { return hit }
    return stems.first { $0.1.contains { w.hasPrefix($0) } }?.0
  }
  private enum Amount { case to(Int), by(Int) }
  private static func amount(_ w: String) -> Amount? {
    var digits = w[...]
    for end in ["%", "퍼센트", "프로", "percent"] where digits.hasSuffix(end) { digits = digits.dropLast(end.count); break }
    let sign = digits.first
    if sign == "+" || sign == "-" { digits = digits.dropFirst() }
    guard (1...3).contains(digits.count), let n = Int(digits), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
    return sign == "+" ? .by(n) : sign == "-" ? .by(-n) : .to(n)
  }

  private static func split(_ text: String) -> [String] {
    text.lowercased().precomposedStringWithCanonicalMapping.split { $0.isWhitespace || ",!?".contains($0) }
      .map { $0.hasSuffix(".") ? String($0.dropLast()) : String($0) }.filter { !$0.isEmpty && $0 != "%" && $0 != "percent" }
  }

  static func row(_ text: String, on: (Feature) -> Bool = { Actions.shared.on($0) }) -> Command? {
    guard text.utf8.count <= 80 else { return nil }
    let typed = split(text)
    guard let first = typed.first, typed.count <= 9 else { return nil }
    if let id = said(typed), on(id.feature) { return Command(id.name, actionTargetPrefix + id.id) }
    guard look(first) != nil || amount(first) != nil || typed.count > 1 && known[first + typed[1]] != nil else { return nil }
    guard let (id, name) = control(typed) else { return nil }
    return on(id.hasPrefix("nightshift") ? .nightShift : id.hasPrefix("darkmode") || id == "displayoff" ? .system : .controls) ? Command(name, actionTargetPrefix + id) : nil
  }

  private static func control(_ typed: [String]) -> (String, String)? {
    var thing: Thing?, direction: Int?, number: Amount?, level: Int?, power: Bool?, mute: Bool?
    var flip = false, more = false, turned = false, to = false, plain = true, complaint = false
    /// False when it contradicts what was said before.
    func be(_ t: Thing) -> Bool {
      switch (thing, t) {
      case (nil, _), (.screen?, .brightness), (.brightness?, .screen): thing = thing == .brightness ? .brightness : t
      case (.keys?, .brightness), (.auto?, .brightness), (.auto?, .screen): break
      case (.brightness?, .keys), (.screen?, .auto), (.brightness?, .auto): thing = t
      default: return thing == t
      }
      return true
    }
    func go(_ d: Int) -> Bool { defer { direction = d }; return direction == nil || direction == d }
    var i = 0
    while i < typed.count {
      let w = typed[i]
      if let n = amount(w) { guard number == nil else { return nil }; number = n; i += 1; continue }
      let pair = i + 1 < typed.count ? known[w + typed[i + 1]] : nil
      guard let word = pair ?? look(w) else { return nil }
      i += pair == nil ? 1 : 2
      switch word {
      case .thing(let t): guard be(t) else { return nil }
      case .up: guard go(1) else { return nil }
      case .down: guard go(-1) else { return nil }
      case .bright, .dim:
        plain = false
        guard thing == .keys || be(.brightness), go({ if case .bright = word { 1 } else { -1 } }()) else { return nil }
      case .loud, .quiet: plain = false; guard be(.volume), go({ if case .loud = word { 1 } else { -1 } }()) else { return nil }
      case .noisy: guard be(.volume), go(-1) else { return nil }; complaint = true
      case .max: level = 100
      case .min: level = 0
      case .half: level = 50
      case .on: guard power != false else { return nil }; power = true
      case .off: guard power != true else { return nil }; power = false
      case .mute: mute = true
      case .unmute: mute = false
      case .too, .less: flip = true
      case .more: more = true
      case .turn: turned = true
      case .to: to = true
      case .filler: break
      }
    }
    func onOff(_ id: String, _ name: String, _ on: Bool) -> (String, String) { ("\(id):\(on ? "on" : "off")", "Turn \(name) \(on ? "On" : "Off")") }
    func still() -> Bool { direction == nil && number == nil && level == nil }  // only on or off was said

    if let said = mute {
      guard still(), !flip else { return nil }
      let on = power == false ? !said : said
      if thing == .mic { return ("micmute:\(on ? "on" : "off")", on ? "Mute Microphone" : "Unmute Microphone") }
      guard thing == nil || thing == .volume else { return nil }
      return ("mute:\(on ? "on" : "off")", on ? "Mute Sound" : "Unmute Sound")
    }
    if let on = power {
      guard still(), !flip else { return nil }
      switch thing {
      case .volume: return ("mute:\(on ? "off" : "on")", on ? "Unmute Sound" : "Mute Sound")
      case .mic: return ("micmute:\(on ? "off" : "on")", on ? "Unmute Microphone" : "Mute Microphone")
      case .wifi: return onOff("wifi", "Wi-Fi", on)
      case .bluetooth: return onOff("bluetooth", "Bluetooth", on)
      case .trueTone: return onOff("truetone", "True Tone", on)
      case .auto: return onOff("autobrightness", "Automatic Brightness", on)
      case .night: return onOff("nightshift", "Night Shift", on)
      case .dark: return onOff("darkmode", "Dark Mode", on)
      case .light: return ("darkmode:\(on ? "off" : "on")", "Turn \(on ? "Off" : "On") Dark Mode")
      case .keys: return on ? ("keyslight:50", "Set Keyboard Brightness to 50%") : ("keyslight:0", "Turn Keyboard Light Off")
      case .screen: return on ? nil : ("displayoff", "Turn Off Display")
      case .brightness, nil: return nil
      }
    }
    // "turn it up" is about sound
    if thing == nil, turned, direction != nil { thing = .volume }
    if thing == .light, typed.count == 1 || direction == nil && number == nil && level == nil && !more { return ("darkmode:off", "Turn Off Dark Mode") }
    let (id, name): (String, String)
    switch thing {
    case .volume: (id, name) = ("volume", "Volume")
    case .screen, .brightness: (id, name) = ("brightness", "Brightness")
    case .keys: (id, name) = ("keyslight", "Keyboard Brightness")
    default: return nil
    }
    if flip, !complaint { direction = plain && direction == nil ? -1 : direction.map { -$0 } }
    if direction == nil, more, number == nil, level == nil { direction = 1 }
    if let level { guard number == nil else { return nil }; return ("\(id):\(level)", "Set \(name) to \(level)%") }
    switch number {
    case .to(let n)? where direction != nil && !to: return n == 0 ? nil : by(direction! * n)
    case .to(let n)?: return ("\(id):\(Swift.min(100, n))", "Set \(name) to \(Swift.min(100, n))%")
    case .by(let n)?: guard n != 0, direction == nil || (direction! > 0) == (n > 0) else { return nil }; return by(n)
    case nil: return direction.map { $0 > 0 ? (id + "up", name + " Up") : (id + "down", name + " Down") }
    }
    func by(_ n: Int) -> (String, String) { ("\(id):\(n > 0 ? "+" : "")\(n)", "\(name) \(n > 0 ? "Up" : "Down") by \(abs(n))%") }
  }

  // MARK: Everything else

  private typealias Said = (id: String, name: String, feature: Feature)
  private static let small: Set<String> = ["the", "my", "this", "a", "please", "now", "just", "can", "you", "go", "to", "좀", "지금", "제발", "잠깐", "잠시"]
  private static let endings = ["해주세요", "해줘", "주세요", "줘", "하기", "해"]
  private static func said(_ typed: [String]) -> Said? {
    var text = typed.filter { !small.contains($0) }.joined()
    if let hit = sayings[text] { return hit }
    guard text.utf8.contains(where: { $0 > 127 }), let end = endings.first(where: { text.hasSuffix($0) }) else { return nil }
    text.removeLast(end.count)
    return sayings[text]
  }
  /// Any of the first with any of the second.
  private static let sayings: [String: Said] = {
    var out = [String: Said]()
    func add(_ id: String, _ name: String, _ feature: Feature, _ a: String, _ b: String) {
      for x in a.split(separator: " ") { for y in b.isEmpty ? [""] : b.split(separator: " ") { out[String(x + y)] = (id, name, feature) } }
    }
    let mac = "mac computer pc laptop macbook", songs = "song track music"
    add("lock", "Lock Mac", .system, "lock", mac + " screen display"); add("lock", "Lock Mac", .system, "화면 컴퓨터 맥", "잠가 잠궈 잠그기 잠금")
    add("sleep", "Sleep", .system, "sleep", ""); add("sleep", "Sleep", .system, "sleep", mac); add("sleep", "Sleep", .system, "putcomputer putmac", "sleep"); add("sleep", "Sleep", .system, "컴퓨터 맥", "재워 잠자기")
    add("displayoff", "Turn Off Display", .system, "화면 디스플레이 모니터", "꺼 끄기")
    add("shutdown", "Shut Down", .system, "turnoff shutdown poweroff switchoff", mac); add("shutdown", "Shut Down", .system, "컴퓨터 맥 전원", "꺼 끄기 종료")
    add("restart", "Restart", .system, "restart reboot", mac); add("restart", "Restart", .system, "컴퓨터 맥", "재시동 재시작 다시시작 다시켜")
    add("emptytrash", "Empty Trash", .system, "empty clear clean clearout", "trash bin trashcan recyclebin"); add("emptytrash", "Empty Trash", .system, "휴지통 쓰레기통", "비워 비우기")
    add("quitall", "Quit All Apps", .system, "close quit kill exit", "all allapps everything allapplications"); add("quitall", "Quit All Apps", .system, "앱다 앱모두 모든앱 앱전부", "꺼 종료 닫아 끄기")
    add("hideothers", "Hide Other Apps", .system, "hide", "others otherapps everythingelse")
    add("eject", "Eject All Disks", .system, "eject unmount", "all disk disks drive drives usb")
    add("media:next", "Media Next", .media, "next skip", songs); add("media:next", "Media Next", .media, "다음", "곡 노래 음악 곡틀어 노래틀어")
    add("media:previous", "Media Previous", .media, "previous last prev", songs); add("media:previous", "Media Previous", .media, "이전", "곡 노래 음악 곡틀어 노래틀어")
    add("media:play", "Media Play/Pause", .media, "play pause stop resume unpause", songs); add("media:play", "Media Play/Pause", .media, "음악 노래", "틀어 꺼 멈춰 재생 정지 일시정지"); add("media:play", "Media Play/Pause", .media, "멈춰", "")
    add("caffeinate", "Caffeinate", .caffeinate, "stayawake keepawake dontsleep don'tsleep don’tsleep nosleep preventsleep stopsleeping", ""); add("caffeinate", "Caffeinate", .caffeinate, "keepmac keepcomputer", "awake")
    add("caffeinate", "Caffeinate", .caffeinate, "잠들지마 자지마 잠자지마 컴퓨터자지마", "")
    add("meeting", "Join Next Meeting", .meetings, "join", "meeting call nextmeeting nextcall standup"); add("meeting", "Join Next Meeting", .meetings, "회의 미팅 다음회의 다음미팅", "참가 들어가 들어가기 입장")
    add("screensaver", "Start Screen Saver", .system, "화면보호기", "켜 시작 틀어")
    return out
  }()
}
