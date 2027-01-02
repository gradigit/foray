import Catalog
import ServiceManagement
import SwiftUI

struct PreferencesView: View {
  @ObservedObject var model: PreferencesModel
  var body: some View {
    Toned { SettingsBody() }.environmentObject(model).frame(minWidth: 820, minHeight: 492)
  }
}

private struct SettingsBody: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  @State private var command: CommandEdit?
  @State private var agent: AgentEdit?
  @State private var snippet: SnippetEdit?

  var body: some View {
    HStack(spacing: 0) {
      Sidebar().frame(width: 206).background { Color(tones.side).opacity(tones.glow ? 0.72 : 1).ignoresSafeArea() }
      Color(tones.hair).frame(width: 1).ignoresSafeArea()
      VStack(alignment: .leading, spacing: 0) {
        Text(model.pane.rawValue).font(Font((Theme.named(tones.theme) ?? .classic).heading(25, .semibold) as CTFont))
          .padding(.horizontal, 28).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
        Banners()
        ScrollViewReader { page in
          Form { content }.backgroundStyle(Color(tones.box)).formStyle(.grouped).scrollContentBackground(.hidden).id(model.pane)
            .onChange(of: model.spot) { if let spot = model.spot { reveal(spot, page) } }
        }
        Color(tones.hair).frame(height: 1)
        footer
      }.padding(.top, 4)
    }
    .background { Ground() }
    .sheet(item: $command) { item in Toned { CommandEditor(item: item, submit: model.keep) }.environmentObject(model) }
    .sheet(item: $snippet) { item in Toned { SnippetEditor(item: item, submit: model.keep) }.environmentObject(model) }
    .sheet(item: $agent) { item in Toned { AgentEditor(item: item, submit: model.keep) }.environmentObject(model) }
  }
  private func reveal(_ spot: String, _ page: ScrollViewProxy) {
    // The page may only just have been swapped in
    DispatchQueue.main.async { page.scrollTo(spot, anchor: .center) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if model.spot == spot { model.spot = nil } }
  }
  private var footer: some View {
    HStack {
      Text(model.notice).font(.callout).quiet().lineLimit(1).truncationMode(.middle)
      Spacer()
      Button { model.undo() } label: {
        HStack(spacing: 8) {
          Text("Undo")
          Text("⌘Z").quiet()
        }
      }.buttonStyle(SmallButton()).disabled(model.history.isEmpty)
        .help(model.history.last.map { "Undo: " + $0.what } ?? "Nothing to undo").accessibilityLabel("Undo")
        .accessibilityHint(model.history.last?.what ?? "Nothing to undo")
    }.padding(.horizontal, 28).padding(.vertical, 10)
  }

  @ViewBuilder private var content: some View {
    switch model.pane {
    case .general: general
    case .appearance: AppearancePage()
    case .search: SearchPage()
    case .links: LinksPage(editing: $command)
    case .hotkeys: HotkeysPage()
    case .snippets: SnippetsPage(editing: $snippet)
    case .web: web
    case .projects: projects
    case .files: FilesPage()
    case .spotify: SpotifyPage()
    case .permissions: PermissionsPage().buttonStyle(SmallButton())
    case .file: FilePage()
    }
  }

  @ViewBuilder private var general: some View {
    Section {
      ShortcutRow(row: PreferencesModel.toggleRow, title: Setting.toggle.title, clearable: false)
      Row(.login) {
        Toggle(
          Setting.login.title,
          isOn: Binding(get: { model.login == .enabled || model.login == .requiresApproval }, set: model.loginChanged)
        ).labelsHidden().toggleStyle(.switch)
      }
      if model.login == .requiresApproval {
        Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(SmallButton())
      }
    }
    // Changes are written as they are made, so an update never has any to lose
    UpdateSection(dirty: false).buttonStyle(SmallButton()).id(Setting.updates.id)
    Section("Getting around") {
      LabeledContent("Open settings from the launcher") { Caps(keys: ["⌘", ","]) }.spot(Setting.around.id)
      LabeledContent("Choose a visible result") {
        HStack {
          Caps(keys: ["⌘", "1"])
          Text("to")
          Caps(keys: ["⌘", String(model.draft.rows)])
        }
      }
      LabeledContent("Find files") { Caps(keys: ["/"]) }
      LabeledContent("Find Markdown and HTML") { Caps(keys: ["?"]) }
      Row(.welcome) { Button("Show") { FirstRun.show() }.buttonStyle(SmallButton()) }
    }
  }

  @ViewBuilder private var web: some View {
    Section {
      Entry(.prefix, \.searchPrefix, prompt: "g", width: 80)
      Entry(.searchURL, \.searchURL, width: 330)
      Entry(.altURL, \.altSearchURL, width: 330)
      Row(.fallback) { Switch(.fallback, \.webFallback) }
    } header: {
      Text("Searching")
    } footer: {
      Note("A typed address such as youtube.com opens in your default browser with ↩.")
    }
    Section("Browsers") {
      Entry(.commandBrowser, \.commandBrowser, width: 230)
      Entry(.optionBrowser, \.optionBrowser, width: 230)
    }
  }

  @ViewBuilder private var projects: some View {
    Section {
      Entry(.projectFolders, \.projectFolders, prompt: "~/Projects")
      Entry(.suffix, \.tempSuffix, prompt: "-temp", width: 110)
    } header: {
      Text("Projects")
    } footer: {
      Note("↩ opens a project in Finder, ⌘↩ in a terminal, ⌥↩ with an agent.")
    }
    Section {
      ForEach(model.draft.agents) { item in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(item.word.name)
            Text("\(item.word.word)  ·  resume \(item.word.resume)  ·  continue \(item.word.continueLast)" + (item.word.ask.map { "  ·  ask \($0)" } ?? "")).font(.callout).quiet()
          }.lineLimit(1).accessibilityElement(children: .combine)
          Spacer()
          Button("Edit…") { agent = item }.accessibilityLabel("Edit \(item.word.name)")
          Button("Remove") { model.remove(item) }.accessibilityLabel("Remove \(item.word.name)")
        }.buttonStyle(SmallButton()).spot(item.row)
      }
      Refusal(row: Setting.agents.id)
      Button("Add Agent…", systemImage: "plus") { agent = AgentEdit() }.buttonStyle(SmallButton()).spot(Setting.agents.id)
    } header: {
      Text("Agents")
    } footer: {
      Note("Type a word with a project, such as “claude foray”, to start that agent there in a new Ghostty tab. ⌘↩ continues the last session. Its ask word sends a question from anywhere, such as “ask why is the sky blue”, and leaves you where you are. Your shell runs the words, so its aliases work.")
    }
  }
}

private struct SearchPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @State private var score = ""
  @State private var reset = false
  var body: some View {
    Section("Matching") {
      Row(.adaptive) { Switch(.adaptive, \.adaptive) }
      Row(.korean) { Switch(.korean, \.korean) }
      Entry(.excluded, \.excluded, prompt: "Chess, Stocks", width: 260)
    }
    Section {
      ForEach(Feature.allCases, id: \.self) { feature in
        let setting = Setting.feature(feature)
        Row(setting) {
          Toggle(
            feature.title,
            isOn: Binding(
              get: { !model.draft.disabledFeatures.contains(feature.rawValue) },
              set: { on in
                model.change(setting.id, "\(feature.title): \(on ? "on" : "off")") {
                  if on { $0.disabledFeatures.remove(feature.rawValue) } else { $0.disabledFeatures.insert(feature.rawValue) }
                }
              })
          ).labelsHidden().toggleStyle(.switch)
        }
      }
    } header: {
      Text(Setting.features.title).spot(Setting.features.id)
    } footer: {
      Note("What is off disappears from search, and nothing runs for it.")
    }
    Section("Ranking") {
      Row(.measure) { Button("Measure") { score = model.performance() }.buttonStyle(SmallButton()) }
      if !score.isEmpty { Text(score).monospacedDigit().textSelection(.enabled) }
      Row(.reset) {
        Button("Forget…", role: .destructive) { reset = true }.buttonStyle(SmallButton())
          .alert("Forget everything Foray learned?", isPresented: $reset) {
            Button("Forget", role: .destructive) {
              model.clearHistory()
              model.say("Ranking starts over")
            }
            Button("Cancel", role: .cancel) {}
          } message: {
            Text("The order of results starts over. This can’t be undone.")
          }
      }
    }
  }
}

private struct FilesPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @State private var line = Files.shared.line
  var body: some View {
    Section {
      Row(.findFiles) { Switch(.findFiles, \.findFiles) }
    } footer: {
      Note(line).onReceive(NotificationCenter.default.publisher(for: Files.changed)) { _ in line = Files.shared.line }
    }
    Section {
      ForEach(model.draft.folders, id: \.self) { folder in
        HStack {
          Label(folder, systemImage: "folder").lineLimit(1).truncationMode(.middle)
          Spacer()
          Button("Remove") { model.change(Setting.folders.id, "Removed " + folder) { $0.folders.removeAll { $0 == folder } } }
            .buttonStyle(SmallButton()).accessibilityLabel("Remove \(folder)")
        }
      }
      Refusal(row: Setting.folders.id)
      Button("Add Folder…", systemImage: "folder.badge.plus") { add() }.buttonStyle(SmallButton()).spot(Setting.folders.id)
    } header: {
      Text(Setting.folders.title)
    } footer: {
      Note("What is directly inside them is shown when you type / or ? alone. Without finding any file by name, / and ? search only here.")
    }
    Section("What to show") {
      Entry(.extensions, \.extensions)
      Entry(.ignored, \.ignored, prompt: "AGENTS.md, CLAUDE.md")
      Entry(.screenshots, \.screenshots, prompt: (Actions.usualScreenshots as NSString).abbreviatingWithTildeInPath, width: 260)
    }
  }
  private func add() {
    let picker = NSOpenPanel()
    picker.canChooseDirectories = true
    picker.canChooseFiles = false
    guard picker.runModal() == .OK, let url = picker.url else { return }
    let folder = (url.path as NSString).abbreviatingWithTildeInPath
    model.change(Setting.folders.id, "Added " + folder) { if !$0.folders.contains(folder) { $0.folders.append(folder) } }
  }
}

private struct FilePage: View {
  @EnvironmentObject private var model: PreferencesModel
  @State private var copied = false
  var body: some View {
    Section {
      Row(.file) {
        HStack {
          Button("Edit…") { Self.edit() }.accessibilityLabel("Edit local.json in TextEdit")
          Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Configuration.activePath)]) }
        }.buttonStyle(SmallButton())
      }
      Text("~/Library/Application Support/Foray/Settings/local.json").font(.callout.monospaced()).quiet().textSelection(.enabled)
      Row(.guide) {
        Button("Open") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Home.repository)#readme")!) }.buttonStyle(SmallButton())
      }
    } footer: {
      Note("Changes made there show up here at once, and can be undone here. A file with a mistake changes nothing.")
    }
    Section {
      Row(.agent) {
        Button(copied ? "Copied" : "Copy Instructions") {
          Self.copy(Home.agentLine)
          copied = true
          model.say("Copied. Paste it to your agent and say what you want")
        }.buttonStyle(SmallButton())
      }
    } footer: {
      Note("Claude Code, Codex and others can add quicklinks, aliases and hotkeys for you.")
    }
  }
  static func edit() {
    guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { return }
    NSWorkspace.shared.open([URL(fileURLWithPath: Configuration.activePath)], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
  }
  static func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

/// The file was changed, or broken, by someone else. Above the page, never in front of it.
private struct Banners: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  var body: some View {
    VStack(spacing: 8) {
      if let why = model.broken {
        banner("exclamationmark.triangle.fill", tones.warn, "local.json has a mistake", why + "\nYour last working settings are still on.") {
          Button("Edit…") { FilePage.edit() }
          Button("Copy for Your Agent") {
            FilePage.copy("Foray can’t read \(Home.settings.appendingPathComponent("local.json").path): \(why) Fix it, then check it as AGENTS.md beside it says.")
            model.say("Copied. Paste it to your agent")
          }
        }
      }
      if let outside = model.outside {
        banner("arrow.triangle.2.circlepath", tones.control, "Changed outside Foray", Self.list(outside.changes)) {
          if model.canUndoOutside { Button("Undo") { model.undo() } }
          Button("OK") { model.dismissOutside() }
        }
      }
    }.padding(.horizontal, 20)
  }
  private static func list(_ changes: [String]) -> String {
    changes.count <= 4 ? changes.joined(separator: "\n") : (changes.prefix(3) + ["and \(changes.count - 3) more"]).joined(separator: "\n")
  }
  private func banner(_ icon: String, _ color: NSColor, _ title: String, _ text: String, @ViewBuilder _ buttons: () -> some View) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon).foregroundStyle(Color(color)).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).fontWeight(.semibold)
        Text(text).font(.callout).quiet().fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      HStack { buttons() }.buttonStyle(SmallButton())
    }.padding(12).background(Color(tones.box), in: RoundedRectangle(cornerRadius: 10))
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(color).opacity(0.6)) }
      .accessibilityElement(children: .contain).padding(.top, 8)
  }
}

private struct Sidebar: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  @FocusState private var finding: Bool
  @FocusState private var listed: Bool
  @State private var at = 0

  var body: some View {
    let hits = model.hits
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").quiet().accessibilityHidden(true)
        TextField("Find a setting", text: $model.query, prompt: Text("Find a setting")).textFieldStyle(.plain).focused($finding)
          .onSubmit { if hits.indices.contains(at) { model.jump(to: hits[at]) } }
          .onExitCommand { model.query = "" }
          .onKeyPress(.downArrow) { step(1, hits.count) }
          .onKeyPress(.upArrow) { step(-1, hits.count) }
      }.box(focused: finding).help("⌘F")
      ScrollView {
        if model.query.trimmingCharacters(in: .whitespaces).isEmpty { pages } else { found(hits) }
      }.scrollIndicators(.never)
      Text("local.json").font(.callout).quiet().padding(.leading, 8).accessibilityHidden(true)
    }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 13)
      .onChange(of: model.query) { at = 0 }
      .onChange(of: model.findNow) { finding = true }
  }
  private func step(_ by: Int, _ count: Int) -> KeyPress.Result {
    guard count > 0 else { return .ignored }
    at = min(count - 1, max(0, at + by))
    return .handled
  }
  private var pages: some View {
    VStack(spacing: 2) {
      ForEach(Pane.allCases) { pane in
        line(on: model.pane == pane) {
          listed = true
          model.pane = pane
        } label: {
          Image(systemName: pane.icon).frame(width: 20)
          Text(pane.rawValue).fontWeight(.medium)
          Spacer(minLength: 0)
        }
      }
    }
    // One stop for Tab, then the arrows, like any sidebar
    .focusable(interactions: .edit).focused($listed).focusEffectDisabled()
    .overlay { if listed { RoundedRectangle(cornerRadius: tones.radius + 2).strokeBorder(Color(tones.control).opacity(0.7), lineWidth: 1.5).padding(-3) } }
    .onMoveCommand { way in
      let all = Pane.allCases, i = all.firstIndex(of: model.pane) ?? 0
      if way == .down, i + 1 < all.count { model.pane = all[i + 1] }
      if way == .up, i > 0 { model.pane = all[i - 1] }
    }
    .padding(3).accessibilityElement(children: .contain).accessibilityLabel("Pages")
  }
  @ViewBuilder private func found(_ hits: [Hit]) -> some View {
    if hits.isEmpty {
      Text("No setting called that.").font(.callout).quiet().padding(8)
    }
    LazyVStack(spacing: 2) {
      ForEach(Array(hits.enumerated()), id: \.element.id) { i, hit in
        line(on: i == at) { model.jump(to: hit) } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text(hit.title).lineLimit(2)
            Text(hit.page.rawValue).font(.caption).foregroundStyle(Color(i == at ? tones.selectedDim : tones.dim))
          }
          Spacer(minLength: 0)
        }
      }
    }.padding(3)
  }
  private func line(on: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
    Button(action: action) {
      HStack(spacing: 8) { label() }.foregroundStyle(Color(on ? tones.selectedInk : tones.ink)).padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        .background {
          if on {
            RoundedRectangle(cornerRadius: tones.radius).fill(tones.selected)
              .overlay { RoundedRectangle(cornerRadius: tones.radius).strokeBorder(Color(tones.edge)) }
          }
        }.contentShape(Rectangle())
    }.buttonStyle(.plain).focusable(false).accessibilityAddTraits(on ? .isSelected : [])
  }
}
