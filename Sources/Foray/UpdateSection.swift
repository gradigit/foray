import SwiftUI

/// Settings → General: looks for a new version when you press the button, and once a day if you say so.
struct UpdateSection: View {
  /// Unsaved settings would be lost, and would hold up quitting.
  let dirty: Bool
  @ObservedObject private var updates = Updates.shared
  init(dirty: Bool) { self.dirty = dirty }

  var body: some View {
    Section {
      LabeledContent("Version \(updates.current)") {
        Button(updates.news.map { "See What’s New in \($0.version)…" } ?? "Check for Updates…") { UpdateWindow.show() }
          .disabled(dirty && updates.news != nil)
      }
      Toggle("Look for new versions once a day", isOn: Binding(get: { updates.consent }, set: { updates.consent = $0 }))
    } header: {
      Text("Updates")
    } footer: {
      Note(dirty && updates.news != nil ? "Save or revert your changes first." : Updates.promise)
    }
  }
}
