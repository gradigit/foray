import Catalog
import SwiftUI

struct CommandEditor: View {
  @State var item: CommandEdit
  /// Writes it, or says why it can't be.
  let submit: (CommandEdit) -> String?
  @Environment(\.dismiss) private var dismiss
  @State private var sample = ""
  @State private var result = ""
  @State private var validated = false
  @EnvironmentObject private var model: PreferencesModel
  @Environment(\.tones) private var tones

  private func validate() -> Bool {
    let command = Command(item.name, item.target, aliases: SettingsDraft.list(item.aliases))
    guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result = "Enter a name."
      return false
    }
    if command.template {
      guard !SettingsDraft.list(item.aliases).isEmpty,
        let resolved = command.resolve(sample.isEmpty ? "Foray" : sample), let url = resolved.url
      else {
        result = "Use an alias and an HTTPS query parameter such as ?q={query}."
        return false
      }
      result = url.absoluteString
    } else {
      guard let url = command.url,
        !url.isFileURL || FileManager.default.fileExists(atPath: url.path)
      else {
        result = "Choose an existing target or an HTTPS URL."
        return false
      }
      result = url.isFileURL ? url.path : url.absoluteString
    }
    return true
  }
  /// The same check as in the list, before anything is written.
  private var taken: String? {
    guard !item.key.isEmpty, let owner = model.owner(of: item.key, besides: item.row) else { return nil }
    return "\(Shortcut.symbols(item.key)) already opens \(owner.row == PreferencesModel.toggleRow ? "Foray itself" : owner.name)."
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(item.original == nil ? "New quicklink" : "Edit quicklink").font(.title2.bold())
      Grid(alignment: .leading, verticalSpacing: 13) {
        FieldRow("Name", text: $item.name, prompt: "Search GitHub")
        GridRow {
          Text("Target")
          HStack {
            TextField("Target", text: $item.target, prompt: Text("https://github.com/search?q={query}")).textFieldStyle(.plain).box()
            Button("Choose…") {
              let picker = NSOpenPanel()
              picker.canChooseDirectories = true
              if picker.runModal() == .OK, let url = picker.url { item.target = url.path }
            }.buttonStyle(SmallButton())
          }
        }
        FieldRow("Aliases", text: $item.aliases, prompt: "gh, github")
        GridRow {
          Text("Shortcut")
          VStack(alignment: .leading, spacing: 5) {
            Recorder(value: $item.key, clearable: true)
            if let taken { Text(taken).font(.callout).foregroundStyle(Color(tones.warn)) }
          }
        }
        if item.target.contains("{query}") { FieldRow("Sample", text: $sample, prompt: "Foray") }
      }
      Text("{query} is where your words go, after an alias. Preview shows the address without opening it.")
        .font(.callout).quiet().fixedSize(horizontal: false, vertical: true)
      if !result.isEmpty {
        Text(result).foregroundStyle(validated ? Color(tones.dim) : Color(tones.warn)).textSelection(.enabled).lineLimit(3)
      }
      HStack {
        Button("Preview") { validated = validate() }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Done") {
          validated = validate()
          guard validated else { return }
          if let why = submit(item) { (validated, result) = (false, why) } else { dismiss() }
        }.keyboardShortcut(.defaultAction).disabled(taken != nil)
      }
    }.padding(24).frame(width: 540).background { Ground() }
      .onChange(of: item) { result = "" }
      .onChange(of: sample) { result = "" }
  }
}

/// The words that start a coding agent in a project.
struct AgentEditor: View {
  @State var item: AgentEdit
  let submit: (AgentEdit) -> String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.tones) private var tones
  @State private var refused = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(item.word.word.isEmpty && item.original == nil ? "New agent" : "Edit agent").font(.title2.bold())
      Grid(alignment: .leading, verticalSpacing: 13) {
        FieldRow("Name", text: $item.word.name, prompt: "Claude")
        FieldRow("Word", text: $item.word.word, prompt: "claude")
        FieldRow("Resume", text: $item.word.resume, prompt: "clauder")
        FieldRow("Continue last", text: $item.word.continueLast, prompt: "claude --continue")
        FieldRow("Ask", text: Binding(get: { item.word.ask ?? "" }, set: { item.word.ask = $0.isEmpty ? nil : $0 }), prompt: "ask")
      }
      Text("You type the word and the resume word in Foray, so each is a single word. Your shell runs all three.")
        .font(.callout).quiet().fixedSize(horizontal: false, vertical: true)
      if !refused.isEmpty { Text(refused).foregroundStyle(Color(tones.warn)) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Done") { if let why = submit(item) { refused = why } else { dismiss() } }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 460).background { Ground() }.onChange(of: item) { refused = "" }
  }
}

struct FieldRow: View {
  let title, prompt: String
  @Binding var text: String
  init(_ title: String, text: Binding<String>, prompt: String) { (self.title, _text, self.prompt) = (title, text, prompt) }
  var body: some View {
    GridRow {
      Text(title)
      TextField(title, text: $text, prompt: Text(prompt)).textFieldStyle(.plain).box()
    }
  }
}
