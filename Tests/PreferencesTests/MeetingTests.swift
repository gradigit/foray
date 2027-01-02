import Catalog
import XCTest
@testable import Foray

/// With made-up meetings. The real calendar is never read here.
final class MeetingTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private func m(_ id: String, _ from: Double, _ to: Double, link: Bool = true) -> Meetings.Meeting {
    .init(id: id, title: id, start: now.addingTimeInterval(from * 60), end: now.addingTimeInterval(to * 60), link: link ? URL(string: "https://meet.google.com/abc") : nil)
  }
  func testFindsTheCall() {
    for (text, url) in [
      ("Join with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial: (US) +1 555", "https://meet.google.com/abc-defg-hij"),
      ("https://us02web.zoom.us/j/123?pwd=a.b&amp;from=x.", "https://us02web.zoom.us/j/123?pwd=a.b&from=x"),
      ("Agenda https://docs.google.com/document/d/1 then <a href=\"https://teams.microsoft.com/l/meetup-join/19%3a\">", "https://teams.microsoft.com/l/meetup-join/19%3a"),
      ("https://www.google.com/url?q=https%3A%2F%2Fzoom.us%2Fj%2F9&sa=D", "https://zoom.us/j/9"),
      ("https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2F1&data=x", "https://teams.microsoft.com/l/meetup-join/1"),
    ] { XCTAssertEqual(Meetings.link(in: [nil, text])?.absoluteString, url, text) }
    for text in ["", "Room 4", "https://docs.google.com/document/d/1", "http://zoom.us/j/1", "https://zoom.us.evil.com/j/1", "https://evil.com/?zoom.us/j/1", "https://zoom.us@evil.com/j/1", "https://notzoom.us/j/1", "https://zoom.us/", "https://support.zoom.us/hc/1", "https://www.google.com/url?q=https%3A%2F%2Fevil.com%2Fa"] {
      XCTAssertNil(Meetings.link(in: [text]), text)
    }
  }
  func testWhichIsNext() {
    func next(_ l: [Meetings.Meeting]) -> String? { Meetings.next(l, now: now)?.id }
    XCTAssertEqual(next([m("long", -60, 60), m("soon", 5, 30)]), "soon", "one that starts beats one that is going on")
    XCTAssertEqual(next([m("late", -5, 25), m("later", 40, 60)]), "late", "you can still join late")
    XCTAssertEqual(next([m("long", -60, 60), m("later", 40, 60)]), "long")
    XCTAssertEqual(next([m("over", -60, -1), m("evening", 300, 360)]), "evening")
    XCTAssertNil(next([m("over", -60, -1)]))
  }
  func testRows() {
    let rows = Meetings.rows([m("Standup", 12, 30), m("Now", -5, 30)], now: now)
    XCTAssertEqual(rows[0].name, "Standup  ·  in 12 min")
    XCTAssertTrue(rows[1].name.hasPrefix("Now  ·  now, until "))
    for word in ["today", "회의", "standup"] { XCTAssertEqual(Catalog(rows).search(word).first?.name, rows[0].name, word) }
    for text in ["join", "join my meeting", "next meeting", "회의 참가"] { XCTAssertTrue(Catalog(Actions.shared.rows).search(text).first?.target == actionTargetPrefix + "meeting" || Phrases.row(text)?.target == actionTargetPrefix + "meeting", text) }
  }
}
