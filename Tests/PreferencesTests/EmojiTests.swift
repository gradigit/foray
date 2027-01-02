import AppKit
import Catalog
import XCTest

@testable import Foray

final class EmojiTests: XCTestCase {
  private func top(_ query: String) -> String? {
    Emoji.search(query).first.map { String($0.target.dropFirst(copyTargetPrefix.count)) }
  }

  func testBestMatchFirst() {
    for (query, emoji) in [
      ("fire", "🔥"), ("Fire", "🔥"), ("fir", "🔥"), ("heart", "❤️"), ("red heart", "❤️"), ("tada", "🎉"),
      ("party", "🎉"), ("+1", "👍"), ("-1", "👎"), ("thumbs up", "👍"), ("thumbs_up", "👍"),
      ("thumbsup", "👍"), ("thumbs down", "👎"), ("ok", "👌"), ("rocket", "🚀"), ("laugh", "😂"),
      ("smile", "😄"), ("cry", "😢"), ("sob", "😭"), ("100", "💯"), ("check", "✅"), ("think", "🤔"),
      ("shrug", "🤷"), ("facepalm", "🤦"), ("dog", "🐶"), ("cat", "🐱"), ("pizza", "🍕"), ("coffee", "☕"),
      ("korea", "🇰🇷"), ("piñata", "🪅"), ("cake birthday", "🎂"), ("blue heart", "💙"), ("fire:", "🔥"),
      ("joy", "😂"), ("skull", "💀"), ("eyes", "👀"), ("wave", "👋"), ("star", "⭐"), ("japan", "🇯🇵"), ("woman", "👩"), ("pen", "🖊️"), ("down", "⬇️"),
      ("christmas", "🎄"), ("1", "1️⃣"), ("crying laughing", "😂"), ("lgtm", "👍"), ("france", "🇫🇷"),
    ] { XCTAssertEqual(top(query), emoji, query) }
  }

  func testKoreanAndBothKeyboardLayouts() {
    for (query, emoji) in [
      ("불", "🔥"), ("하트", "❤️"), ("빨간 하트", "❤️"), ("빨간하트", "❤️"), ("파란 하트", "💙"), ("웃음", "😂"),
      ("축하", "🎉"), ("축하해", "🎉"), ("감사합니다", "🙏"), ("사랑", "❤️"), ("사랑합니다", "❤️"), ("한국", "🇰🇷"), ("생일", "🎂"), ("로켓", "🚀"),
      ("ㅋㅋ", "😂"), ("ㅠㅠ", "😭"), ("고양이", "🐱"), ("커피", "☕"), ("개", "🐶"), ("바다", "🌊"), ("일본", "🇯🇵"),
      // Half-typed syllables, then each language with the other layout on.
      ("핱", "❤️"), ("략ㄷ", "🔥"), ("ㅗㄷㅁㄱㅅ", "❤️"), ("gkxm", "❤️"), ("qnf", "🔥"),
    ] { XCTAssertEqual(top(query), emoji, query) }
    XCTAssertNotEqual(Emoji.search("gkxm", layouts: false).first?.target, copyTargetPrefix + "❤️")
    XCTAssertEqual(Emoji.search("하트", layouts: false).first?.target, copyTargetPrefix + "❤️")
  }

  func testTyposEmptyAndUnknown() {
    XCTAssertEqual(top("rokcet"), "🚀")
    XCTAssertEqual(top("piza"), "🍕")
    XCTAssertEqual(Emoji.search("").first?.target, copyTargetPrefix + "😂")
    XCTAssertEqual(Emoji.search("  :: ").count, Emoji.search("").count)
    XCTAssertTrue(Emoji.search("qxzvqxzv").isEmpty)
    let hits = Emoji.search("face").map(\.target)
    XCTAssertEqual(Set(hits).count, hits.count)
  }

  func testTuningListsNameRealEmoji() {
    let known = Set(emojiData.split(separator: "\n").map { String($0.prefix { $0 != "\t" }) })
    XCTAssertGreaterThan(known.count, 1800)
    XCTAssertEqual(Set(Emoji.popular).count, Emoji.popular.count)
    for emoji in Emoji.popular + Emoji.synonyms.map(\.emoji) { XCTAssertTrue(known.contains(emoji), emoji) }
  }

  /// Through the panel: the colon wins over the web prefix and agents, and a background reload leaves the rows alone.
  @MainActor
  func testThroughThePanel() {
    _ = NSApplication.shared
    _ = Emoji.search("")  // ready: otherwise the first ":" shows its rows a moment later
    let palette = Palette(Catalog([Command("Fire Station", "/tmp")]), [])
    func first() -> String? { palette.firstForTests?.target }
    for (text, emoji) in [(":fire", "🔥"), (": fire", "🔥"), (":불", "🔥"), ("이모지 불", "🔥"), ("emoji fire", "🔥"), (":heart g", "💗")] {
      palette.type(text)
      XCTAssertEqual(first(), copyTargetPrefix + emoji, text)
      palette.replaceApps(Catalog([Command("Heart App", "/tmp")]))
      XCTAssertEqual(first(), copyTargetPrefix + emoji, text)
    }
    for (text, name) in [("timer 10m g", "Start 10 min timer — g"), ("timer 10m claude", "Start 10 min timer — claude"), ("볼륨 30", "Set Volume to 30%")] {
      palette.type(text)
      XCTAssertEqual(palette.firstForTests?.name, name)
      palette.replaceApps(Catalog([Command("Other", "/tmp")]))
      XCTAssertEqual(palette.firstForTests?.name, name)
    }
    palette.type("테마 ")
    XCTAssertEqual(first()?.hasPrefix(themeTargetPrefix), true)
  }
}
