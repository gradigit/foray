import Catalog
import XCTest
@testable import Foray

final class PhraseTests: XCTestCase {
  private func check(_ list: [(String, String)]) {
    for (texts, id) in list { for text in texts.components(separatedBy: " | ") { XCTAssertEqual(Phrases.row(text)?.target, actionTargetPrefix + id, text) } }
  }
  func testBothDirections() {
    check([
      ("brighten | brighten this up | brighten screen | make it brighter | increase brightness | turn up brightness | turn up the brightness | too dark | screen too dark | more brightness | 화면 밝게 해줘 | 밝기 올려줘 | 너무 어두워 | 화면 좀 더 밝게", "brightnessup"),
      ("dim | dim screen | dim the screen | dim this down | darken | darker | lower brightness | turn down the brightness | too bright | screen too bright | less bright | less brightness | 화면 어둡게 해줘 | 밝기 낮춰 | 너무 밝아 | 화면이 너무 밝아", "brightnessdown"),
      ("louder | turn it up | turn up volume | turn up the volume | raise volume | too quiet | make it louder | 볼륨 높여줘 | 소리 크게 | 소리 좀 키워줘", "volumeup"),
      ("quieter | softer | quiet | turn it down | turn the volume down | lower volume | too loud | 음량 줄여 | 조용히 해줘 | 소리 작게 해줘", "volumedown"),
      ("turn up keyboard brightness | keyboard brighter | 키보드 밝게", "keyslightup"), ("dim keyboard | 키보드 어둡게", "keyslightdown"),
    ])
  }
  func testAmounts() {
    check([
      ("volume max | max volume | full volume | 볼륨 최대 | volume 200", "volume:100"), ("volume half | 볼륨 절반으로", "volume:50"), ("set volume to 40 | turn volume down to 40 | 40% volume", "volume:40"),
      ("volume +10 | volume up 10 | raise volume 10%", "volume:+10"), ("volume -10 | turn volume down 10", "volume:-10"),
      ("brightness max | max brightness | full brightness | 밝기 최대로", "brightness:100"), ("brightness down 20", "brightness:-20"), ("min brightness", "brightness:0"),
    ])
  }
  func testOnAndOffSetAndNeverToggle() {
    check([
      ("mute | silence | sound off | turn off sound | 소리 꺼줘 | 음소거 | volume off", "mute:on"), ("unmute | sound on | 소리 켜줘 | 음소거 해제 | mute off", "mute:off"),
      ("mute mic | mic off | 마이크 꺼줘", "micmute:on"), ("unmute mic | mic on", "micmute:off"),
      ("turn off wifi | wifi off | disconnect wifi | turn wi-fi off | 와이파이 꺼줘", "wifi:off"), ("turn on wifi | enable wifi | 와이파이 켜줘", "wifi:on"),
      ("disable bluetooth | bt off | 블루투스 꺼", "bluetooth:off"), ("enable bluetooth", "bluetooth:on"),
      ("dark mode on | 다크 모드 켜줘 | light mode off", "darkmode:on"), ("turn off dark mode | light mode | light mode on | 라이트 모드", "darkmode:off"),
      ("night shift off", "nightshift:off"), ("auto brightness off | 자동 밝기 꺼줘", "autobrightness:off"), ("true tone on", "truetone:on"),
      ("keyboard light off | backlight off", "keyslight:0"), ("screen off | turn off screen | 화면 꺼줘", "displayoff"),
    ])
  }
  func testOtherSayings() {
    check([
      ("lock my mac | lock the screen | 화면 잠가줘", "lock"), ("put my computer to sleep | sleep mac", "sleep"), ("turn off computer | shut down my mac | 컴퓨터 꺼줘", "shutdown"), ("restart my mac | 맥 재시작해줘", "restart"),
      ("empty bin | clear trash | 휴지통 비워줘", "emptytrash"), ("close all apps | 앱 다 꺼줘", "quitall"), ("next song | skip song | 다음 노래 틀어줘", "media:next"), ("pause music | stop music | 음악 꺼줘", "media:play"),
      ("stay awake | don't sleep", "caffeinate"),
    ])
  }
  func testWhatIsNotUnderstoodStaysASearch() {
    for text in ["", " ", "up", "down", "on", "off", "max", "10", "50%", "more", "to", "it", "the screen", "screen on", "music", "sound", "brightness", "dark mode", "volume up down", "louder quieter", "wifi bluetooth off", "wifi on off", "mute volume up",
      "dim sum", "dark souls", "volume licensing", "bright data", "sound cloud", "screen sharing", "screen time", "display off topic", "max payne", "lightroom", "wifi password", "turn off notifications", "shut up", "크롬", "커서", "소리꾼", "brightness +0"] {
      XCTAssertNil(Phrases.row(text), text)
    }
  }
  func testTimersAsPeopleSayThem() {
    for (text, name) in [("set a timer for 10 minutes", "Start 10 min timer"), ("10 minute timer", "Start 10 min timer"), ("10-minute timer", "Start 10 min timer"), ("set a 90 second timer", "Start 1 min 30 s timer"), ("timer for 10 min", "Start 10 min timer"), ("10분 타이머", "Start 10 min timer"), ("10분 타이머 맞춰줘", "Start 10 min timer"), ("remind me in 20 minutes to call Jin", "Start 20 min timer — call Jin")] {
      XCTAssertEqual(Timers.shared.typedRow(text)?.name, name, text)
    }
    for text in ["egg timer", "set timer", "remind me", "start timer app", "remind me in Seoul"] { XCTAssertNil(Timers.shared.typedRow(text), text) }
  }
  @MainActor func testItLeadsWithoutDoublesAndYoursStaysFirst() {
    _ = NSApplication.shared
    let rows = Controls.shared.rows
    let palette = Palette(Catalog(rows), [])
    palette.type("brighten this up")
    XCTAssertEqual(palette.firstForTests?.name, "Brightness Up")
    palette.type("lower brightness")
    XCTAssertEqual((Mirror(reflecting: palette).children.first { $0.label == "matches" }?.value as? [Command])?.filter { $0.name == "Brightness Down" }.count, 1)
    palette.replaceApps(Catalog([Command("Dim", "/Applications/Dim.app")] + rows))
    palette.type("dim")
    XCTAssertEqual(palette.firstForTests?.name, "Dim", "an app of that name")
  }
  func testCostsNothingToTyping() {
    let texts = ["cal", "visual studio code", "turn down the brightness", "화면 좀 더 밝게", "some long search that means nothing here"]
    _ = Phrases.row("x")
    let t = DispatchTime.now().uptimeNanoseconds
    for i in 0..<5000 { _ = Phrases.row(texts[i % 5]) }
    let each = Double(DispatchTime.now().uptimeNanoseconds - t) / 5e6
    print("phrase µs (debug):", each)
    XCTAssertLessThan(each, 500)
  }
}
