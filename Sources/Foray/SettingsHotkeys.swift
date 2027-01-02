import Catalog
import SwiftUI

/// Every hotkey in one place, and a hotkey for anything: Foray's commands, apps and the pages of System Settings.
struct HotkeysPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @State private var filter = ""
  @State private var others = [Command]()

  private struct Item: Identifiable { let id, name: String; var words = "" }
  private func has(_ i: Item) -> Bool { filter.isEmpty || (i.name + " " + i.words).localizedCaseInsensitiveContains(filter) }
  private func items(_ list: [Command]) -> [Item] { list.map { Item(id: Hotkeys.id($0.target), name: $0.name, words: ($0.aliases ?? []).joined(separator: " ")) } }

  var body: some View {
    let taken = model.draft.hotkeys.keys.sorted().map { Item(id: $0, name: Hotkeys.name($0)) }.filter(has)
    let links = model.draft.commands.filter { !$0.key.isEmpty && (filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)) }
    let free = items(Hotkeys.commands).filter { model.draft.hotkeys[$0.id] == nil && has($0) }
    let more = filter.count < 2 ? [] : Array(items(others).filter { model.draft.hotkeys[$0.id] == nil && has($0) }.prefix(20))
    Section {
      TextField("Filter", text: $filter, prompt: Text("Find a command, app or settings page")).labelsHidden().textFieldStyle(.plain).box().spot(Setting.hotkeys.id)
    }
    Section {
      if filter.isEmpty { ShortcutRow(row: PreferencesModel.toggleRow, title: Setting.toggle.title, clearable: false) }
      ForEach(links) { ShortcutRow(row: $0.row, title: $0.name, detail: "Quicklink", clearable: true) }
      ForEach(taken) { ShortcutRow(row: PreferencesModel.hotkeyRow($0.id), title: $0.name, clearable: true) }
    } header: { Text("In use") }
    if !more.isEmpty {
      Section("Apps and settings pages") { ForEach(more) { ShortcutRow(row: PreferencesModel.hotkeyRow($0.id), title: $0.name, clearable: true) } }
    }
    Section {
      ForEach(free) { ShortcutRow(row: PreferencesModel.hotkeyRow($0.id), title: $0.name, clearable: true) }
      if free.isEmpty, more.isEmpty { Text("Nothing called “\(filter)”.").quiet() }
    } header: {
      Text("Foray’s commands")
    } footer: {
      Note("Click a shortcut to record one; Escape stops. Type above to find an app or a page of System Settings.")
    }.onAppear { if others.isEmpty { DispatchQueue.global(qos: .userInitiated).async { let all = Hotkeys.others(); DispatchQueue.main.async { others = all } } } }
  }
}

struct SnippetsPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @Binding var editing: SnippetEdit?
  var body: some View {
    Section {
      ForEach(model.draft.snippets) { item in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
            Text((item.alias.isEmpty ? "" : item.alias + "  ·  ") + item.text.replacingOccurrences(of: "\n", with: " ")).font(.callout).quiet()
          }.lineLimit(1).accessibilityElement(children: .combine)
          Spacer()
          Button("Edit…") { editing = item }.accessibilityLabel("Edit \(item.name)")
          Button("Remove") { model.remove(item) }.accessibilityLabel("Remove \(item.name)")
        }.buttonStyle(SmallButton()).spot(item.row)
      }
      Refusal(row: Setting.snippets.id)
      Button("Add Snippet…", systemImage: "plus") { editing = SnippetEdit() }.buttonStyle(SmallButton()).spot(Setting.snippets.id)
    } footer: {
      Note("Type a snippet’s name or alias in Foray and press ↩ to paste it, ⌘↩ to copy it. Type “snippet” to see them all. {date} and {time} become today’s. They are kept as plain text in local.json, so leave out passwords and API keys.")
    }
  }
}

struct SnippetEditor: View {
  @State var item: SnippetEdit
  let submit: (SnippetEdit) -> String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.tones) private var tones
  @State private var refused = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(item.original == nil ? "New snippet" : "Edit snippet").font(.title2.bold())
      Grid(alignment: .leading, verticalSpacing: 13) {
        FieldRow("Name", text: $item.name, prompt: "Address")
        FieldRow("Alias", text: $item.alias, prompt: "addr")
        GridRow(alignment: .top) {
          Text("Text")
          TextEditor(text: $item.text).font(.body).scrollContentBackground(.hidden).frame(height: 150).box().accessibilityLabel("Text")
        }
      }
      if !refused.isEmpty { Text(refused).foregroundStyle(Color(tones.warn)) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Done") { if let why = submit(item) { refused = why } else { dismiss() } }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 520).background { Ground() }.onChange(of: item) { refused = "" }
  }
}
