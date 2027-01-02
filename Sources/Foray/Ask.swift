import AppKit
import Catalog

let askTargetPrefix = "foray-ask:"

/// "ask why is the sky blue": the question goes to a coding agent in a new Ghostty tab, and you stay where you are.
/// The word is the agent's `ask` in the settings.
enum Ask {
  static func query(_ text: String) -> (agent: Agent, question: String)? {
    guard Companions.ghostty, let space = text.firstIndex(of: " ") else { return nil }
    for agent in agents { if let word = agent.ask, Korean.typed(text[..<space], [word.lowercased()]) { return (agent, text[space...].trimmingCharacters(in: .whitespaces)) } }
    return nil
  }
  static func rows(_ asked: (agent: Agent, question: String)) -> [Command] {
    asked.question.isEmpty ? [] : [Command("Ask \(asked.agent.label): “\(asked.question)”", askTargetPrefix + asked.agent.alias + ":" + asked.question)]
  }
  /// Where questions are asked: ~/ai-temp, else your first temporary folder, else your home folder.
  static var folder: String {
    let usual = homeFolder + "/ai-temp"
    if FileManager.default.fileExists(atPath: usual) { return usual }
    return projects(in: []).first?.target ?? homeFolder
  }

  /// The question as one word for fish, zsh and bash alike. Typed into a terminal, so nothing in it may act as a key.
  static func quoted(_ text: String) -> String {
    let plain = String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
    let safe = plain.hasPrefix("-") ? " " + plain : plain  // not an option
    return "'" + safe.replacingOccurrences(of: "\\", with: "\u{1}").replacingOccurrences(of: "'", with: "'\"'\"'").replacingOccurrences(of: "\u{1}", with: "'\"\\\\\"'") + "'"
  }
  /// A terminal takes at most 1024 bytes before its shell is ready, so a long question comes from a file.
  static func command(_ agent: Agent, _ question: String, folder: URL = FileManager.default.temporaryDirectory) -> String? {
    let line = agent.startCommand + " " + quoted(question)
    guard line.utf8.count > 900 else { return line }
    let file = folder.appendingPathComponent("foray-question-\(UUID().uuidString.prefix(8))")
    guard FileManager.default.createFile(atPath: file.path, contents: Data(question.utf8), attributes: [.posixPermissions: 0o600]) else { return nil }
    DispatchQueue.main.asyncAfter(deadline: .now() + 120) { try? FileManager.default.removeItem(at: file) }
    return agent.startCommand + " \"$(cat " + quoted(file.path) + ")\""
  }

  /// In the background: the tab you had stays selected, and the app you were in stays in front.
  static func run(_ target: String, go: Bool) {
    let parts = target.dropFirst(askTargetPrefix.count).split(separator: ":", maxSplits: 1).map(String.init)
    guard parts.count == 2, let agent = agents.first(where: { $0.alias == parts[0] }), let line = command(agent, parts[1]) else {
      Record.note("ask: no such agent, or the question could not be written")
      return NSSound.beep()
    }
    let folder = folder
    if go { return openGhostty(in: folder, typing: line) }
    let before = NSWorkspace.shared.frontmostApplication, ghostty = "com.mitchellh.ghostty"
    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = osascript(script, [folder, line])
      DispatchQueue.main.async {
        Record.note("ask \(agent.alias): " + (outcome ?? "Ghostty didn't answer"))
        guard outcome != nil else { return NSSound.beep() }
        if let before, before.bundleIdentifier != ghostty, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ghostty { before.activate() }
      }
    }
  }
  private static let script = """
    on run argv
      tell application id "com.mitchellh.ghostty"
        set cfg to new surface configuration
        set initial working directory of cfg to item 1 of argv
        set initial input of cfg to (item 2 of argv) & return
        set target to missing value
        repeat with w in windows
          if (name of w) does not contain "QuickHUD spare" and (count of tabs of w) < \(ghosttyTabLimit) then
            set target to contents of w
            exit repeat
          end if
        end repeat
        if target is missing value then
          new window with configuration cfg
          return "new window"
        end if
        set was to selected tab of target
        new tab in target with configuration cfg
        select tab was
        return "background tab"
      end tell
    end run
    """
}
