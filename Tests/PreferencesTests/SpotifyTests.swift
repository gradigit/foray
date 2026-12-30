import AppKit
import Catalog
import XCTest

@testable import Foray

final class SpotifyTests: XCTestCase {
  func testLikeAliasesAndFeatureSwitch() {
    let actions = Actions()
    let target = actionTargetPrefix + "spotify:like"
    let catalog = Catalog(actions.rows)
    for query in ["like", "save song", "spotify like", "spotify save", "unlike", "좋아요"] {
      XCTAssertEqual(catalog.search(query).first?.target, target, query)
    }
    XCTAssertEqual(catalog.search("play").first?.target, actionTargetPrefix + "spotify:playpause")
    actions.disabled.insert(.spotify)
    XCTAssertFalse(actions.rows.contains { $0.target == target })
  }

  func testLikeOnlyTargetsSpotify() {
    var events: [CGEvent] = []
    func record(_ event: CGEvent, _ pid: pid_t) {
      XCTAssertEqual(pid, 123)
      events.append(event)
    }
    XCTAssertFalse(Actions.postSpotifyLike(bundleID: "com.apple.finder", pid: 123, post: record))
    XCTAssertFalse(Actions.postSpotifyLike(bundleID: "com.spotify.client", pid: -1, post: record))
    XCTAssertTrue(events.isEmpty)
    XCTAssertTrue(Actions.postSpotifyLike(bundleID: "com.spotify.client", pid: 123, post: record))
    XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
    for event in events {
      XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), 11)
      XCTAssertEqual(event.flags, [.maskAlternate, .maskShift])
    }
  }

  func testLikeRowSaysWhatItDoes() {
    let song = "spotify:track:1"
    XCTAssertEqual(Actions.likeRow(nil, song: "A").does, .toggle)
    XCTAssertEqual(Actions.likeRow(.init(connected: true, track: song, liked: nil), song: "A").does, .nothing)
    let liked = Actions.likeRow(.init(connected: true, track: song, liked: true), song: "A")
    XCTAssertTrue(liked.name.contains("Remove"))
    XCTAssertEqual(liked.does, .tell("remove \(song)"))
    XCTAssertEqual(Actions.likeRow(.init(connected: true, track: song, liked: false), song: "A").does, .tell("save \(song)"))
  }

  func testSearchPrefixAndRows() {
    XCTAssertEqual(SpotifySearch.query("sp daft punk "), "daft punk")
    XCTAssertEqual(SpotifySearch.query("SP "), "")
    XCTAssertNil(SpotifySearch.query("spotify"))
    XCTAssertTrue(SpotifySearch.problem(["error": "connect"])!.target.hasSuffix("overlay:settings"))
    XCTAssertNotNil(SpotifySearch.problem(nil))
    XCTAssertNil(SpotifySearch.problem(["rows": []]))
    XCTAssertNil(SpotifySearch.ask(["do": "x"], path: "/nonexistent.sock"))
  }

  func testShuffleRow() {
    func name(_ reply: [String: Any]) -> String? { SpotifySearch.shuffle(reply).map { SpotifySearch.shuffleRow($0).name } }
    XCTAssertEqual(name(["ok": true, "on": false, "smart": true]), "Shuffle: Off")
    XCTAssertEqual(name(["ok": true, "on": true, "smart": false]), "Shuffle: On")
    XCTAssertEqual(name(["ok": true, "on": true, "smart": true]), "Shuffle: Smart Shuffle")
    XCTAssertNil(name(["ok": false]))
    XCTAssertNil(name(["error": "unknown request"]))
  }

  func testSpotifyPlaces() {
    let s = SpotifySearch.shared
    let list = Command("Mix", SpotifySearch.target + "spotify:playlist:p"), song = Command("Song", SpotifySearch.target + "spotify:track:t")
    XCTAssertNil(s.open(song, from: "sp so"))
    XCTAssertEqual(s.open(list, from: "sp mi"), "sp ")
    XCTAssertEqual(s.place, .list(uri: "spotify:playlist:p", name: "Mix"))
    XCTAssertNil(s.pickPlaylist(for: list, from: "sp "))
    XCTAssertEqual(s.pickPlaylist(for: song, from: "sp son"), "sp ")
    XCTAssertEqual(s.place, .add(uri: "spotify:track:t", name: "Song"))
    XCTAssertEqual(s.goBack(), "sp son")
    XCTAssertEqual(s.goBack(), "sp mi")
    XCTAssertNil(s.goBack())
    XCTAssertEqual(s.place, .home)
    _ = s.open(list, from: "sp ")
    s.closed()
    XCTAssertEqual(s.place, .home)
  }

  func testResultsThatStillFitStayWhileSpotifyAnswers() {
    let t = SpotifySearch.target
    let rows = [Command("Creep", t + "spotify:track:1"), Command("Radio Ga Ga", t + "spotify:track:2"), Command("Beyoncé Mix", t + "spotify:playlist:3"), Command("좋은 날", t + "spotify:track:4")]
    let details = [t + "spotify:track:1": "Radiohead", t + "spotify:track:2": "Queen", t + "spotify:track:4": "IU"]
    func left(_ query: String) -> [String] { SpotifySearch.fitting(rows, query, details).map(\.name) }
    XCTAssertEqual(left("radio"), ["Creep", "Radio Ga Ga"], "in the order they had")
    XCTAssertEqual(left("radiohe"), ["Creep"], "by the artist")
    XCTAssertEqual(left("creep radioh"), ["Creep"], "a word from each")
    XCTAssertEqual(left("beyonce"), ["Beyoncé Mix"])
    XCTAssertEqual(left("iu 좋은"), ["좋은 날"])
    XCTAssertEqual(left("miles"), [], "nothing that no longer fits")
  }

  func testLooseMatchesOfYoursComeAfterSongs() {
    func row(_ name: String, _ uri: String, _ aliases: [String] = []) -> Command { Command(name, SpotifySearch.target + uri, aliases: aliases) }
    let found = [row("Creep", "spotify:track:1"), row("No Surprises", "spotify:track:2"), row("OK Computer", "spotify:album:3"), row("Radiohead Mix", "spotify:playlist:4")]
    func names(_ own: [Command], _ query: String, _ found: [Command]) -> [String] { SpotifySearch.ordered(own, found, query).map(\.name) }
    let loose = row("Coldplay, Radiohead y mas", "spotify:playlist:a"), mine = row("Radiohead nights", "spotify:playlist:b")
    XCTAssertEqual(names([loose, mine], "radioh", found), ["Radiohead nights", "Creep", "No Surprises", "Coldplay, Radiohead y mas", "OK Computer", "Radiohead Mix"])
    XCTAssertEqual(names([loose], "radioh", []), ["Coldplay, Radiohead y mas"], "alone while Spotify answers")
    XCTAssertEqual(names([row("Radiohead Mix", "spotify:playlist:4")], "radio", found).filter { $0 == "Radiohead Mix" }.count, 1, "yours isn't shown twice")
    XCTAssertEqual(names([row("Shuffle: On", "shuffle", ["shuffle", "smart shuffle"])], "smart", found).first, "Shuffle: On", "by its other name")
    XCTAssertEqual(names([row("좋은 노래", "spotify:playlist:k")], "whgdms", found).first, "좋은 노래", "typed on the English layout")
    XCTAssertEqual(names([row("Jazz", "spotify:playlist:j")], "ㅓㅁㅋ", found).first, "Jazz", "typed on the Korean layout")
  }
}
