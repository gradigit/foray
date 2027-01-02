import AppKit
import Catalog
import EventKit

let meetingTargetPrefix = "foray-meeting:"

/// Today's meetings from Apple's Calendar, which also holds Google's once that account is added there. Read when the
/// launcher opens, kept in memory only. Return joins the call. macOS asks for Calendar the first time one is asked for.
final class Meetings {
  static let shared = Meetings()
  struct Meeting: Equatable {
    let id, title: String
    let start, end: Date
    let link: URL?
  }
  private(set) var today = [Meeting]()
  private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
  var changed: (() -> Void)?
  private let queue = DispatchQueue(label: "local.foray.meetings", qos: .userInitiated)
  private var shown = [Command]()

  // MARK: Rows

  static let words = ["today", "meeting", "meetings", "next meeting", "calendar today", "오늘", "회의", "미팅", "일정"]
  static func rows(_ list: [Meeting], now: Date = Date()) -> [Command] {
    list.map { Command("\($0.title)  ·  \(when($0, now))", meetingTargetPrefix + $0.id, aliases: words) }
  }
  var rows: [Command] { shown }
  static func when(_ m: Meeting, _ now: Date) -> String {
    let minutes = Int((m.start.timeIntervalSince(now) / 60).rounded(.up))
    if m.start <= now { return "now, until \(clock(m.end))" }
    return minutes < 60 ? "in \(minutes) min" : "at \(clock(m.start))"
  }
  private static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
  func detail(_ target: String) -> String { find(target)?.link == nil ? "Calendar" : "Join" }
  private func find(_ target: String) -> Meeting? { today.first { meetingTargetPrefix + $0.id == target } }

  /// The one to join: starting, or begun less than a quarter of an hour ago; else one that is going on; else what comes next.
  static func next(_ list: [Meeting], now: Date = Date()) -> Meeting? {
    let open = list.filter { $0.end > now }.sorted { $0.start < $1.start }
    return open.first { $0.start > now.addingTimeInterval(-900) && $0.start < now.addingTimeInterval(900) } ?? open.first { $0.start <= now } ?? open.first
  }

  // MARK: The call's address

  private static let hosts = [
    "zoom.us", "zoom.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "meet.jit.si", "facetime.apple.com",
    "chime.aws", "gotomeeting.com", "meet.goto.com", "bluejeans.com", "gather.town", "app.slack.com", "discord.gg", "discord.com", "around.co", "tuple.app", "cal.com",
  ]
  private static let links = try! NSRegularExpression(pattern: #"https://[^\s<>"'\)\]]+"#, options: .caseInsensitive)
  /// The first address of a known meeting service in these texts. Others, such as a document in the notes, are not calls.
  static func link(in texts: [String?]) -> URL? {
    for text in texts.compactMap({ $0 }) {
      let text = text.replacingOccurrences(of: "&amp;", with: "&")
      for m in links.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let r = Range(m.range, in: text), let url = URL(string: String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))) else { continue }
        let real = unwrapped(url)
        guard real.scheme == "https", real.user == nil, let host = real.host()?.lowercased(), hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }), real.path.count > 1 else { continue }
        // Ways to dial in or settings, not the call itself
        if ["support", "dialin", "tel"].contains(host.split(separator: ".").first.map(String.init) ?? "") || real.path.contains("meetingOptions") || real.path.contains("/zoomconference") { continue }
        return real
      }
    }
    return nil
  }
  /// Google and Outlook wrap addresses in their own.
  private static func unwrapped(_ url: URL) -> URL {
    let host = url.host()?.lowercased() ?? "", name = host.hasSuffix("google.com") && url.path == "/url" ? "q" : host.hasSuffix("safelinks.protection.outlook.com") ? "url" : nil
    guard let name, let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == name })?.value, let found = URL(string: inner) else { return url }
    return found
  }

  // MARK: Reading

  /// What is left of today, and the night after it: 18 hours from now.
  private static func read() -> [Meeting] {
    autoreleasepool {
      let store = EKEventStore(), now = Date()
      let events = store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(18 * 3600), calendars: nil))
      var seen = Set<String>()
      return events.filter { e in
        !e.isAllDay && e.status != .canceled && e.endDate > now && e.attendees?.first { $0.isCurrentUser }?.participantStatus != .declined
      }.sorted { $0.startDate < $1.startDate }.compactMap { e in
        // The same meeting in two calendars is one
        guard seen.insert("\(e.title ?? "") \(e.startDate.timeIntervalSince1970)").inserted else { return nil }
        return Meeting(
          id: "\(e.calendarItemIdentifier)@\(Int(e.startDate.timeIntervalSince1970))", title: e.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Meeting", start: e.startDate, end: e.endDate,
          link: link(in: [e.url?.absoluteString, e.location, e.notes]))
      }.prefix(12).map { $0 }
    }
  }
  /// When the launcher opens.
  func refresh(_ then: (() -> Void)? = nil) {
    guard allowed else { then?(); return }
    queue.async {
      let list = Self.read(), rows = Self.rows(list)
      DispatchQueue.main.async {
        let old = self.shown.map(\.name)
        (self.today, self.shown) = (list, rows)
        if rows.map(\.name) != old { self.changed?() }
        then?()
      }
    }
  }

  // MARK: Joining

  func open(_ target: String) {
    guard let m = find(target) else { return NSSound.beep() }
    join(m)
  }
  /// The command and its hotkey.
  func joinNext() {
    guard allowed else { return ask() }
    refresh { self.join(Self.next(self.today)) }
  }
  private func join(_ m: Meeting?) {
    Record.note("meeting: " + (m == nil ? "none left today, so Calendar opened" : m?.link == nil ? "it has no call address, so Calendar opened" : "joined at \(m!.link!.host() ?? "")"))
    if let link = m?.link { NSWorkspace.shared.open(link) } else { OpenHere.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"), on: nil) }
  }
  private func ask() {
    guard Home.bundle.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return Record.note("meeting: Calendar needs the built app") }
    if EKEventStore.authorizationStatus(for: .event) == .denied {
      Record.note("meeting: Calendar is not allowed, so System Settings opened")
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars")!)
      return
    }
    let store = EKEventStore()
    store.requestFullAccessToEvents { ok, error in
      withExtendedLifetime(store) {}
      Record.note("meeting: Calendar " + (ok ? "allowed" : "not allowed (\(error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "said no"))"))
      DispatchQueue.main.async {
        self.allowed = ok
        self.refresh()
      }
    }
  }
  /// Allowed or taken back in System Settings meanwhile.
  func look() { allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess; if !allowed, !shown.isEmpty { (today, shown) = ([], []); changed?() } }
}
