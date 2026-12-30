import AppKit
import Catalog
import SwiftUI

/// "Try it on your own things": the launcher's own search over what is on this Mac.
final class Trial: ObservableObject {
  @Published private(set) var rows = [Command]()
  @Published private(set) var forgave = false
  @Published private(set) var counted = false
  @Published var selected = 0
  @Published var query = "" { didSet { if query != oldValue { look() } } }
  let catalog: Catalog
  let sum = "128 * 12"
  /// A misspelling of an app they have, checked with the search itself.
  let typo: (typed: String, name: String)?
  var happened: (String) -> Void = { _ in }
  var both: Bool { counted && (forgave || typo == nil) }

  init(_ catalog: Catalog) {
    self.catalog = catalog
    typo = Self.typo(in: catalog)
    look(quiet: true)
  }

  static func typo(in catalog: Catalog) -> (typed: String, name: String)? {
    let apps = catalog.items.filter { $0.target.hasSuffix(".app") && (6...11).contains($0.name.count) && $0.name.allSatisfy { $0.isASCII && $0.isLetter } }
    // Theirs before Apple's
    for app in apps.filter({ $0.target.hasPrefix("/Applications/") }) + apps {
      var letters = Array(app.name.lowercased())
      guard letters[1] != letters[2] else { continue }
      letters.swapAt(1, 2)
      let typed = String(letters)
      if catalog.search(typed, limit: 1).first?.target == app.target { return (typed, app.name) }
    }
    return nil
  }
  /// Found although it is not spelled that way.
  static func forgives(_ query: String, _ found: Command?) -> Bool {
    let typed = query.lowercased().trimmingCharacters(in: .whitespaces)
    guard let found, found.target.hasSuffix(".app"), typed.count >= 4 else { return false }
    return !([found.name] + (found.aliases ?? [])).contains { $0.lowercased().contains(typed) }
  }

  private func look(quiet: Bool = false) {
    let answer = Calculator.row(query)
    let found = query.isEmpty ? Array(catalog.items.lazy.filter { $0.target.hasSuffix(".app") }.prefix(4)) : catalog.search(query, limit: 4)
    rows = Array(((answer.map { [$0] } ?? []) + found).prefix(4))
    selected = 0
    guard !quiet else { return }
    if answer != nil, !counted {
      counted = true
      happened(rows[0].name)
    } else if answer == nil, !forgave, Self.forgives(query, rows.first) {
      forgave = true
      happened(rows[0].name)
    } else {
      happened(query)
    }
  }
  func move(_ by: Int) { if !rows.isEmpty { selected = (selected + by + rows.count) % rows.count } }
}

struct TrialView: View {
  @ObservedObject var trial: Trial
  @Environment(\.dress) private var dress
  var body: some View {
    Card {
      VStack(spacing: 0) {
        TrialField(trial: trial).frame(height: 20).padding(.horizontal, 14).padding(.vertical, 11)
        Color(nsColor: dress.hair).frame(height: 1)
        VStack(spacing: 0) {
          ForEach(Array(trial.rows.enumerated()), id: \.offset) { i, item in
            HStack(spacing: 9) {
              RowIcon(item: item)
              Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
              Spacer()
              Text(kind(item)).font(.system(size: 12)).foregroundStyle(Color(nsColor: i == trial.selected ? dress.selected : dress.dim))
            }
            .foregroundStyle(Color(nsColor: i == trial.selected ? dress.selected : dress.text))
            .padding(.horizontal, 9).frame(height: 33)
            .background(Color(nsColor: i == trial.selected ? dress.selection : .clear), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement(children: .combine).accessibilityAddTraits(i == trial.selected ? .isSelected : [])
          }
          if trial.rows.isEmpty { Quiet("No matches. Try other letters.").padding(.top, 50) }
        }
        .padding(5).frame(height: 142, alignment: .top)
      }
    }
  }
  private func kind(_ item: Command) -> String {
    if item.target.hasPrefix(copyTargetPrefix) { return "Calculator" }
    if item.target.hasSuffix(".app") { return "Application" }
    if item.target.hasPrefix("https://") { return item.template ? "Search" : "Quicklink" }
    if item.target.hasPrefix(settingsPanePrefix) { return "System Settings" }
    return item.target.hasPrefix("/") || item.target.hasPrefix("~") ? "Folder" : "Command"
  }
}

private struct RowIcon: View {
  let item: Command
  @State private var loaded: (target: String, image: NSImage)?
  private static let cache = NSCache<NSString, NSImage>()
  var body: some View {
    Group {
      if let image = loaded?.target == item.target ? loaded?.image : Self.cache.object(forKey: item.target as NSString) {
        Image(nsImage: image)
      } else {
        Image(systemName: item.target.hasPrefix(copyTargetPrefix) ? "plus.forwardslash.minus" : item.target.hasSuffix(".app") ? "app.fill" : item.target.hasPrefix("https://") ? "link" : "folder.fill")
          .font(.system(size: 13)).opacity(0.7)
      }
    }
    .frame(width: 22, height: 22).accessibilityHidden(true)
    // Off the main thread: an icon must not hold up a key
    .task(id: item.target) {
      let target = item.target
      guard target.hasSuffix(".app"), Self.cache.object(forKey: target as NSString) == nil else { return }
      let image = await Task.detached { rowIcon(NSWorkspace.shared.icon(forFile: (target as NSString).expandingTildeInPath)) }.value
      Self.cache.setObject(image, forKey: target as NSString)
      loaded = (target, image)
    }
  }
}

/// A text field that also reports Korean while it is still being composed (see SearchEditor).
private struct TrialField: NSViewRepresentable {
  let trial: Trial
  func makeNSView(context: Context) -> NSTextField {
    let field = Field()
    field.trial = trial
    field.delegate = field
    field.font = .systemFont(ofSize: 15)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.setAccessibilityLabel("Search your apps")
    field.editor.compositionChanged = { [weak field] in field?.read() }
    return field
  }
  func updateNSView(_ field: NSTextField, context: Context) {
    field.textColor = Ink.text
    field.placeholderAttributedString = NSAttributedString(
      string: "Type here", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: Ink.detail])
    if field.stringValue != trial.query {
      field.stringValue = trial.query
      field.currentEditor()?.moveToEndOfDocument(nil)
    }
  }
  final class Field: NSTextField, NSTextFieldDelegate {
    weak var trial: Trial?
    lazy var editor: SearchEditor = {
      let e = SearchEditor(frame: .zero)
      e.isFieldEditor = true
      return e
    }()
    func read() { trial?.query = stringValue }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      DispatchQueue.main.async { [weak self] in _ = self.map { $0.window?.makeFirstResponder($0) } }
    }
    func controlTextDidChange(_ note: Notification) { read() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
      switch command {
      case #selector(moveDown(_:)): trial?.move(1)
      case #selector(moveUp(_:)): trial?.move(-1)
      case #selector(cancelOperation(_:)):
        guard !stringValue.isEmpty else { return false }
        stringValue = ""
        read()
      default: return false
      }
      return true
    }
  }
}
/// The window asks its delegate for the field's editor.
func trialEditor(for client: Any?) -> NSText? { (client as? TrialField.Field)?.editor }
