import AppKit
import Catalog

// Repositories are the immediate child folders of these roots. One directory
// listing at launch and on change; typing searches the in-memory list.
// Updated from settings (projectFolders, tempSuffix) on launch and reload.
var projectRoots = ["~/Projects"].map { ($0 as NSString).expandingTildeInPath }
var tempSuffix = "-temp"
let homeFolder = NSHomeDirectory()

func configureProjects(_ settings: Settings) {
  projectRoots = settings.projectRoots.map { ($0 as NSString).expandingTildeInPath }
  tempSuffix = settings.temporarySuffix
  agents = settings.agentWords.map(Agent.init)
  Snippets.all = settings.snippets ?? []
  Actions.screenshots = settings.screenshotsFolder.flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
  SpareAgent.shared.agent = agents.first(where: \.isClaude)
}

/// Children of the project roots, plus home folders named like "ai-temp".
func projects(in roots: [String] = projectRoots, suffix: String? = nil) -> [Command] {
  let suffix = suffix ?? tempSuffix
  let fm = FileManager.default
  var temp = [Command]()
  if !suffix.isEmpty, !roots.contains(homeFolder) {
    let names = (try? fm.contentsOfDirectory(atPath: homeFolder)) ?? []
    for name in names where name.hasSuffix(suffix) && !name.hasPrefix(".") {
      var dir: ObjCBool = false
      if fm.fileExists(atPath: homeFolder + "/" + name, isDirectory: &dir), dir.boolValue {
        temp.append(Command(name, homeFolder + "/" + name))
      }
    }
  }
  return temp + roots.flatMap { root -> [Command] in
    let url = URL(fileURLWithPath: root)
    let children =
      (try? fm.contentsOfDirectory(
        at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
        options: [.skipsHiddenFiles])) ?? []
    return children.compactMap { child in
      let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      guard values?.isDirectory == true, values?.isPackage != true else { return nil }
      return Command(child.lastPathComponent, root + "/" + child.lastPathComponent)
    }
  }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

func isProject(_ command: Command, roots: [String] = projectRoots) -> Bool {
  let path = (command.target as NSString).expandingTildeInPath
  let parent = (path as NSString).deletingLastPathComponent
  if roots.contains(parent) { return true }
  return !tempSuffix.isEmpty && parent == homeFolder && path.hasSuffix(tempSuffix)
}

final class ProjectWatch {
  private var watch: PathWatch?
  private let queue = DispatchQueue(label: "local.foray.projects", qos: .utility)
  private var targets: [String]
  private let changed: ([Command]) -> Void
  init(_ initial: [Command], changed: @escaping ([Command]) -> Void) {
    targets = initial.map(\.target)
    self.changed = changed
    watch = PathWatch(projectRoots + [homeFolder]) { [weak self] in self?.scan() }
  }
  private func scan() {
    queue.async { [weak self] in
      let entries = projects()
      DispatchQueue.main.async {
        guard let self, self.targets != entries.map(\.target) else { return }
        self.targets = entries.map(\.target)
        self.changed(entries)
      }
    }
  }
}

// Agent CLI aliases (Settings → Search → Agents). Each command is typed into a new Ghostty tab's login shell, so your
// shell aliases and profile apply.
struct Agent {
  let alias, label, resume, resumeLast: String
  let ask: String?
  let startCommand, resumeCommand: String
  init(_ w: AgentWord) {
    (alias, label, resume, resumeLast) = (w.word, w.name, w.resume, w.continueLast)
    ask = w.ask.flatMap { $0.isEmpty ? nil : $0 }
    (startCommand, resumeCommand) = (w.command ?? w.word, w.resumeCommand ?? w.resume)
  }
  var isClaude: Bool { alias.hasPrefix("cc") || label.localizedCaseInsensitiveContains("claude") }
  /// Row icon: the agent's desktop app, when installed.
  var app: String {
    isClaude ? "/Applications/Claude.app" : "/Applications/ChatGPT.app"
  }
}

// Updated from settings on launch and reload.
var agents = AgentWord.defaults.map(Agent.init)

enum AgentStart { case new, resume, continueLast }

extension Agent {
  func command(_ start: AgentStart) -> String {
    switch start {
    case .new: return startCommand
    case .resume: return resumeCommand
    case .continueLast: return resumeLast
    }
  }
}

let agentTargetPrefix = "foray-agent:"

/// "ccy term" → (Claude, resume: false, "term"); "ccyr " → resume. Requires the space.
func agentPrefix(_ text: String) -> (agent: Agent, resume: Bool, rest: String)? {
  guard Companions.ghostty, let space = text.firstIndex(of: " ") else { return nil }
  // Typed with the Korean layout still on: "ㅊ초 " is the keys c c y.
  let raw = String(text[..<space])
  let word = (Dubeolsik.keys(raw) ?? raw).lowercased()
  let rest = String(text[text.index(after: space)...]).trimmingCharacters(in: .whitespaces)
  for agent in agents {
    if word == agent.alias { return (agent, false, rest) }
    if word == agent.resume { return (agent, true, rest) }
  }
  return nil
}

/// BAND-AID (2026-12-25): macOS 27 fails to attach a tab when the tab bar has more tabs than fit, and the
/// whole window can go blank later. So a window with this many gets no more from here. ⌘T is not covered.
/// Remove once Ghostty or macOS has fixed it: windows with a full tab bar can go blank.
let ghosttyTabLimit = 10

/// New tab in the frontmost Ghostty window with room (new window if none), only that window raised.
/// Never in the parked ready agent's 100-point window: Ghostty calls that one "front" after it was made
/// while another app was in use. Says whether the tab joined the window: macOS 27 can fail there
/// ("addTabbedWindow failed: origin check", 2026-12-25), which leaves Ghostty's tabs in a broken state.
let ghosttyTabScript = """
    on run argv
      set theDir to item 1 of argv
      set theCmd to item 2 of argv
      tell application id "com.mitchellh.ghostty"
        set cfg to new surface configuration
        set initial working directory of cfg to theDir
        if theCmd is not "" then set initial input of cfg to theCmd & return
        set target to missing value
        repeat with w in windows
          if (name of w) does not contain "QuickHUD spare" and (count of tabs of w) < \(ghosttyTabLimit) then
            set target to contents of w
            exit repeat
          end if
        end repeat
        set outcome to "window"
        if target is missing value then
          set w to new window with configuration cfg
          set t to selected tab of w
        else
          set tabsBefore to count of tabs of target
          set t to new tab in target with configuration cfg
          set outcome to "tab " & tabsBefore & " " & (count of tabs of target)
        end if
        focus (focused terminal of t)
        return outcome
      end tell
    end run
    """

/// False when the script says the new tab is not in the window it was meant for.
func ghosttyTabJoined(_ outcome: String) -> Bool {
  let words = outcome.split(separator: " ")
  guard words.first == "tab", words.count == 3, let before = Int(words[1]), let after = Int(words[2]) else { return true }
  return after > before
}

func openGhostty(in directory: String, typing command: String?) {
  guard Companions.ghostty else {
    // Agents need Ghostty; a plain terminal doesn't
    guard command == nil, let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    else { return NSSound.beep() }
    NSWorkspace.shared.open([URL(fileURLWithPath: directory)], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    return
  }
  DispatchQueue.global(qos: .userInitiated).async {
    guard let outcome = osascript(ghosttyTabScript, [directory, command ?? ""]) else { return NSLog("Ghostty launch failed") }
    if !ghosttyTabJoined(outcome) { NSLog("Ghostty tab did not join its window (%@)", outcome) }
  }
}
/// "term ccy" → (Claude, resume: false, "term"): the alias as the last word.
func agentSuffix(_ text: String) -> (agent: Agent, resume: Bool, rest: String)? {
  let trimmed = text.trimmingCharacters(in: .whitespaces)
  guard Companions.ghostty, let space = trimmed.lastIndex(of: " ") else { return nil }
  let rest = String(trimmed[..<space]).trimmingCharacters(in: .whitespaces)
  let raw = String(trimmed[trimmed.index(after: space)...])
  let word = (Dubeolsik.keys(raw) ?? raw).lowercased()
  guard !rest.isEmpty else { return nil }
  for agent in agents {
    if word == agent.alias { return (agent, false, rest) }
    if word == agent.resume { return (agent, true, rest) }
  }
  return nil
}

/// Prefix ("ccy term") or suffix ("term ccy") form.
func agentIntent(_ text: String) -> (agent: Agent, resume: Bool, rest: String)? {
  agentPrefix(text) ?? agentSuffix(text)
}
