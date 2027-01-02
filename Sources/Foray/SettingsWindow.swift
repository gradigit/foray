import ServiceManagement
import SwiftUI

// The accessory application has no main Edit menu to dispatch these shortcuts.
final class PreferencesWindow: NSWindow {
  weak var model: PreferencesModel?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
      switch event.charactersIgnoringModifiers {
      case "w":
        performClose(nil)
        return true
      case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
      case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
      case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
      case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
      case "f" where attachedSheet == nil:
        model?.find()
        return true
      case "z":
        // Words being typed first, then the settings
        if let editor = firstResponder as? NSTextView, let model, !model.typed.isEmpty || !model.query.isEmpty, editor.undoManager?.canUndo == true {
          editor.undoManager?.undo()
        } else if attachedSheet == nil {
          model?.undo()
        }
        return true
      default: break
      }
    }
    return super.performKeyEquivalent(with: event)
  }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
  let model: PreferencesModel
  let window: NSWindow
  var closed: (() -> Void)?
  init(_ model: PreferencesModel) {
    self.model = model
    let window = PreferencesWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    self.window = window
    super.init()
    window.model = model
    window.title = "Foray Settings"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.contentView = Fixed(rootView: PreferencesView(model: model))
    window.contentMinSize = NSSize(width: 820, height: 520)
    window.center()
    window.setFrameAutosaveName("ForaySettings2")  // the old window was narrower
  }
  /// Settings at one of its rows, from anywhere in the app.
  static var open: ((Setting) -> Void)?
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func windowDidBecomeKey(_ notification: Notification) {
    model.login = SMAppService.mainApp.status
  }
  func windowWillClose(_ notification: Notification) {
    model.commitAll()
    closed?()
  }
}
