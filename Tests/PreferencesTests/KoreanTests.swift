import AppKit
import Catalog
import XCTest
@testable import Foray

final class KoreanTests: XCTestCase {
  private func hangul(_ words: [String]?) -> Bool { words?.contains { $0.range(of: "[가-힣]", options: .regularExpression) != nil } == true }

  func testEverythingBuiltInHasAKoreanName() {
    let old = (Companions.spotify, Companions.liquidBar)
    (Companions.spotify, Companions.liquidBar) = (true, true)
    defer { (Companions.spotify, Companions.liquidBar) = old }
    for row in Actions.shared.rows + [Updates.row, FirstRun.row] where !row.name.hasPrefix("Now Playing") { XCTAssertTrue(hangul(row.aliases), row.name) }
    let all = settingsPanes(available: Set((try! String(contentsOfFile: "Sources/Foray/SettingsPanes.swift", encoding: .utf8)).matches(of: #/"(com\.apple\.[^"]+)"/#).map { String($0.1) }))
    XCTAssertGreaterThan(all.count, 40)
    for row in all { XCTAssertTrue(hangul(row.aliases), row.name) }
    for s in Setting.all + Feature.allCases.map(Setting.feature) { XCTAssertTrue(hangul(Korean.settings[s.id].map { [$0] }), s.id) }
  }
  private func first(_ text: String, _ rows: [Command]? = nil) -> String? { Catalog((rows ?? Actions.shared.rows + settingsPanes() + apps(korean: true))).search(text).first?.name }
  func testKoreanFindsTheCommand() {
    for (text, name) in [
      ("음소거", "Mute / Unmute Sound"), ("볼륨 올리기", "Volume Up"), ("볼륨 크게", "Volume Up"), ("소리 줄이기", "Volume Down"), ("밝기 낮추기", "Brightness Down"), ("자동 밝기", "Toggle Automatic Brightness"),
      ("잠금", "Lock Mac"), ("재시동", "Restart"), ("휴지통 비우기", "Empty Trash"), ("다크 모드", "Toggle Dark Mode"), ("블루투스", "Bluetooth"), ("배경화면", "Wallpaper"),
      ("계산기", "Calculator"), ("캘린더", "Calendar"), ("메모", "Notes"), ("시스템 설정", "System Settings"), ("파인더", "Finder"), ("메일", "Mail"),
      // halfway through a syllable, the other keyboard layout, and first consonants
      ("음속", "Mute / Unmute Sound"), ("dmathrj", "Mute / Unmute Sound"), ("rPtksrl", "Calculator"), ("ㄱㅅㄱ", "Calculator"), ("ㅇㅅㄱ", "Mute / Unmute Sound"),
      ("volume", "Volume Up"), ("mute", "Mute / Unmute Sound"), ("brightness", "Brightness Up"), ("sleep", "Sleep"),
    ] { XCTAssertEqual(first(text), name, text) }
  }
  func testFirstConsonants() {
    let rows = [Command("System Settings", "a", aliases: ["시스템 설정"]), Command("카카오톡", "b"), Command("Terminal", "c"), Command("값싼 옷", "d")]
    for (text, name) in [("ㅋㅋㅇㅌ", "카카오톡"), ("ㅋㅋ", "카카오톡"), ("ㅅㅅㅌ", "System Settings"), ("ㅅㅈ", "System Settings"), ("ㄱㅆ", "값싼 옷"), ("ㅅㄷㄱ", "Terminal")] {
      XCTAssertEqual(first(text, rows), name, text)
    }
    XCTAssertEqual(first("ㄳ", [Command("가수", "a")]), "가수", "typing ㄱ and ㅅ shows ㄳ")
    // English keeps its order: one or two letters that also spell a Korean syllable don't jump ahead
    let mixed = [Command("Notes", "n", aliases: ["메모"]), Command("Snap", "s")]
    XCTAssertEqual(Catalog(mixed).search("ap").map(\.name), ["Snap", "Notes"])
  }
  func testLengthsOfTime() {
    for (text, seconds, rest) in [
      ("25m tea", 1500, "tea"), ("25 tea", 1500, "tea"), ("90s", 90, ""), ("1h30m bread", 5400, "bread"), ("1h30", 5400, ""), ("1.5 hours", 5400, ""), ("25m 5m break", 1500, "5m break"),
      ("5 h2o", 300, "h2o"), ("25분 녹차", 1500, "녹차"), ("1시간 30분", 5400, ""), ("1시간30분 빵", 5400, "빵"), ("1시간 반 빵", 5400, "빵"), ("30초", 30, ""), ("25ㅡ 녹차", 1500, "녹차"),
    ] {
      let read = Span.read(text)
      XCTAssertEqual(read?.seconds, seconds, text)
      XCTAssertEqual(read?.rest, rest, text)
    }
    for text in ["", "tea", "0", "-5m", "25tea", "1h2o", "5.", "1.2.3m", "3:30", "9999h", String(repeating: "9", count: 400)] { XCTAssertNil(Span.read(text), text) }
  }
  func testSums() {
    for (text, answer) in [
      ("5마일 킬로미터로", "8.04672 km"), ("5마일을 킬로미터로", "8.04672 km"), ("5마일은 몇 킬로미터", "8.04672 km"), ("5마일 킬로로", "8.04672 km"), ("5파운드 킬로로", "2.26796185 kg"),
      ("30평 제곱미터로", "99.173553719 m²"), ("섭씨 100도 화씨로", "212 °F"), ("화씨 212도 섭씨로", "100 °C"), ("2시간 분으로", "120 min"),
      ("200의 20%", "40"), ("200의 20퍼센트", "40"), ("3 더하기 4", "7"), ("1만 5천 더하기 5", "15005"), ("3만 나누기 2", "15000"),
    ] { XCTAssertEqual(Calculator.row(text)?.target, copyTargetPrefix + answer, text) }
    for text in ["한글", "메모 2", "2026년 1월", "3월 5일", "회의 3시", "아이폰 15", "1만"] { XCTAssertNil(Calculator.row(text), text) }
    XCTAssertTrue(KoreanSums.readings("5만원 달러로").contains("50000 KRW to USD"))
    XCTAssertTrue(KoreanSums.readings("100달러는 몇 원").contains("100 USD to KRW"))
    XCTAssertTrue(KoreanSums.readings("1만 5천원을 엔으로").contains("15000 KRW to JPY"))
  }
}

final class ControlsTests: XCTestCase {
  func testTypedLevels() {
    for (text, name) in [("volume 40", "Set Volume to 40%"), ("볼륨 40%", "Set Volume to 40%"), ("패ㅣㅕㅡㄷ 0", "Set Volume to 0%"), ("qhffba 100", "Set Volume to 100%"), ("밝기 60", "Set Brightness to 60%")] {
      XCTAssertEqual(Phrases.row(text)?.name, name, text)
    }
    for text in ["volume", "volume 4 0", "volume 1000", "volume-projection"] { XCTAssertNil(Phrases.row(text), text) }
    XCTAssertEqual(Actions.shared.typedRows("카페인 2시간").map(\.target), [actionTargetPrefix + "caffeinate:120"])
    XCTAssertEqual(Actions.shared.typedRows("lid 90m").map(\.name), ["Stay Awake with Lid Closed for 90 min"])
    XCTAssertEqual(Actions.shared.typedRows("caf 30m").map(\.name), ["Caffeinate for 30 min"])
    XCTAssertTrue(Actions.shared.typedRows("caf 30m tea").isEmpty)
  }
  func testOffInSettings() {
    defer { Actions.shared.disabled = [] }
    Actions.shared.disabled = [.controls]
    XCTAssertNil(Phrases.row("volume 40"))
    XCTAssertNotNil(Phrases.row("dark mode on"))
    XCTAssertFalse(Actions.shared.rows.contains { Controls.owns(String($0.target.dropFirst(actionTargetPrefix.count))) })
  }
  /// Only reads. `Foray --controls test` moves them.
  func testEveryControlIsOwnedAndAWrongOneSaysWhy() {
    for c in Controls.commands { XCTAssertTrue(Controls.owns(c.id)) }
    XCTAssertThrowsError(try Controls.change("output:nothing", nil)) { XCTAssertEqual("\($0)", "that device is gone") }
    XCTAssertThrowsError(try Controls.change("brightnessup", nil)) { XCTAssertTrue("\($0)".contains("any connected display")) }
  }
  func testAFailureIsExplainedByTheLogAlone() throws {
    let old = Record.file, file = FileManager.default.temporaryDirectory.appendingPathComponent("foray-log-\(UUID().uuidString)")
    defer { Record.file = old; try? FileManager.default.removeItem(at: file) }
    Record.file = file
    Controls.shared.run("output:a-speaker-that-left")
    let until = Date().addingTimeInterval(3)
    var text = ""
    while text.isEmpty, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); Record.flush(); text = (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
    XCTAssertTrue(text.contains("control output failed: that device is gone"), text)
    XCTAssertFalse(text.contains("a-speaker-that-left"), "the log names no device")
  }
  func testTheLogKeepsItsSize() throws {
    let old = Record.file, file = FileManager.default.temporaryDirectory.appendingPathComponent("foray-log-\(UUID().uuidString)")
    defer { Record.file = old; try? FileManager.default.removeItem(at: file) }
    Record.file = file
    for i in 0..<3000 { Record.note("line \(i) " + String(repeating: "x", count: 150)) }
    Record.flush()
    let text = try String(contentsOf: file, encoding: .utf8)
    XCTAssertLessThanOrEqual(text.utf8.count, Record.limit)
    XCTAssertTrue(text.hasSuffix("line 2999 " + String(repeating: "x", count: 150) + "\n"))
    XCTAssertTrue(text.split(separator: "\n").allSatisfy { $0.contains("] line ") }, "whole lines only")
  }
}

final class TimerTests: XCTestCase {
  func testTypedRows() {
    for (text, name) in [
      ("timer 25m tea", "Start 25 min timer — tea"), ("타이머 25분 녹차", "Start 25 min timer — 녹차"), ("timer 25분", "Start 25 min timer"), ("샤ㅡㄷㄱ 25ㅡ", "Start 25 min timer"),
      ("timer 90s", "Start 1 min 30 s timer"), ("xkdlaj 1h", "Start 1 h timer"), ("timer 10m g", "Start 10 min timer — g"),
    ] { XCTAssertEqual(Timers.shared.typedRow(text)?.name, name, text) }
    for text in ["timer", "timer ", "timers 5m", "타이머", "timer tea", "g timer 5m"] { XCTAssertNil(Timers.shared.typedRow(text), text) }
  }
  func testEndsCancelsAndSurvivesARestart() throws {
    let suite = "foray-timer-test-" + UUID().uuidString, store = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    var early: Timers? = Timers(store) { _ in XCTFail("belongs to the app that quit") }
    early?.run(timerTargetPrefix + "start:1:a:b")
    early?.run(timerTargetPrefix + "start:600:long")
    early = nil
    Thread.sleep(forTimeInterval: 1.1)
    let ended = expectation(description: "the one that ended meanwhile is reported")
    let next = Timers(store) { XCTAssertEqual($0.label, "a:b"); ended.fulfill() }
    next.restore()
    wait(for: [ended], timeout: 3)
    XCTAssertEqual(next.items.map(\.label), ["long"])
    XCTAssertEqual(Catalog(next.rows).search("타이머").count, 1)
    next.run(try XCTUnwrap(next.rows.first).target)
    XCTAssertTrue(next.items.isEmpty)
    XCTAssertNil(store.data(forKey: "timers"))
  }
}
