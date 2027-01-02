import AppKit
import Catalog

extension Command {
  var primaryAction: String {
    if target == settingsTarget { return "Open Settings" }
    if target.hasPrefix(snippetTargetPrefix) { return "Paste" }
    if target.hasPrefix(askTargetPrefix) { return "Ask" }
    if target.hasPrefix(meetingTargetPrefix) { return Meetings.shared.detail(target) == "Join" ? "Join" : "Open Calendar" }
    if let verb = Addons.of(target)?.verb(target) { return verb }
    if target.hasPrefix(themeTargetPrefix) { return "Use Theme" }
    if target == Updates.target { return Updates.shared.news == nil ? "Check" : "See What’s New" }
    if target.hasPrefix(actionTargetPrefix), target != FirstRun.target { return "Run" }
    if template { return "Add Search Terms" }
    if target.hasPrefix("https://") { return "Open Link" }
    if target.hasSuffix(".app") { return "Open Application" }
    if target.hasPrefix(settingsPanePrefix) { return "Open System Settings" }
    return "Open"
  }
}

// Capture the result at invocation, even if the catalog reloads during tracking.
final class ResultActions: NSObject {
  private let item: Command
  private let open: (Command) -> Void
  private let hide: () -> Void
  init(_ item: Command, open: @escaping (Command) -> Void, hide: @escaping () -> Void) {
    self.item = item
    self.open = open
    self.hide = hide
  }
  func makeMenu() -> NSMenu {
    let menu = NSMenu()
    func add(_ title: String, _ symbol: String, _ action: Selector) {
      let option = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      option.target = self
      option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    add(item.primaryAction, "return", #selector(performPrimary))
    if let url = item.url, item.target != settingsTarget, !item.target.hasPrefix(snippetTargetPrefix), !item.target.hasPrefix(askTargetPrefix), !item.target.hasPrefix(meetingTargetPrefix) {
      if url.isFileURL { add("Reveal in Finder", "folder", #selector(reveal)) }
      add(url.isFileURL ? "Copy Path" : "Copy Link", "doc.on.doc", #selector(copyLocation))
    }
    add("Copy Name", "textformat", #selector(copyName))
    return menu
  }
  func present(at button: NSButton) {
    let menu = makeMenu()
    menu.popUp(
      positioning: nil,
      at: NSPoint(
        x: button.bounds.maxX - menu.size.width, y: button.bounds.minY - menu.size.height - 6),
      in: button)
  }
  @objc private func performPrimary() { open(item) }
  @objc private func reveal() {
    guard let url = item.url, url.isFileURL else { return }
    hide()
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }
  @objc private func copyLocation() {
    guard let url = item.url else { return }
    put(url.isFileURL ? url.path : url.absoluteString)
  }
  @objc private func copyName() { put(item.name) }
  private func put(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
    hide()
  }
}
