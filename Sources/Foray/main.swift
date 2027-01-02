import AppKit
import ServiceManagement
import Catalog

struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

final class Reopen: NSObject, NSApplicationDelegate {
  private let show: () -> Void
  init(_ show: @escaping () -> Void) { self.show = show }
  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
    show()
    return false
  }
}

let args = CommandLine.arguments
if ["--check-theme", "--shot", "--shot-live", "--bench-keys"].contains(args.dropFirst().first) { Home.stepOutside() }
let history = UserDefaults.standard
let historyKey = "selectionCounts"
do {
  if Home.bundle.bundleURL.pathExtension == "app" { try Home.prepare() }
  Companions.refresh()
  var config = try Configuration()
  let path = config.path
  let keys = config.keys
  // The app itself starts without the Korean names, which take 0.1 s to read; its watcher brings them at once.
  var installed = apps(korean: args.count > 1)
  let panes = settingsPanes()
  configureProjects(config.settings)
  SpotifyRows.use(config.settings)
  Actions.shared.disabled = Set((config.settings.disabledFeatures ?? []).compactMap(Feature.init))
  LidAwake.shared.minBattery = config.settings.lidAwakeMinBattery ?? 20
  SpareAgent.shared.poolSize = max(0, min(4, config.settings.warmAgentCount ?? 1))
  var projectItems = projects()
  let ranking = Ranking(url: Ranking.defaultURL)
  func catalogFor(_ c: Configuration) -> Catalog {
    let excluded = Set((c.settings.excludedApps ?? []).map { $0.lowercased() })
    // A configured command for an app (alias, shortcut) replaces its plain app row.
    let configured = Set(c.settings.commands.map { ($0.target as NSString).expandingTildeInPath })
    let visible = installed.filter {
      !excluded.contains($0.name.lowercased()) && !configured.contains($0.target)
    }
    let settingsRow = Command("Foray Settings", settingsTarget, aliases: ["qhsettings"] + Korean.foray)
    var catalog = Catalog(
      c.settings.commands + [settingsRow] + Snippets.rows + visible
        + Actions.shared.rows.filter { !configured.contains($0.target) } + [Updates.row, FirstRun.row]
        + (Actions.shared.on(.timers) ? Timers.shared.rows : []) + panes
        + projectItems.filter { !configured.contains($0.target) } + WindowIndex.shared.all,
      matchLayouts: c.settings.korean != false)
    if c.settings.adaptive != false { catalog.setBoosts(ranking.boosts()) }
    return catalog
  }
  if let old = history.dictionary(forKey: historyKey) as? [String: Int] {
    ranking.migrate(
      counts: old, targets: catalogFor(config).items.map { ($0.name, $0.target) })
  }
  let catalog = catalogFor(config)
  switch args.dropFirst().first {
  case "--reset-ranking":
    history.removeObject(forKey: historyKey)
    ranking.reset()
    print("Ranking cleared. Restart Foray to drop in-memory scores.")
  case "--tabs":
    // Read the named sources (bundle ids) and time each bulk read and the catalog rebuild.
    for bundle in args.dropFirst(2) {
      var times = [Double]()
      for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        WindowIndex.shared.refresh(bundle, wait: true)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
      }
      let rows = WindowIndex.shared.bySource[bundle] ?? []
      print(bundle, rows.count, "rows, ms per read:", times.map { String(format: "%.1f", $0) })
      for row in rows.prefix(3) { print("  ", row.name) }
    }
    let start = DispatchTime.now().uptimeNanoseconds
    let rebuilt = catalogFor(config)
    print(
      rebuilt.items.count, "entries, rebuild ms:",
      String(format: "%.2f", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6))
  case "--switch":
    // --switch <bundle> <name>: read, then switch to the first row with that name.
    let bundle = args.count > 2 ? args[2] : ""
    WindowIndex.shared.refresh(bundle, wait: true)
    let name = args.dropFirst(3).joined(separator: " ")
    guard let row = WindowIndex.shared.bySource[bundle]?.first(where: { $0.name == name }) else {
      print("no row named", name)
      exit(1)
    }
    let start = DispatchTime.now().uptimeNanoseconds
    let ok = WindowIndex.shared.activateNow(row.target)
    print(ok ? "switched" : "failed", String(format: "%.1f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6))
  case "--processes":
    // Print the five busiest processes and time one refresh (two samples).
    let start = Date()
    Processes.shared.changed = {}
    Processes.shared.refresh()
    while Date().timeIntervalSince(start) < 1.5 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    for row in Processes.shared.rows.prefix(5) { print(row.name, "—", Processes.shared.detail(row.target) ?? "") }
    print(Processes.shared.rows.count, "processes")
    if let pid = args.dropFirst(2).first, let row = Processes.shared.rows.first(where: { $0.target.hasSuffix(":" + pid) }) {
      Processes.shared.kill(row.target, force: false)
      usleep(300_000)
      print("killed", pid, Darwin.kill(Int32(pid)!, 0) != 0 ? "gone" : "still running")
    }
  case "--spare-test":
    // Create a spare, report where it parked, claim it, report focus, then close it.
    guard let id = SpareAgent.shared.createForTesting() else { print("no Ghostty"); exit(1) }
    RunLoop.main.run(until: Date().addingTimeInterval(4))
    print("parked:", SpareAgent.shared.parkedFrameForTesting as Any)
    let start = DispatchTime.now().uptimeNanoseconds
    let ok = SpareAgent.shared.claim(alias: "ccy", directory: NSHomeDirectory() + "/ai-temp")
    print("claimed:", ok, String(format: "%.0f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6))
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    var e: NSDictionary?
    let front = NSAppleScript(source: "tell application id \"com.mitchellh.ghostty\" to return {id of focused terminal of selected tab of front window, name of selected tab of front window}")?.executeAndReturnError(&e)
    print("front terminal is spare:", front?.atIndex(1)?.stringValue == id, "| tab name:", front?.atIndex(2)?.stringValue ?? "")
    // Quit the agent first (as confirming Ghostty's "process running" prompt would), then close.
    if let shell = NSAppleScript(source: "tell application id \"com.mitchellh.ghostty\" to return pid of (first terminal whose id is \"\(id)\")")?.executeAndReturnError(&e).int32Value {
      let kill = Process()
      kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
      kill.arguments = ["-TERM", "-P", String(shell)]
      try? kill.run()
      kill.waitUntilExit()
      RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    }
    let closedAt = Date()
    _ = NSAppleScript(source: "tell application id \"com.mitchellh.ghostty\" to close (first terminal whose id is \"\(id)\")")?.executeAndReturnError(&e)
    var refilled: String?
    while Date().timeIntervalSince(closedAt) < 4, refilled == nil {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      refilled = SpareAgent.shared.newestTerminalForTesting
    }
    print("refill after close:", refilled == nil ? "none in 4 s" : String(format: "%.2f s", Date().timeIntervalSince(closedAt)))
    RunLoop.main.run(until: Date().addingTimeInterval(2.5))
    if let refilled {
      _ = NSAppleScript(source: "tell application id \"com.mitchellh.ghostty\" to close (first terminal whose id is \"\(refilled)\")")?.executeAndReturnError(&e)
    }
  case "--night-shift-test":
    // Toggle twice and report the state each time.
    let a = NightShift.enabled()
    NightShift.toggle()
    usleep(300_000)
    let b = NightShift.enabled()
    NightShift.toggle()
    usleep(300_000)
    print("night shift:", a as Any, "→", b as Any, "→", NightShift.enabled() as Any)
  case "--ask":
    // One request to the running Foray, as other programs make them: --ask '{"do":"state"}'
    guard let request = args.dropFirst(2).first else { throw Failure("--ask '{\"do\":\"state\"}'") }
    guard let answer = ControlSocket.ask(Data(request.utf8)) else { throw Failure("No running Foray answers. Open it first.") }
    print(String(decoding: answer, as: UTF8.self), terminator: "")
  case "--controls":
    // What sound, light and the rest are set to. "--controls volumeup" does one; "--controls test" moves each a little and back.
    let display = Controls.display(CGMainDisplayID())
    if let id = args.dropFirst(2).first, id != "test" {
      guard Controls.owns(id) else { throw Failure("--controls " + Controls.commands.map(\.id).joined(separator: ", ")) }
      print(id + ": " + (try Controls.change(id, display)))
    } else if args.count > 2 { ControlsCheck.run(display) }
    for (id, level) in Controls.read(display).levels.sorted(by: { $0.key < $1.key }) where !id.contains(":") { print(id, level) }
  case "--check":
    Theme.reload()
    if let id = config.settings.theme, Theme.named(id) == nil { print("Advice: there is no theme \"\(id)\", so Foray uses Classic. Themes: " + Theme.all.map(\.id).joined(separator: ", ")) }
    for id in (config.settings.hotkeys ?? [:]).keys.sorted() {
      let t = Hotkeys.target(id), known = Hotkeys.commands.contains { $0.target == t } || Controls.owns(id) || settingsPanes().contains { $0.target == t } || FileManager.default.fileExists(atPath: (t as NSString).expandingTildeInPath)
      if !known { print("Advice: the hotkey for \"\(id)\" opens nothing here. Command ids: " + Hotkeys.commands.map { Hotkeys.id($0.target) }.joined(separator: " ")) }
    }
    print("OK: \(catalog.items.count) entries, \(keys.count) shortcuts, \(path)")
  case "--login":
    // The same switch as in Settings, for an agent setting Foray up.
    if let want = args.dropFirst(2).first {
      guard ["on", "off"].contains(want), Bundle.main.bundlePath.hasSuffix(".app") else { throw Failure("--login on or --login off, from the app in Applications") }
      if want == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
    switch SMAppService.mainApp.status {
    case .enabled: print("Foray opens at login")
    case .requiresApproval: print("Allow Foray in System Settings, General, Login Items")
    default: print("Foray does not open at login")
    }
  case "--new-theme":
    guard let id = args.dropFirst(2).first else { throw Failure("--new-theme <id>, such as --new-theme rainy-day") }
    print("Made \(try ThemeCheck.create(id).path)\nEdit its files, then run --check-theme \(id)")
  case "--check-theme":
    // In words, and as pictures an agent can look at. Shows no window.
    guard let id = args.dropFirst(2).first else { throw Failure("--check-theme <id> [folder for pictures]") }
    guard let folder = Theme.folders().first(where: { $0.lastPathComponent == id }) else { throw Failure("No theme folder called \(id) in \(Theme.folder.path)") }
    let (theme, said) = ThemeCheck.run(folder)
    said.forEach { print($0) }
    guard let theme else { exit(1) }
    if args.count > 3 {
      let pictures = URL(fileURLWithPath: (args[3] as NSString).expandingTildeInPath, isDirectory: true)
      Theme.reload()
      try Shots.take(theme, to: pictures, config)
      print("Pictures: \(pictures.path)")
    }
    print("OK: \(theme.name). Type \"theme\" in Foray to try it.")
  case "--shot":
    // Pictures of a theme without showing a window: --shot <theme> <folder>. AGENTS.md says how to use them.
    Theme.reload()
    guard args.count > 3, let theme = Theme.named(args[2]) else { throw Failure("--shot <theme> <folder>") }
    try Shots.take(theme, to: URL(fileURLWithPath: args[3], isDirectory: true), config)
  case "--shot-live":
    // The launcher's real glass, on screen for a few seconds: --shot-live <theme> <folder>
    Theme.reload()
    guard args.count > 3, let theme = Theme.named(args[2]) else { throw Failure("--shot-live <theme> <folder>") }
    NSApplication.shared.setActivationPolicy(.accessory)
    Theme.choose(theme.id)
    let live = Palette(catalog, [])
    live.reload(catalog, config.settings)
    try live.livePictures(to: URL(fileURLWithPath: args[3], isDirectory: true))
  case "--bench-keys":
    Theme.reload()
    guard args.count > 2, let theme = Theme.named(args[2]) else { throw Failure("--bench-keys <theme> [folder]") }
    NSApplication.shared.setActivationPolicy(.accessory)
    Theme.choose(theme.id)
    let timed = Palette(catalog, config.settings.folders)
    timed.ranking = ranking
    timed.reload(catalog, config.settings)
    try timed.benchKeys(args.count > 3 && !args[3].isEmpty ? URL(fileURLWithPath: args[3], isDirectory: true) : nil)
  case "--search":
    print(
      {
        let text = args.dropFirst(2).joined(separator: " ")
        let learned = config.settings.adaptive == false ? [:] : ranking.learned(text)
        if Actions.shared.on(.emoji), let query = Emoji.query(in: text) { return Emoji.search(query, layouts: config.settings.korean != false).prefix(8).map(\.name).joined(separator: "\n") }
        let typed = (Timers.shared.typedRow(text).map { [$0] } ?? []) + (Calculator.row(text).map { [$0] } ?? []) + Actions.shared.typedRows(text) + (Phrases.row(text).map { [$0] } ?? [])
        return (typed + catalog.search(text, learned: learned)).map(\.name).joined(separator: "\n")
      }())
  case "--files":
    // What the file names find, best first: --files binance rate. Uses the running app's list and doesn't change it.
    guard let found = Files.shared.look(args.dropFirst(2).joined(separator: " ")) else { throw Failure("There is no list yet. Turn on Find any file by name, in Settings, Files.") }
    print(found)
  case "--bench", "--bench-ui":
    let ui = args.contains("--bench-ui")
    for index in [
      catalog,
      Catalog(
        catalog.items + (0..<5000).map { Command("Project link \($0)", "https://example.org") }),
    ] {
      let queries =
        ui
        ? ["c", "project", "monitor activity", "chat gpt", "sl", "gohstty", "downloads", "xyz", "한"]
        : ["c", "sl", "gh", "term", "ghost", "prs", "project", "xyz", "한"]
      var samples = [UInt64]()
      var hits = 0
      for i in 0..<5100 {
        let q = queries[i % queries.count]
        let t = DispatchTime.now().uptimeNanoseconds
        hits += index.search(q, limit: ui ? 128 : 8).count
        if i >= 100 { samples.append(DispatchTime.now().uptimeNanoseconds - t) }
      }
      samples.sort()
      print(
        index.items.count, "entries, search µs p50/p95/p99",
        [2500, 4750, 4950].map { Double(samples[$0]) / 1000 }, "hits", hits)
    }
    func memory() -> Double {
      var info = rusage_info_v2()
      _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0) } }
      return Double(info.ri_phys_footprint) / 1_048_576
    }
    let words = ["f", "fire", "heart", "red heart", "불", "축하해", "rokcet", "qxzvqxzv", "gkxm", ""]
    let before = memory(), start = DispatchTime.now().uptimeNanoseconds
    _ = Emoji.search("fire")
    let first = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    var samples = (0..<1000).map { i in
      let t = DispatchTime.now().uptimeNanoseconds
      _ = Emoji.search(words[i % words.count])
      return DispatchTime.now().uptimeNanoseconds - t
    }
    samples.sort()
    print("emoji, first ms", first, "then µs p50/p95/p99", [500, 950, 990].map { Double(samples[$0]) / 1000 }, "MB", memory() - before)
  case nil, "--probe", "--probe-ime":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let ime = args.contains("--probe-ime")
    let fixture = [Command("Other", ""), Command("Slack", ""), Command("한글", "")]
    Theme.reload()
    Theme.choose(config.settings.theme)
    Theme.watchFolders()
    let ui = Palette(
      ime ? Catalog(fixture) : catalog, config.settings.folders,
      glossy: config.settings.glossy ?? false)
    let probe = args.contains("--probe")
    let registry = try Keys([]) { index in
      if index == 0 {
        if !FirstRun.pressed() { ui.toggle() }
      } else if !WindowCycle.cycle(config.bound[index - 1]) {
        ui.open(config.bound[index - 1], here: false)
      }
    }
    if !probe && !ime {
      // One shortcut that another app holds must not keep Foray from starting
      try registry.replace(keys, refused: { name in
        fputs("Foray: shortcut unavailable: \(name)\n", stderr)
        if name == config.settings.toggle { FirstRun.refused = true }
      })
    }
    let remoteKeys = probe || ime ? nil : RemoteScreenKeys(registry)
    var watcher: PathWatch?
    var appWatcher: ApplicationWatch?
    var socket: ControlSocket?
    var projectWatcher: ProjectWatch?
    if !ime { ui.reload(catalog, config.settings) }
    if !probe && !ime {
      var preferences: SettingsWindow?
      ui.keepTheme = { [weak ui] id in
        do {
          var draft = SettingsDraft(config)
          draft.theme = id
          let next = try draft.proposal(from: config)
          try next.save(over: config)
          config = next
          Theme.choose(id)
          ui?.reload(catalogFor(config), config.settings)
          preferences?.model.external(next, inside: true)
        } catch { fputs("Foray: theme not saved: \(error)\n", stderr) }
      }
      FirstRun.host = FirstRun.Host(
        catalog: { catalogFor(config) }, shortcut: { config.settings.toggle },
        use: { keys in
          var draft = SettingsDraft(config)
          draft.toggle = keys
          let next = try draft.proposal(from: config)
          try registry.replace(next.keys) { try next.save(over: config) }
          config = next
          preferences?.model.external(next, inside: true)
        },
        openLauncher: { [weak ui] in if ui?.isVisible == false { ui?.toggle() } })
      Updates.shared.launcherOpen = { [weak ui] in ui?.isVisible == true }
      Updates.shared.unsaved = { preferences?.model.dirty == true }
      ui.showSettings = { [weak ui] in
        if let preferences {
          preferences.show()
          return
        }
        let model = PreferencesModel(
          config,
          apply: { base, next in
            try registry.replace(next.keys) { try next.save(over: base) }
            Theme.choose(next.settings.theme)
            config = next
            configureProjects(next.settings)
            SpotifyRows.use(next.settings)
            Actions.shared.disabled = Set((next.settings.disabledFeatures ?? []).compactMap(Feature.init))
          Files.shared.use(next.settings.findFiles == true)
          LidAwake.shared.minBattery = next.settings.lidAwakeMinBattery ?? 20
          SpareAgent.shared.poolSize = max(0, min(4, next.settings.warmAgentCount ?? 1))
            LidAwake.shared.minBattery = next.settings.lidAwakeMinBattery ?? 20
            SpareAgent.shared.poolSize = max(0, min(4, next.settings.warmAgentCount ?? 1))
            projectItems = projects()
            ui?.replaceProjects(projectItems)
            ui?.ranking = next.settings.adaptive == false ? nil : ranking
            ui?.reload(catalogFor(next), next.settings)
          },
          clearHistory: {
            ranking.reset()
            history.removeObject(forKey: historyKey)
            ui?.reload(catalogFor(config), config.settings)
          },
          performance: {
            let index = catalogFor(config)
            let words = ["c", "sl", "gh", "project", "monitor activity", "님", "gohstty", "xyz"]
            var samples = [UInt64]()
            for i in 0..<1000 {
              let start = DispatchTime.now().uptimeNanoseconds
              _ = index.search(words[i % words.count], limit: 128)
              samples.append(DispatchTime.now().uptimeNanoseconds - start)
            }
            samples.sort()
            return String(
              format: "%d entries   ·   Median %.2f µs   ·   p95 %.2f µs", index.items.count,
              Double(samples[500]) / 1000, Double(samples[950]) / 1000)
          })
        let controller = SettingsWindow(model)
        controller.closed = { preferences = nil }
        preferences = controller
        controller.show()
      }
      SettingsWindow.open = { [weak ui] setting in
        ui?.showSettings?()
        preferences?.model.jump(to: Hit(id: setting.id, page: setting.pane, title: setting.title))
      }
      ui.ranking = config.settings.adaptive == false ? nil : ranking
      ui.replaceProjects(projectItems)
      if !probe && !ime {
        WindowIndex.shared.changed = { ui.replaceApps(catalogFor(config)) }
        Actions.shared.changed = { ui.replaceApps(catalogFor(config)) }
        let news = Updates.shared.changed
        Updates.shared.changed = {  // the row names the version that waits
          news()
          ui.replaceApps(catalogFor(config))
        }
        Files.shared.stateChanged = { ui.filesChanged() }
        Files.shared.use(config.settings.findFiles == true)
        ui.turnOnFiles = {
          do {
            var draft = SettingsDraft(config)
            draft.findFiles = true
            let next = try draft.proposal(from: config)
            try next.save(over: config)
            config = next
            Files.shared.use(true)
            preferences?.model.external(next, inside: true)
          } catch { Record.note("files: not turned on: \(error)") }
        }
        LidAwake.shared.recover()
        Actions.shared.restoreKeepDisplayOn()
        Meetings.shared.changed = { ui.replaceApps(catalogFor(config)) }
        Controls.shared.changed = { ui.replaceApps(catalogFor(config)) }
        Controls.shared.levelsChanged = { ui.levelsChanged() }
        NotificationCenter.default.addObserver(
          forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in if LidAwake.shared.isOn, !LidAwake.shared.handedOver { LidAwake.shared.stop() } }
        LidAwake.shared.changed = { ui.replaceApps(catalogFor(config)) }
        Processes.shared.changed = { ui.refreshProcesses() }
        Addons.all.forEach { $0.changed = { ui.refreshAddons() } }
        Timers.shared.changed = { ui.replaceApps(catalogFor(config)) }
        Currency.ratesChanged = { ui.requery() }
        Timers.shared.restore()
        if Home.bundle.bundlePath.hasSuffix(".app") {
          let requests = ControlRequests(host: .foray)
          socket = ControlSocket { requests.answer($0, $1) }
          socket?.start()
        }
        WindowIndex.shared.start()
        SpareAgent.shared.start()
        FolderWindows.watch()
      }
      projectWatcher = ProjectWatch(projectItems) { next in
        projectItems = next
        ui.replaceProjects(next)
        ui.replaceApps(catalogFor(config))
      }
      appWatcher = ApplicationWatch(installed) { next in
        installed = next
        Companions.refresh()
        ui.replaceApps(catalogFor(config))
      }
      watcher = PathWatch([".", "commands.json", "local.json"]) {
        do {
          let next = try Configuration()
          guard next.data != config.data || next.path != config.path else {
            if ui.settingsRejected { ui.settingsRejected = false }
            preferences?.model.external(next)
            return
          }
          try registry.replace(next.keys)
          config = next
          Theme.choose(next.settings.theme)
          configureProjects(next.settings)
          SpotifyRows.use(next.settings)
          Actions.shared.disabled = Set((next.settings.disabledFeatures ?? []).compactMap(Feature.init))
          Files.shared.use(next.settings.findFiles == true)
          projectItems = projects()
          ui.replaceProjects(projectItems)
          preferences?.model.external(next)
          ui.reload(catalogFor(config), config.settings)
          fputs("Foray settings reloaded\n", stderr)
        } catch {
          preferences?.model.refused(error)
          ui.settingsRejected = true
          fputs("Foray rejected settings. Keeping previous bindings.\n", stderr)
        }
      }
    }
    _ = NotificationCenter.default.addObserver(
      forName: NSApplication.didFinishLaunchingNotification, object: app, queue: .main
    ) { _ in
      let untouched = config.path == "local.json" && (try? Data(contentsOf: URL(fileURLWithPath: "commands.json"))).map(Home.fresh) == config.data
      if probe || ime {
        ui.toggle()
      } else if FirstRun.due(history, untouched: untouched, used: !ranking.isEmpty) {
        FirstRun.show()
      } else if !Updates.shared.quietStart() {
        ui.toggle()
      }
      if probe { ui.probe() }
      if ime {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
          let ok = ui.probeComposition()
          print("Field editor composition, Escape, reopen and placement", ok ? "PASS" : "FAIL")
          exit(ok ? 0 : 1)
        }
      }
    }
    // Opening the app again, for someone who forgot the hotkey
    let reopen = Reopen { if !ui.isVisible { ui.toggle() } }
    if !probe && !ime { app.delegate = reopen }
    withExtendedLifetime((registry, watcher, appWatcher, remoteKeys, reopen)) { app.run() }
  default:
    throw Failure(
      "Use --check, --search <words>, --login on, --new-theme <id>, --check-theme <id> [folder], --bench, --bench-ui, --probe, --probe-ime, --reset-ranking or no arguments"
    )
  }
} catch {
  fputs("Foray: \(error)\n", stderr)
  exit(1)
}
