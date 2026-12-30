import Catalog
import SwiftUI

/// Everything you added, with its aliases and its hotkey in one place: a key belongs to the thing it opens.
struct LinksPage: View {
  @EnvironmentObject private var model: PreferencesModel
  @State private var filter = ""
  @Binding var editing: CommandEdit?

  var body: some View {
    Section {
      ShortcutRow(row: PreferencesModel.toggleRow, title: Setting.toggle.title, clearable: false)
    }
    Section {
      HStack {
        TextField("Filter", text: $filter, prompt: Text("Filter \(model.draft.commands.count) links")).labelsHidden().textFieldStyle(.plain).box()
        Button("Add…", systemImage: "plus") { editing = CommandEdit() }.buttonStyle(SmallButton())
      }.spot(Setting.links.id)
      Refusal(row: Setting.links.id)
      let shown = model.draft.commands.filter { filter.isEmpty || ($0.name + " " + $0.aliases).localizedCaseInsensitiveContains(filter) }
      ForEach(shown) { item in
        ShortcutRow(row: item.row, title: item.name, detail: item.aliases.isEmpty ? nil : item.aliases, icon: Self.icon(item.target), clearable: true) {
          Button("Edit…") { editing = item }.buttonStyle(SmallButton()).accessibilityLabel("Edit \(item.name)")
          Menu {
            Button("Move Up") { model.move(item, -1) }.disabled(item.id == model.draft.commands.first?.id)
            Button("Move Down") { model.move(item, 1) }.disabled(item.id == model.draft.commands.last?.id)
            Divider()
            Button("Remove", role: .destructive) { model.remove(item) }
          } label: {
            Image(systemName: "ellipsis")
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24).accessibilityLabel("More for \(item.name)")
        }
      }
      if shown.isEmpty { Text(filter.isEmpty ? "Nothing added yet." : "No link called “\(filter)”.").quiet() }
    } header: {
      Text("Quicklinks")
    } footer: {
      Note("Websites, apps, files and folders. The launcher shows them in this order before you type. Click a shortcut to record one; Escape stops.")
    }
  }
  private static func icon(_ target: String) -> String {
    if target.contains("{query}") { return "magnifyingglass" }
    if target.hasPrefix("https://") { return "link" }
    if target.hasSuffix(".app") { return "app" }
    return (target as NSString).pathExtension.isEmpty ? "folder" : "doc"
  }
}

/// A thing and its hotkey. If the recorded one is taken, the row says by what and what can be done; nothing is written until then.
struct ShortcutRow<Extra: View>: View {
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones
  let row, title: String
  var detail: String?
  var icon: String?
  let clearable: Bool
  @ViewBuilder let extra: Extra
  init(row: String, title: String, detail: String? = nil, icon: String? = nil, clearable: Bool, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
    (self.row, self.title, self.detail, self.icon, self.clearable, self.extra) = (row, title, detail, icon, clearable, extra())
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        if let icon { Image(systemName: icon).quiet().frame(width: 18).accessibilityHidden(true) }
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
          if let detail { Text(detail).font(.callout).quiet() }
        }.lineLimit(1).accessibilityElement(children: .combine)
        Spacer(minLength: 8)
        Recorder(value: Binding(get: { model.shortcut(row) }, set: { model.record($0, for: row) }), clearable: clearable, name: title)
        extra
      }
      if let clash = model.clash, clash.row == row {
        HStack(spacing: 8) {
          Label(clash.why, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Color(tones.warn)).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          if clash.way != .none {
            Button(clash.way == .move ? "Move It Here" : "Use It Anyway") { model.settleClash() }.buttonStyle(SmallButton())
          }
          Button(model.shortcut(row).isEmpty ? "Never Mind" : "Keep \(Shortcut.symbols(model.shortcut(row)))") { model.keepOld() }.buttonStyle(SmallButton())
        }
      }
      Refusal(row: row)
    }.spot(row)
  }
}
