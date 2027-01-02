import AppKit
import Catalog

// AppKit can update marked text without sending controlTextDidChange.
// Leave composition and key handling to the input method.
final class SearchEditor: NSTextView {
  var compositionChanged: (() -> Void)?
  // Draw on fresh pixels. A view's two buffers are both on their way to the display when letters come closer together than
  // its frames (delete held down), and drawing would wait 8 ms for one to come back.
  override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) { super.setNeedsDisplay(bounds, avoidAdditionalLayout: flag) }
  override func setNeedsDisplay(_ rect: NSRect) { super.setNeedsDisplay(bounds) }
  override func viewWillDraw() {
    super.viewWillDraw()
    layer?.contents = nil
  }
  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    compositionChanged?()
  }
}

private final class Panel: NSPanel {
  override func orderOut(_ sender: Any?) {
    super.orderOut(sender)
    Addons.all.forEach { $0.closed() }
  }
  override var canBecomeKey: Bool { true }
  /// Placement keeps the panel on its display. AppKit would ask the window server for the displays at every new height.
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

final class Palette: NSObject, NSTextFieldDelegate, NSWindowDelegate {
  private var base: Catalog
  private var folders: [String]
  private var scoped = [Character: Catalog]()
  private var pending = Set<Character>()
  private var epoch = 0
  fileprivate let panel = Panel(
    contentRect: NSRect(x: 0, y: 0, width: 750, height: 474),
    styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
  private let field = NSTextField(frame: NSRect(x: 14, y: 434, width: 420, height: 22))
  private let letters = NSTextStorage()
  private lazy var searchEditor: SearchEditor = {
    // The older text system: for one short line it does 40% less work a letter than the newer one, for the same picture
    let lines = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
    letters.addLayoutManager(lines)
    lines.addTextContainer(box)
    let editor = SearchEditor(frame: .zero, textContainer: box)
    editor.isFieldEditor = true
    editor.compositionChanged = { [weak self] in self?.queryChanged() }
    return editor
  }()

  func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
    guard (client as? NSTextField) === field else { return nil }
    return searchEditor
  }

  private var placement = Placement()
  private var lastOrigin: NSPoint?
  private let lens = SelectionLens()
  private var buttons = [ResultRow]()
  private let footer = FooterLabel(frame: NSRect(x: 44, y: 6, width: 531, height: 22))
  private let empty = caption(
    NSRect(x: 25, y: 209, width: 700, height: 32), size: 16, weight: .medium)
  private let sections = (0..<2).map { _ in
    caption(NSRect(x: 14, y: 0, width: 700, height: 18), size: 12, weight: .semibold)
  }
  private let actions = ActionButton()
  private let news = FooterNews()
  private var activeMenu: ResultActions?
  private let enter = caption(
    NSRect(x: 583, y: 10, width: 24, height: 20), size: 13, weight: .medium)
  private let clear = NSButton()
  private var markButton: NSButton?
  private var appearanceWatch: NSKeyValueObservation?
  private var dragAreas = [DragArea]()
  private var anchored = [NSView]()
  /// The bottom line and everything on it.
  private let foot = NSView(frame: NSRect(x: 0, y: 0, width: 750, height: 41))
  private let rule = Hairline(frame: NSRect(x: 0, y: 418, width: 750, height: 1))
  private let footRule = Hairline(frame: NSRect(x: 0, y: 40, width: 750, height: 1))
  private let lookup = NSImageView(frame: NSRect(x: 17, y: 434, width: 24, height: 24))
  /// Clear shows only its field until something is typed or an arrow is pressed.
  private var unfolded = false
  /// What the bottom line says now.
  private var footed: String?
  private var folded: Bool {
    Theme.current.glass && !unfolded && typed.isEmpty && picking == nil && gallery == nil && !settingsRejected
  }
  /// True if the list was folded away and is now shown instead of what the key does: no one should open a row they can't see.
  private func unfold() -> Bool {
    guard folded else { return false }
    unfolded = true
    render()
    return true
  }
  private var first = 0
  private var scrollDelta: CGFloat = 0
  private var matches = [Command]()
  private var selected = 0
  private var projectCatalog = Catalog([])
  // Agent picker: the project being opened, and the query to restore on Escape.
  private var picking: (project: Command, query: String)?
  private var agentRows: [Command] {
    agents.map {
      Command("\($0.alias)  ·  \($0.label)", agentTargetPrefix + $0.alias, aliases: [$0.alias, $0.resume])
    }
  }

  var isVisible: Bool { panel.isVisible }
  var settingsRejected = false { didSet { Theme.current.glass ? render() : highlight() } }
  var showSettings: (() -> Void)?
  private var preferences: Settings?
  /// Under a theme's gallery the list is one row, so both fit on a small display.
  private var pageSize: Int { gallery == nil && !addonGallery ? preferences?.rows ?? 8 : 1 }
  /// The preview of a theme under the launcher, while it is open.
  private(set) var gallery: ThemeGallery?
  /// The same for an add-on's row, which draws it itself.
  private(set) var addonGallery = false
  private var glossy: Bool
  var ranking: Ranking?
  init(_ base: Catalog, _ folders: [String], glossy: Bool = false) {
    self.glossy = glossy
    self.base = base
    self.folders = folders
    super.init()
    panel.level = .floating
    // Draw in one colour space and let the window server convert for each display. With the displays' own
    // profiles Foray built 48 conversion tables, 12 MB (2026-12-24).
    panel.colorSpace = .sRGB
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.animationBehavior = .none
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.delegate = self
    let view = surface(panel, glossy: glossy)
    NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: Theme.changed, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(themesListed), name: Theme.listChanged, object: nil)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(refreshFinish),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    func dragArea(_ frame: NSRect, _ parent: NSView? = nil) {
      let area = DragArea(frame: frame)
      dragAreas.append(area)
      area.toolTip = "Drag to align · Hold Option to move freely · Double-click to center"
      area.recenter = { [weak self] in
        guard let self, let screen = self.panel.screen else { return }
        self.placement.reset(screen.launcherDisplay)
        self.position(on: screen)
      }
      (parent ?? view).addSubview(area)
    }
    dragArea(NSRect(x: 0, y: 419, width: 750, height: 55))
    clear.frame = NSRect(x: 704, y: 430, width: 32, height: 32)
    clear.title = ""
    clear.image = NSImage(
      systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear search")
    clear.contentTintColor = .secondaryLabelColor
    clear.isBordered = false
    clear.target = self
    clear.action = #selector(clearQuery)
    view.addSubview(clear)
    view.addSubview(rule)
    lookup.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
    lookup.contentTintColor = .secondaryLabelColor
    lookup.isHidden = true
    view.addSubview(lookup)
    anchored = view.subviews + [field]
    view.addSubview(foot)
    dragArea(NSRect(x: 42, y: 0, width: 252, height: 40), foot)
    foot.addSubview(footRule)
    for title in sections {
      title.textColor = resultDetailColor
      view.addSubview(title)
    }
    empty.alignment = .center
    view.addSubview(empty)
    field.setAccessibilityLabel("Search apps and commands")
    field.textColor = Ink.text
    field.isBordered = false
    field.focusRingType = .none
    field.drawsBackground = false
    dressField()
    field.delegate = self
    // Without a purpose, macOS wonders at every letter whether this field wants a one-time passcode, and resizes a hidden
    // window for it on the main thread: 10 to 40% of the time between letters (2026-12-30). A type of our own ends that.
    let purpose = NSTextContentType(rawValue: "com.gradigit.foray.search")
    (field.contentType, searchEditor.contentType) = (purpose, purpose)
    view.addSubview(field)
    view.addSubview(lens)
    for i in 0..<8 {
      let b = ResultRow(index: i)
      b.target = self
      b.action = #selector(click(_:))
      b.hovered = { [weak self] row in self?.hover(row) }
      view.addSubview(b)
      buttons.append(b)
    }
    configureLens()
    let menuButton = NSButton(
      image: NSImage(
        systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Foray menu")!,
      target: self, action: #selector(showLauncherMenu(_:)))
    menuButton.isBordered = false
    markButton = menuButton
    menuButton.contentTintColor = .secondaryLabelColor
    if Theme.current.mark != nil { dressMark() }
    menuButton.frame = NSRect(x: 7, y: 5, width: 30, height: 30)
    menuButton.setAccessibilityLabel("Search scopes and Foray Settings")
    menuButton.toolTip = "Search scopes and Foray Settings  ⌘,"
    foot.addSubview(menuButton)
    foot.addSubview(Hairline(frame: NSRect(x: 619, y: 14, width: 1, height: 12)))
    foot.addSubview(footer)
    news.target = self
    news.action = #selector(newsPressed)
    foot.addSubview(news)
    refreshNews()
    Updates.shared.changed = { [weak self] in self?.refreshNews() }
    enter.alignment = .center
    enter.attributedStringValue = NSAttributedString(
      string: "↩",
      attributes: [
        .baselineOffset: -2, .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: Ink.text,
      ])
    enter.wantsLayer = true
    enter.layer?.cornerRadius = 5
    enter.layer?.backgroundColor = NSColor.systemGray.withAlphaComponent(0.22).cgColor
    foot.addSubview(enter)
    actions.frame = NSRect(x: 632, y: 5, width: 107, height: 30)
    actions.title = "Actions"
    actions.setAccessibilityLabel("Actions")
    actions.toolTip = "Actions  ⌘K"
    actions.font = .systemFont(ofSize: 12, weight: .medium)
    actions.isBordered = false
    actions.target = self
    actions.action = #selector(showActions)
    foot.addSubview(actions)
    update()
    appearanceWatch = panel.observe(\.effectiveAppearance) { [weak self] _, _ in self?.dressKey() }
    if Theme.current.dark != nil || Theme.current.glass { themeChanged() }  // chosen before there was a launcher to tell
    NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
      guard let self, e.window === self.panel else { return e }
      self.scrollDelta -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 36)
      if abs(self.scrollDelta) >= 32 {
        self.select(self.scrollDelta > 0 ? 1 : -1, wrap: false)
        self.scrollDelta = 0
      }
      return nil
    }
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.panel.isKeyWindow else { return event }
      // Physical keys and only the four modifiers: the Korean input source turns
      // V into ㅍ, and Caps Lock (often the input-source key) adds its own flag.
      if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
        let editor = self.field.currentEditor() as? NSTextView
      {
        switch event.keyCode {
        case 0: editor.selectAll(nil)  // A
        case 7: editor.cut(nil)  // X
        case 8: editor.copy(nil)  // C
        case 9: editor.pasteAsPlainText(nil)  // V
        case 6: editor.undoManager?.undo()  // Z
        default: return self.shortcut(event)
        }
        return nil
      }
      return self.shortcut(event)
    }
  }
  @objc private func newsPressed() {
    panel.orderOut(nil)
    UpdateWindow.show()
  }
  func refreshNews() {
    news.refresh()
    news.fit(beside: footer)
  }
  @objc private func preferencesPressed() {
    panel.orderOut(nil)
    showSettings?()
  }

  @objc private func showActions() {
    guard !unfold(), matches.indices.contains(selected), activeMenu == nil else { return }
    // NSMenuItem holds its target weakly during the nested menu event loop.
    activeMenu = ResultActions(
      matches[selected], open: { [weak self] in self?.open($0) },
      hide: { [weak self] in self?.panel.orderOut(nil) }
    )
    defer { activeMenu = nil }
    activeMenu?.present(at: actions)
  }

  private func shortcut(_ event: NSEvent) -> NSEvent? {
    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
    if event.keyCode == 36 || event.keyCode == 76, !mods.isEmpty, unfold() { return nil }
    if event.keyCode == 36 || event.keyCode == 76, mods == .control {
      forceSuffixAction()
      return nil
    }
    if event.keyCode == 36 || event.keyCode == 76, mods == .command || mods == .option {
      if matches.indices.contains(selected) {
        activate(matches[selected], mods == .command ? .command : .option)
      }
      return nil
    }
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
      event.keyCode == 40
    {
      showActions()
      return nil
    }
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
      event.keyCode == 43
    {
      preferencesPressed()
      return nil
    }
    let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8]
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
      let n = digits[event.keyCode], (1...pageSize).contains(n)
    {
      let i = self.first + n - 1
      if self.matches.indices.contains(i) {
        self.open(self.matches[i])
      }
      return nil
    }
    if event.modifierFlags.contains(.command) && event.keyCode == 12 {  // Q
      NSApp.terminate(nil)
      return nil
    }
    return event
  }

  private func configureLens() {
    var enabled = false
    enabled = (panel.contentView as? LauncherSurface)?.glossy == true
    if Theme.current.dark != nil { enabled = true }
    lens.dress()
    for row in buttons { row.usesLens = enabled }
    lens.isHidden = !enabled || matches.isEmpty
  }

  /// Everything the launcher shows takes the theme's colours when drawn, so a change is one redraw.
  @objc private func themeChanged() {
    KeyHints.forget()
    Pictures.forget()
    footed = nil
    refreshFinish()
    lens.viewDidChangeEffectiveAppearance()
    searchEditor.insertionPointColor = Theme.current.dark == nil ? .textInsertionPointColor : Ink.accent
    func redraw(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(redraw) }
    panel.contentView.map(redraw)
    dressKey()
    dressMark()
    if lookup.isHidden == Theme.current.glass {
      dressField()
      render()
    }
    panel.invalidateShadow()
  }
  private var fieldWidth: CGFloat { (typed.isEmpty ? 420 : 634) - (Theme.current.glass ? 34 : 0) }
  /// Clear's field is larger and has a magnifier.
  private func dressField() {
    let glass = Theme.current.glass, font = NSFont.systemFont(ofSize: glass ? 21 : 17), top = rule.frame.minY + 56
    lookup.isHidden = !glass
    // Lines from edge to edge would cut the glass in three
    footRule.isHidden = glass
    (rule.frame.origin.x, rule.frame.size.width) = glass ? (20, 710) : (0, 750)
    field.font = font
    field.frame = glass ? NSRect(x: 47, y: top - 42, width: fieldWidth, height: 27) : NSRect(x: 14, y: top - 40, width: fieldWidth, height: 22)
    field.placeholderAttributedString = NSAttributedString(
      string: "Search for apps and commands…", attributes: [.font: font, .foregroundColor: Ink.detail])
  }
  /// A layer's colour does not follow light and dark by itself.
  private func dressKey() {
    let color = Theme.current.dark == nil ? NSColor.systemGray.withAlphaComponent(0.22) : Ink.key
    panel.effectiveAppearance.performAsCurrentDrawingAppearance { enter.layer?.backgroundColor = color.cgColor }
  }
  @objc private func themesListed() { if panel.isVisible, themeQuery(field.stringValue) != nil { update() } }
  private func dressMark() {
    guard let button = markButton else { return }
    if let mark = Theme.current.mark {
      let image = NSImage(size: NSSize(width: 30, height: 30), flipped: false) { mark($0, .black); return true }
      image.isTemplate = true
      button.image = image
    } else {
      button.image = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Foray menu")
    }
    button.contentTintColor = Ink.detail
  }

  @objc private func refreshFinish() {
    applyFinish(panel, glossy: glossy, scrim: preferences?.scrim ?? 75)
    configureLens()
    highlight()
  }

  /// Whether `text` searches the app list, and isn't one of the modes with rows of their own (see update).
  /// A mode missing here loses its rows to apps as soon as a tab, song or app changes in the background.
  func showsApps(_ text: String) -> Bool {
    !text.hasPrefix("/") && !text.hasPrefix("?") && picking == nil && agentIntent(text) == nil
      && emojiQuery(text) == nil && Addons.taking(text) == nil && processQuery(text) == nil && searchPrefixQuery(text) == nil
      && themeQuery(text) == nil && askQuery(text) == nil
  }

  func replaceApps(_ catalog: Catalog) {
    base = catalog
    let text = field.stringValue
    guard showsApps(text) else { return }
    let previous = selected > 0 && matches.indices.contains(selected) ? matches[selected] : nil
    plain = appRows(text)
    matches = withFiles(plain, text)
    selected = previous.flatMap { old in
      matches.firstIndex { $0.target == old.target && $0.name == old.name }
    } ?? 0
    first = selected / pageSize * pageSize
    empty.isHidden = !matches.isEmpty
    render()
  }

  func reload(_ catalog: Catalog, _ settings: Settings) {
    settingsRejected = false
    preferences = settings
    base = catalog
    folders = settings.folders
    glossy = settings.glossy ?? false
    refreshFinish()
    epoch += 1
    scoped.removeAll()
    pending.removeAll()
    update()
  }

  func toggle() {
    if panel.isVisible {
      panel.orderOut(nil)
      return
    }
    if !field.stringValue.isEmpty || selected != 0 || unfolded {
      field.stringValue = ""
      unfolded = false
      update()
    }
    if let screen = pointerScreen() {
      position(on: screen)
    }
    // A theme's edge may follow the hour, so it is drawn again each time the panel opens.
    if Theme.current.edge != nil { panel.contentView?.subviews.forEach { $0.needsDisplay = true } }
    panel.makeKeyAndOrderFront(nil)
    Files.shared.launcher(true)
    DispatchQueue.main.async {
      WindowIndex.shared.refreshFrontmost()
      Actions.shared.refreshNowPlaying()
      if Actions.shared.on(.controls) { Controls.shared.refresh() }
      if Actions.shared.on(.meetings) { Meetings.shared.look(); Meetings.shared.refresh() }
    }
    if panel.firstResponder !== field.currentEditor() || field.currentEditor() == nil {
      panel.makeFirstResponder(field)
    }
  }

  private func position(on screen: NSScreen) {
    let origin = placement.origin(
      display: screen.launcherDisplay, visible: screen.visibleFrame, size: panel.frame.size)
    if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    lastOrigin = panel.frame.origin
  }

  private func rememberMove() {
    if panel.frame.origin != lastOrigin, let screen = panel.screen {
      placement.remember(panel.frame, display: screen.launcherDisplay)
      lastOrigin = panel.frame.origin
    }
  }

  func windowDidResignKey(_ notification: Notification) {
    for area in dragAreas { area.cancelDrag() }
    rememberMove()
    if panel.isVisible { panel.orderOut(nil) }
    closeGallery()
    Files.shared.launcher(false)
    Files.shared.forget()
    Theme.try(nil)
    addonGallery = false
    Addons.all.forEach { $0.left() }
    Emoji.closed()
    stepped = nil
    Updates.shared.launcherClosed()
    // Clear typed text and file results outside the next hotkey's critical path.
    DispatchQueue.main.async {
      guard !self.panel.isVisible else { return }
      self.epoch += 1
      self.pending.removeAll()
      self.scoped.removeAll()
      self.picking = nil
      if !self.field.stringValue.isEmpty || self.selected != 0 || self.unfolded {
        self.field.stringValue = ""
        self.unfolded = false
        self.update()
      }
    }
  }
  // Marked text may trigger both the editor callback and the delegate.
  private var renderedQuery: String?
  /// The typed text while an update runs. Asking the field makes it bring its editor up to date each time.
  private var typing: String?
  private var typed: String { typing ?? field.stringValue }
  private func queryChanged() {
    if renderedQuery != field.stringValue { update() }
  }
  func controlTextDidChange(_ obj: Notification) { queryChanged() }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(NSResponder.cancelOperation(_:)):
      if gallery != nil || addonGallery {
        toggleGallery()
      } else if let picking {
        self.picking = nil
        field.stringValue = picking.query
        field.currentEditor()?.moveToEndOfDocument(nil)
        update()
      } else if let text = Addons.taking(field.stringValue)?.back() {
        type(addon: text)
      } else {
        panel.orderOut(nil)
      }
    case #selector(NSResponder.insertTab(_:)):
      if galleryTheme != nil || addonRow != nil {
        toggleGallery()
        return true
      }
      guard matches.indices.contains(selected),
        let text = Addons.of(matches[selected].target)?.enter(matches[selected], from: field.stringValue)
      else { return false }
      type(addon: text)
    case #selector(NSResponder.insertNewline(_:)):
      if !unfold(), matches.indices.contains(selected) { activate(matches[selected], nil) } else if matches.isEmpty, hits.text != field.stringValue, scopeQuery(field.stringValue) != nil, wantsFiles(field.stringValue) { openFirst = true }
    case #selector(NSResponder.moveDown(_:)): select(1)
    case #selector(NSResponder.moveUp(_:)): select(-1)
    default: return false
    }
    return true
  }
  @objc private func showLauncherMenu(_ button: NSButton) {
    let menu = NSMenu()
    let text = field.stringValue
    let active = text.hasPrefix("/") ? 1 : text.hasPrefix("?") ? 2 : 0
    for (index, name) in ["Apps and Commands", "Files    /", "Markdown and HTML    ?"].enumerated()
    {
      let option = menu.addItem(
        withTitle: name, action: #selector(selectScope(_:)), keyEquivalent: "")
      option.tag = index
      option.target = self
      option.state = index == active ? .on : .off
    }
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Foray Settings…", action: #selector(preferencesPressed), keyEquivalent: ","
    ).target = self
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -menu.size.height - 6), in: button)
  }

  @objc private func selectScope(_ item: NSMenuItem) { setScope(item.tag) }
  @objc private func clearQuery() { setScope(nil) }

  private func setScope(_ scope: Int?) {
    var text = field.stringValue
    if text.hasPrefix("/") || text.hasPrefix("?") { text.removeFirst() }
    field.stringValue = scope.map { ["", "/", "?"][$0] + text } ?? ""
    panel.makeFirstResponder(field)
    field.currentEditor()?.moveToEndOfDocument(nil)
    update()
  }
  private func select(_ offset: Int, wrap: Bool = true) {
    guard !matches.isEmpty, !unfold() else { return }
    selected =
      wrap
      ? (selected + offset + matches.count) % matches.count
      : min(matches.count - 1, max(0, selected + offset))
    if selected < first || selected >= first + pageSize {
      first = selected / pageSize * pageSize
      render()
      return
    }
    highlight(bounce: true)
  }
  private func hover(_ row: Int) {
    let index = first + row
    guard matches.indices.contains(index), index != selected, activeMenu == nil else { return }
    selected = index
    highlight()
  }
  @objc private func click(_ b: NSButton) {
    if matches.indices.contains(first + b.tag) { activate(matches[first + b.tag], nil) }
  }
  // MARK: Files by name

  var turnOnFiles: (() -> Void)?
  /// What was found for `text`, and every row of it that may be on screen.
  private var hits: (text: String, scope: Character?, rows: [Command]) = ("", nil, [])
  private var fromDisk = Set<String>()
  /// The list without files, for the text that is typed.
  private var plain = [Command]()
  /// Return was pressed before the files had come.
  private var openFirst = false
  private func scopeQuery(_ text: String) -> String? {
    text.hasPrefix("/") || text.hasPrefix("?") ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces) : nil
  }
  /// Among apps and commands, files come in from the third letter on, or the second Korean syllable, and not below an answer.
  private func wantsFiles(_ text: String) -> Bool {
    guard Files.shared.ready else { return false }
    if let query = scopeQuery(text) { return !Files.spellings(query, layouts: false).isEmpty }
    guard showsApps(text) else { return false }
    let t = text.trimmingCharacters(in: .whitespaces)
    guard t.count > 2 || (t.count == 2 && t.unicodeScalars.allSatisfy { (0xac00...0xd7a3).contains($0.value) }) else { return false }
    return ![copyTargetPrefix, timerTargetPrefix, urlTargetPrefix].contains { plain.first?.target.hasPrefix($0) == true }
  }
  /// Below the five best apps and commands, or below the web search when there are none: what Return does stays the same.
  private func withFiles(_ rows: [Command], _ text: String) -> [Command] {
    guard wantsFiles(text) else { return rows }
    if hits.text != text {  // until the new ones come: those of before that still fit
      let words = (scopeQuery(text) ?? text).lowercased().split(separator: " ")
      let scope = scopeQuery(text) == nil ? nil : text.first
      guard hits.scope == scope, !words.isEmpty else { return rows }
      hits = ("", scope, hits.rows.filter { row in words.allSatisfy { row.target.range(of: $0, options: .caseInsensitive) != nil } })
    }
    if scopeQuery(text) != nil { return hits.rows }
    let known = Set(rows.map(\.target)), files = hits.rows.prefix(40).filter { !known.contains($0.target) }
    let at = rows.first?.target.hasPrefix(searchTargetPrefix) == true ? 1 : min(5, rows.last?.target.hasPrefix(searchTargetPrefix) == true ? rows.count - 1 : rows.count)
    return Array(rows[..<at]) + files + Array(rows[at...])
  }
  private func askFiles(_ text: String) {
    openFirst = false
    guard wantsFiles(text) else { return Files.shared.forget() }
    let documents = text.hasPrefix("?") ? preferences?.documentExtensions ?? Settings.defaultExtensions : nil
    Files.shared.search(scopeQuery(text) ?? text, endings: documents, layouts: preferences?.korean != false) { [weak self] found in
      guard let self, self.renderedQuery == text else { return }
      let hidden = Set((self.preferences?.ignoredFiles ?? []).map { $0.lowercased() })
      var rows = found.filter { !hidden.contains($0.command.name.lowercased()) }
      if let ranking = self.ranking {
        let often = ranking.boosts(mode: "file")
        if rows.contains(where: { often[$0.command.target] != nil }) {
          rows = rows.enumerated().map { ($0, $1, $1.score + 80 * (often[$1.command.target] ?? 0)) }.sorted { ($0.2, $1.0) > ($1.2, $0.0) }.map(\.1)
        }
      }
      let list = rows.map(\.command)
      let same = self.hits.text == text && self.hits.rows.map(\.target) == list.map(\.target)
      self.hits = (text, self.scopeQuery(text) == nil ? nil : text.first, list)
      self.fromDisk = Set(list.map(\.target))
      if !same { self.place(text) }
      if self.openFirst, let row = self.matches.first { self.openFirst = false; self.activate(row, nil) }
    }
  }
  /// Puts the files that came into the list, and keeps the chosen row chosen.
  private func place(_ text: String) {
    let keep = selected > 0 && matches.indices.contains(selected) ? matches[selected] : nil, before = matches.map(\.target)
    matches = withFiles(plain, text)
    selected = keep.flatMap { old in matches.firstIndex { $0.target == old.target && $0.name == old.name } } ?? 0
    first = selected / pageSize * pageSize
    empty.stringValue = "No matches. Try fewer letters or change the search scope."
    empty.isHidden = !matches.isEmpty
    if matches.map(\.target) != before || matches.isEmpty { render() }
  }
  /// The list became ready, or files came and went while the launcher is open.
  func filesChanged() {
    guard panel.isVisible, wantsFiles(field.stringValue) else { return }
    askFiles(field.stringValue)
  }
  /// For tests and pictures.
  var rowsForTests: [Command] { matches }

  private var web: Settings? { preferences }
  /// ":smile" searches emoji. The colon wins over agent and web search words.
  private func emojiQuery(_ text: String) -> String? {
    picking == nil && Actions.shared.on(.emoji) ? Emoji.query(in: text) : nil
  }
  /// "ask why is the sky blue"
  private func askQuery(_ text: String) -> (agent: Agent, question: String)? { picking == nil ? Ask.query(text) : nil }
  private func timerRow(_ text: String) -> Command? { Actions.shared.on(.timers) ? Timers.shared.typedRow(text) : nil }
  /// A timer's label may end in an agent's word ("timer 5m claude"): it stays a timer.
  private func agentIntent(_ text: String) -> (agent: Agent, resume: Bool, rest: String)? {
    guard let found = Foray.agentIntent(text) else { return nil }
    return emojiQuery(text) == nil && timerRow(text) == nil && askQuery(text) == nil ? found : nil
  }
  /// "k ", "kill " or "종료 " opens the process list.
  private func processQuery(_ text: String) -> String? {
    Actions.shared.on(.processes) ? Korean.after(["k", "kill", "종료", "프로세스"], in: text) : nil
  }
  /// "g slack pricing" → "slack pricing" (the prefix is configurable).
  /// Also the suffix form: "slack pricing g".
  private func searchPrefixQuery(_ text: String) -> String? {
    let prefix = (web?.prefixForSearch ?? "g").lowercased()
    guard !prefix.isEmpty, askQuery(text) == nil else { return nil }
    func isPrefix(_ word: Substring) -> Bool {
      (Dubeolsik.keys(String(word)) ?? String(word)).lowercased() == prefix
    }
    if let query = Korean.after(["검색"], in: text) { return query }
    if let space = text.firstIndex(of: " "), isPrefix(text[..<space]) {
      return String(text[text.index(after: space)...]).trimmingCharacters(in: .whitespaces)
    }
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    // "5 lb to g" is a conversion, not a search for "5 lb to".
    if let space = trimmed.lastIndex(of: " "), isPrefix(trimmed[trimmed.index(after: space)...]),
      Calculator.row(text) == nil, emojiQuery(text) == nil, timerRow(text) == nil
    {
      let rest = trimmed[..<space].trimmingCharacters(in: .whitespaces)
      return rest.isEmpty ? nil : rest
    }
    return nil
  }
  /// A real item named exactly like the typed text (e.g. a folder "notes g") keeps ↩;
  /// the suffix action moves to the next row and ⌃↩.
  private func exactMatch(_ text: String) -> Command? {
    let t = text.trimmingCharacters(in: .whitespaces).lowercased()
    return base.search(text, limit: 1).first.flatMap { $0.name.lowercased() == t ? $0 : nil }
  }
  private func webRows(_ query: String, forced: Bool) -> [Command] {
    let engine = engineName(web?.primarySearch ?? "https://www.google.com/search?q={query}")
    return [Command("Search \(engine) for “\(query)”", searchTargetPrefix + query)]
  }
  /// The unscoped list: a timer or an answer first, then typed commands and matches.
  private func appRows(_ text: String) -> [Command] {
    guard !text.isEmpty else { return base.items }
    var lead = Actions.shared.typedRows(text)
    if let answer = Calculator.row(text) { lead.insert(answer, at: 0) }
    if let timer = timerRow(text) { lead.insert(timer, at: 0) }
    var found = base.search(text, limit: 128, learned: ranking?.learned(text) ?? [:])
    if let row = Phrases.row(text) {
      // Something of yours with exactly this name or alias stays first
      let word = text.trimmingCharacters(in: .whitespaces).lowercased()
      let own = found.firstIndex { c in !c.target.hasPrefix(actionTargetPrefix) && ([c.name] + (c.aliases ?? [])).contains { $0.lowercased() == word } }.map { found.remove(at: $0) }
      found.removeAll { $0.target == row.target }
      found = [own, row].compactMap { $0 } + found
    }
    return lead + withWebRows(found, text)
  }
  /// A typed URL leads (after an exact name match); the search fallback trails.
  private func withWebRows(_ results: [Command], _ text: String) -> [Command] {
    var out = results
    if let url = typedURL(text) {
      let row = Command("Open \(text.trimmingCharacters(in: .whitespaces))", urlTargetPrefix + url.absoluteString)
      let exact = out.first.map { $0.name.lowercased() == text.lowercased() } ?? false
      out.insert(row, at: exact ? 1 : 0)
    }
    if web?.webFallback != false {
      out += webRows(text.trimmingCharacters(in: .whitespaces), forced: false)
    }
    return out
  }
  private func openWeb(_ command: Command, _ modifier: NSEvent.ModifierFlags?) {
    let s = web
    defer { panel.orderOut(nil) }
    if command.target.hasPrefix(urlTargetPrefix),
      let url = URL(string: String(command.target.dropFirst(urlTargetPrefix.count)))
    {
      openURL(
        url,
        browser: modifier == .command
          ? s?.commandBrowserID ?? "com.google.Chrome"
          : modifier == .option ? s?.optionBrowserID ?? "com.apple.Safari" : nil)
    } else {
      let query = String(command.target.dropFirst(searchTargetPrefix.count))
      let template =
        modifier == .option
        ? s?.secondarySearch ?? "https://duckduckgo.com/?q={query}"
        : s?.primarySearch ?? "https://www.google.com/search?q={query}"
      guard let url = searchURL(template, query) else { return NSSound.beep() }
      openURL(url, browser: modifier == .command ? s?.commandBrowserID ?? "com.google.Chrome" : nil)
    }
  }
  func type(_ text: String) { field.stringValue = text; update() }
  var panelForTests: NSPanel { panel }
  var firstForTests: Command? { matches.first }
  private var stepped: String?
  /// A volume or brightness changed: the rows that say how far it is are drawn again.
  func levelsChanged() {
    guard panel.isVisible, matches.contains(where: { Controls.shared.level($0.target) != nil }) else { return }
    render()
  }
  func requery() { if panel.isVisible { update() } }
  func refreshProcesses() {
    guard panel.isVisible, processQuery(field.stringValue) != nil else { return }
    let keep = matches.indices.contains(selected) ? matches[selected].target : nil
    update()
    if let keep, let i = matches.firstIndex(where: { $0.target == keep }) {
      selected = i
      first = selected / pageSize * pageSize
      render()
    }
  }
  func replaceProjects(_ items: [Command]) {
    projectCatalog = Catalog(items, matchLayouts: preferences?.korean != false)
    if let ranking { projectCatalog.setBoosts(ranking.boosts(mode: "agent")) }
    if agentIntent(field.stringValue) != nil { update() }
  }
  /// Return (nil), ⌘Return or ⌥Return on a row. Projects and agent rows have
  /// their own meanings; everything else opens normally.
  private func type(addon text: String) {
    field.stringValue = text
    field.currentEditor()?.moveToEndOfDocument(nil)
    update()
  }
  /// More rows arrived: keep the selected one selected.
  func refreshAddons() {
    guard panel.isVisible, Addons.taking(field.stringValue) != nil else { return }
    let keep = matches.indices.contains(selected) && selected > 0 ? matches[selected].target : nil, top = first
    update()
    if let keep, let i = matches.firstIndex(where: { $0.target == keep }) {
      selected = i
      first = min(max(top, i - pageSize + 1), i)
      render()
    }
  }
  private func run(_ addon: Addon, _ command: Command, _ modifier: NSEvent.ModifierFlags?) {
    switch addon.run(command, from: field.stringValue, modifier) {
    case .close(let then):
      panel.orderOut(nil)
      then()
    case .stay: break
    case .redraw: render()
    case .type(let text): type(addon: text)
    case .no: NSSound.beep()
    }
  }
  private func activate(_ command: Command, _ modifier: NSEvent.ModifierFlags?) {
    if let addon = Addons.of(command.target) { return run(addon, command, modifier) }
    if command.target.hasPrefix(copyTargetPrefix) {
      panel.orderOut(nil)
      copyAndPaste(String(command.target.dropFirst(copyTargetPrefix.count)), paste: modifier != .command)
      return
    }
    if command.target.hasPrefix(askTargetPrefix) {
      panel.orderOut(nil)
      Ask.run(command.target, go: modifier == .command)
      return
    }
    if command.target.hasPrefix(snippetTargetPrefix), modifier == .command {
      panel.orderOut(nil)
      if let text = Snippets.text(command.target) { copyAndPaste(text, paste: false) }
      return
    }
    if command.target.hasPrefix(timerTargetPrefix) {
      panel.orderOut(nil)
      Timers.shared.run(command.target)
      return
    }
    if command.target.hasPrefix(processTargetPrefix) {
      Processes.shared.kill(command.target, force: modifier == .command)
      // Stay open so several processes can be ended in a row.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
        Processes.shared.refresh()
        self?.update()
      }
      return
    }
    if command.target.hasPrefix(urlTargetPrefix) || command.target.hasPrefix(searchTargetPrefix) {
      openWeb(command, modifier)
      return
    }
    if let picking, command.target.hasPrefix(agentTargetPrefix),
      let agent = agents.first(where: { agentTargetPrefix + $0.alias == command.target })
    {
      launch(agent, modifier == .command ? .continueLast : modifier == .option ? .resume : .new,
        in: picking.project)
      return
    }
    guard isProject(command) else {
      if modifier == .command, fromDisk.contains(command.target), let url = command.url {
        panel.orderOut(nil)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        ranking?.record(target: command.target, query: "", mode: "file")
        return
      }
      open(command)
      return
    }
    if let prefix = agentIntent(field.stringValue) {
      let start: AgentStart =
        modifier == .command ? .continueLast
        : modifier == .option || prefix.resume ? .resume : .new
      launch(prefix.agent, start, in: command)
      return
    }
    switch modifier {
    case .command?:
      if let tab = WindowIndex.shared.ghosttyTab(in: command.target) {
        panel.orderOut(nil)
        WindowIndex.shared.activate(tab.target)
        return
      }
      if let ranking {
        ranking.record(target: command.target, query: field.stringValue)
        base.setBoost(command.target, ranking.boost(command.target))
      }
      openGhostty(in: command.target, typing: nil)
      panel.orderOut(nil)
    case .option?:
      guard Companions.ghostty else { return NSSound.beep() }
      picking = (command, field.stringValue)
      field.stringValue = ""
      update()
    default: open(command)
    }
  }
  /// ⌃↩: always run the typed agent alias or search, skipping an exact-name item.
  private func forceSuffixAction() {
    let text = field.stringValue
    if let intent = agentIntent(text), picking == nil {
      guard let project = matches.first(where: { isProject($0) }) else { return NSSound.beep() }
      launch(intent.agent, intent.resume ? .resume : .new, in: project)
    } else if let query = searchPrefixQuery(text), !query.isEmpty {
      openWeb(webRows(query, forced: true)[0], nil)
    } else if !text.isEmpty {
      openWeb(webRows(text.trimmingCharacters(in: .whitespaces), forced: true)[0], nil)
    }
  }
  private func launch(_ agent: Agent, _ start: AgentStart, in project: Command) {
    let query = picking?.query ?? agentIntent(field.stringValue)?.rest ?? ""
    picking = nil
    panel.orderOut(nil)  // First: Ghostty can be slow to answer.
    // Before the claim, so a launch into the ready session counts too.
    if let ranking {
      ranking.record(target: project.target, query: query, mode: "agent")
      projectCatalog.setBoost(project.target, ranking.boost(project.target, mode: "agent"))
      ranking.record(
        target: agentTargetPrefix + agent.alias, query: "", mode: "picker:" + project.target)
    }
    if start == .new, SpareAgent.shared.claim(alias: agent.alias, directory: project.target) { return }
    openGhostty(in: project.target, typing: agent.command(start))
  }
  private var footerHint: String? {
    guard matches.indices.contains(selected) else { return nil }
    let target = matches[selected].target
    if target.hasPrefix(themeTargetPrefix) { return gallery == nil ? "⇥ Preview · ↩ Use Theme" : "↑↓ Next · ⇥ Close · ↩ Use Theme" }
    if let addon = Addons.of(target) { return addon.hint(matches[selected], gallery: addonGallery) }
    if Controls.steps(target) { return "esc Close · ↩ " + (target.hasSuffix("up") ? "Up" : "Down") }
    if target.hasPrefix(processTargetPrefix) { return "↩ Quit · ⌘↩ Force Quit" }
    if target.hasPrefix(meetingTargetPrefix) { return Meetings.shared.detail(target) == "Join" ? "↩ Join" : "↩ Open Calendar" }
    if target.hasPrefix(snippetTargetPrefix) { return "↩ Paste · ⌘↩ Copy" }
    if target.hasPrefix(askTargetPrefix) { return "↩ Ask · ⌘↩ Ask and Go There" }
    if target.hasPrefix(copyTargetPrefix) { return "↩ Paste · ⌘↩ Copy" }
    let s = web
    if target.hasPrefix(urlTargetPrefix) {
      return "↩ Open · ⌘↩ \(browserName(s?.commandBrowserID ?? "com.google.Chrome")) · ⌥↩ \(browserName(s?.optionBrowserID ?? "com.apple.Safari"))"
    }
    if target.hasPrefix(searchTargetPrefix) {
      return "↩ Search · ⌘↩ \(browserName(s?.commandBrowserID ?? "com.google.Chrome")) · ⌥↩ \(engineName(s?.secondarySearch ?? "https://duckduckgo.com/?q={query}"))"
    }
    if picking != nil { return "↩ New · ⌘↩ Continue · ⌥↩ Resume" }
    if !isProject(matches[selected]) {
      if let intent = agentIntent(typed) { return "↩ Open · ⌃↩ \(intent.resume ? intent.agent.resume : intent.agent.alias)" }
      if searchPrefixQuery(typed) != nil { return "↩ Open · ⌃↩ Search" }
      if fromDisk.contains(target) { return "↩ Open · ⌘↩ Show in Finder" }
      return nil
    }
    if let prefix = agentIntent(typed) {
      return prefix.resume ? "↩ Resume · ⌘↩ Continue" : "↩ New · ⌘↩ Continue · ⌥↩ Resume"
    }
    return "↩ Finder · ⌘↩ Terminal" + (Companions.ghostty ? " · ⌥↩ Agent" : "")
  }
  /// `here` brings the window to this display. App shortcuts pass false: their windows stay where they
  /// are, or open where the app remembers them.
  func open(_ command: Command, here: Bool = true) {
    if let addon = Addons.of(command.target) { return run(addon, command, nil) }
    if command.target == Updates.target { return newsPressed() }
    if command.target == Files.offer {
      turnOnFiles?()
      return update()
    }
    if command.target == FirstRun.target {
      panel.orderOut(nil)
      return FirstRun.show()
    }
    if command.target.hasPrefix(meetingTargetPrefix) {
      panel.orderOut(nil)
      return Meetings.shared.open(command.target)
    }
    if command.target.hasPrefix(snippetTargetPrefix) {
      panel.orderOut(nil)
      guard let text = Snippets.text(command.target) else { Record.note("snippet: a hotkey for one that is gone"); return NSSound.beep() }
      copyAndPaste(text, paste: true)
      if let ranking { ranking.record(target: command.target, query: field.stringValue) }
      return
    }
    if command.target.hasPrefix(themeTargetPrefix) {
      keepTheme?(String(command.target.dropFirst(themeTargetPrefix.count)))
      return
    }
    if command.target.hasPrefix(actionTargetPrefix) {
      let id = String(command.target.dropFirst(actionTargetPrefix.count))
      if let words = Addons.all.lazy.compactMap({ $0.types(id) }).first {
        if !panel.isVisible { toggle() }
        return type(addon: words)
      }
    }
    if command.target.hasPrefix(actionTargetPrefix) {
      // Louder, brighter: again and again. The row says how far it is.
      let again = Controls.steps(command.target) && panel.isVisible
      if !again { panel.orderOut(nil) }
      Actions.shared.run(command.target)
      if again, stepped == command.target { return }  // one use, however many presses
      stepped = again ? command.target : nil
      if let ranking { ranking.record(target: command.target, query: field.stringValue) }
      return
    }
    if command.target.hasPrefix(tabTargetPrefix) {
      panel.orderOut(nil)
      WindowIndex.shared.activate(command.target)
      if let ranking { ranking.record(target: command.target, query: field.stringValue) }
      return
    }
    if command.target == settingsTarget {
      preferencesPressed()
      return
    }
    if command.template, let prefix = command.aliases?.first {
      if !panel.isVisible { toggle() }
      field.stringValue = prefix + " "
      field.currentEditor()?.moveToEndOfDocument(nil)
      update()
      return
    }
    guard let url = command.url else {
      NSSound.beep()
      return
    }
    let text = field.stringValue
    let learns = !text.hasPrefix("/") && !text.hasPrefix("?") && picking == nil && agentIntent(text) == nil
    let file = fromDisk.contains(command.target) && !plain.contains { $0.target == command.target }
    let screen = !here ? nil : panel.isVisible ? panel.screen : pointerScreen()
    panel.orderOut(nil)  // Gone at once, however long the app takes.
    OpenHere.open(url, on: screen) { [weak self] opened in
      guard opened else {
        NSSound.beep()
        if file { Record.note("files: one that was listed would not open"); Files.shared.gone(command.target) }
        return
      }
      if file { self?.ranking?.record(target: command.target, query: "", mode: "file"); return }
      guard let self, learns, let ranking = self.ranking else { return }
      ranking.record(target: command.target, query: text)
      self.base.setBoost(command.target, ranking.boost(command.target))
    }
  }
  private func update() {
    let text = field.stringValue
    typing = text
    defer { typing = nil }
    renderedQuery = text
    for addon in Addons.all where !addon.takes(text) { addon.left() }
    selected = 0
    first = 0
    scrollDelta = 0
    clear.isHidden = text.isEmpty
    // Reserve a generous grab area without covering the field editor.
    let width = fieldWidth
    if field.frame.width != width { field.frame.size.width = width }
    var loading = false, searching = false
    if wantsFiles(text), scopeQuery(text) != nil {
      plain = []
      matches = withFiles([], text)
      searching = true
    } else if let scope = text.first, scope == "/" || scope == "?" {
      if let index = scoped[scope] {
        matches = index.search(
          String(text.dropFirst()).trimmingCharacters(in: .whitespaces), limit: 128)
        if Files.shared.state == .off, scopeQuery(text) != "" { matches.append(Command("Find any file in your home folder by name", Files.offer)) }
      } else {
        loading = true
        matches = []
        if pending.insert(scope).inserted {
          let stamp = epoch
          DispatchQueue.global(qos: .userInitiated).async { [folders, preferences] in
            let index = Catalog(
              files(
                in: folders, documents: scope == "?",
                extensions: preferences?.documentExtensions ?? Settings.defaultExtensions,
                ignoring: preferences?.ignoredFiles ?? []),
              matchLayouts: preferences?.korean != false)
            DispatchQueue.main.async {
              guard stamp == self.epoch else { return }
              self.scoped[scope] = index
              self.pending.remove(scope)
              if self.panel.isVisible && self.field.stringValue.first == scope { self.update() }
            }
          }
        }
      }
    } else if let picking {
      var rows = Catalog(agentRows)
      if let ranking { rows.setBoosts(ranking.boosts(mode: "picker:" + picking.project.target)) }
      matches = text.isEmpty ? rows.byUsage : rows.search(text, limit: 128)
    } else if let asked = askQuery(text) {
      matches = Ask.rows(asked)
    } else if let prefix = agentIntent(text) {
      matches =
        prefix.rest.isEmpty
        ? projectCatalog.byUsage
        : projectCatalog.search(
          prefix.rest, limit: 128, learned: ranking?.learned(prefix.rest, mode: "agent") ?? [:])
      if let exact = exactMatch(text), !isProject(exact) { matches.insert(exact, at: 0) }
    } else if let query = emojiQuery(text) {
      if Emoji.ready({ [weak self] in
        guard let self, self.emojiQuery(self.field.stringValue) != nil else { return }
        self.update()
      }) { matches = Emoji.search(query, layouts: preferences?.korean != false) } else { (matches, loading) = ([], true) }
    } else if let addon = Addons.taking(text) {
      (matches, searching) = addon.rows(text)
    } else if let query = processQuery(text) {
      Processes.shared.refresh()
      let rows = Processes.shared.rows
      matches = query.isEmpty ? rows : Catalog(rows).search(query, limit: 128)
      if rows.isEmpty { loading = true }
    } else if let query = themeQuery(text) {
      matches = query.isEmpty ? Self.themeRows : Catalog(Self.themeRows).search(query, limit: 8)
    } else if let query = searchPrefixQuery(text) {
      matches = query.isEmpty ? [] : webRows(query, forced: true)
      if let exact = exactMatch(text) { matches.insert(exact, at: 0) }
    } else {
      plain = appRows(text)
      matches = withFiles(plain, text)
    }
    empty.stringValue =
      askQuery(text) != nil ? "Type your question." : searching && scopeQuery(text) != nil ? "Looking…" : searching ? Addons.taking(text)?.waiting ?? "Looking…" : loading ? (processQuery(text) != nil ? "Reading processes…" : emojiQuery(text) != nil ? "Reading emoji…" : "Reading folders…") : "No matches. Try fewer letters or change the search scope."
    empty.isHidden = !matches.isEmpty
    if themeQuery(text) == "" { selected = matches.firstIndex { $0.target == themeTargetPrefix + Theme.chosen.id } ?? 0 }
    if let start = Addons.taking(text)?.start(text) { selected = matches.firstIndex { $0.target == start } ?? 0 }
    if addonGallery, addonRow == nil, !matches.isEmpty || Addons.taking(text) == nil { addonGallery = false }
    render()
    askFiles(text)
  }
  private func render() {
    // Keep the search field at a fixed screen coordinate when narrowing the list.
    let text = typed
    let fileScope = text.hasPrefix("/") || text.hasPrefix("?")
    let folded = folded, visible = folded ? 0 : min(pageSize, max(0, matches.count - first))
    // Headers are decoration. They never enter the result or shortcut indices.
    let boundary = (preferences?.commands.count ?? 0) + 1
    let prefix = agentIntent(text)
    let split =
      text.isEmpty && picking == nil && first < boundary && first + visible > boundary
    var providerTitle = Addons.taking(text)?.title(text)
    if emojiQuery(text) != nil { providerTitle = "Emoji" }
    if let asked = askQuery(text) { providerTitle = "Ask \(asked.agent.label) · you stay here, it answers in Ghostty" }
    let title =
      picking.map { "Open \($0.project.name) with" }
      ?? prefix.map { "\($0.resume ? $0.agent.resume : $0.agent.alias) · choose a project" }
      ?? (themeQuery(text) != nil ? "Themes" : searchPrefixQuery(text) != nil ? "Web search" : nil)
      ?? providerTitle
      ?? (processQuery(text) != nil ? "Processes · busiest first" : nil)
      ?? (fileScope
        ? (text.hasPrefix("/") ? "Files" : "Documents")
        : text.isEmpty ? (first < boundary ? "Commands" : "Applications") : "Results")
    // Clear leaves out a heading that only says "Results"
    let bare = Theme.current.glass && title == "Results", lead: CGFloat = bare ? 10 : 36
    let height = folded ? 56 : CGFloat(98 + 38 * (visible == 0 ? 2 : visible) + (split ? 36 : 0)) + lead
    let delta = height - panel.frame.height
    if delta != 0 {
      for v in anchored { v.frame.origin.y += delta }
      empty.frame.origin.y = 72
    }
    if foot.isHidden != folded {
      for v in [foot, rule] as [NSView] { v.isHidden = folded }
      panel.invalidateShadow()
    }
    if sections[0].isHidden != (folded || bare) { sections[0].isHidden = folded || bare }
    if sections[0].stringValue != title { sections[0].stringValue = title }
    if sections[0].frame.origin.y != height - 86 { sections[0].frame.origin.y = height - 86 }
    if sections[1].isHidden == split { sections[1].isHidden = !split }
    if split {
      sections[1].stringValue = "Applications"
      sections[1].frame.origin.y = height - 122 - CGFloat(boundary - first) * 38
    }
    for (i, b) in buttons.enumerated() {
      if b.isHidden != (i >= visible) { b.isHidden = i >= visible }
      if i >= visible { continue }
      let y = height - 94 - lead - CGFloat(i * 38) - (split && first + i >= boundary ? 36 : 0)
      if b.frame.origin.y != y { b.frame.origin.y = y }
      let item = matches[first + i]
      let agentApp =
        item.target.hasPrefix(agentTargetPrefix)
        ? agents.first { agentTargetPrefix + $0.alias == item.target }?.app
        : item.target.hasPrefix(settingsPanePrefix) ? settingsPaneIcon(item.target)
        : item.target.hasPrefix(processTargetPrefix) ? Processes.shared.app(item.target)
        : item.target.hasPrefix(tabTargetPrefix)
          ? WindowIndex.shared.appPath(for: item.target)
          : item.target.hasPrefix(actionTargetPrefix + "spotify") ? "/Applications/Spotify.app"
          : prefix?.agent.app
      b.show(item, fileScope: fileScope, query: emojiQuery(text) ?? text, iconApp: agentApp, place: fromDisk.contains(item.target) && !plain.contains { $0.target == item.target } ? Files.place(item.target) : nil)
    }
    // Last, because AppKit lays everything out as part of it
    if delta != 0 {
      if panel.isVisible { rememberMove() }
      var rect = panel.frame
      rect.origin.y -= delta
      rect.size.height = height
      if panel.isVisible, let screen = panel.screen {
        rect.origin = placement.origin(
          display: screen.launcherDisplay, visible: screen.visibleFrame, size: rect.size)
      }
      panel.setFrame(rect, display: false)
      lastOrigin = panel.frame.origin
    }
    highlight()
  }
  /// "theme" lists the themes. Moving through them tries each one at once; Return keeps it.
  private func themeQuery(_ text: String) -> String? {
    Korean.typed(text, ["theme", "themes", "테마"]) ? "" : Korean.after(["theme", "테마"], in: text)
  }
  private static var themeRows: [Command] { Theme.all.map { Command($0.name + "  ·  " + $0.line, themeTargetPrefix + $0.id, aliases: [$0.id]) } }
  var keepTheme: ((String) -> Void)?
  private func tryTheme() {
    let row = panel.isVisible && matches.indices.contains(selected) ? matches[selected].target : ""
    Theme.try(row.hasPrefix(themeTargetPrefix) ? String(row.dropFirst(themeTargetPrefix.count)) : nil)
    if !addonGallery { Addons.all.forEach { $0.selected(row) } }
  }
  private var galleryTheme: Theme? {
    guard matches.indices.contains(selected), matches[selected].target.hasPrefix(themeTargetPrefix) else { return nil }
    return Theme.named(String(matches[selected].target.dropFirst(themeTargetPrefix.count)))
  }
  /// An add-on's row that has a preview.
  private var addonRow: (addon: Addon, target: String, height: CGFloat)? {
    guard matches.indices.contains(selected), let addon = Addons.of(matches[selected].target) else { return nil }
    return addon.gallery(matches[selected].target).map { (addon, matches[selected].target, $0) }
  }
  private func followAddon() {
    guard addonGallery, panel.isVisible, let screen = panel.screen else { return }
    guard let row = addonRow else { return Addons.all.forEach { $0.selected(nil) } }  // nothing matches
    makeRoom(row.height, on: screen)
    row.addon.preview(row.target, under: panel.frame)
  }
  /// Move up only as far as the gallery needs. This isn't a place the person chose, so it isn't remembered.
  private func makeRoom(_ height: CGFloat, on screen: NSScreen) {
    let room = screen.visibleFrame, lowest = min(room.maxY - panel.frame.height - 8, room.minY + 8 + ThemeGallery.gap + height)
    guard panel.frame.minY < lowest else { return }
    panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: lowest))
    lastOrigin = panel.frame.origin
  }
  /// Tab on a theme: everything it looks like, under the launcher. Tab or Escape closes it again.
  func toggleGallery() {
    if addonGallery || addonRow != nil {
      addonGallery.toggle()
      first = addonGallery ? selected : selected / pageSize * pageSize
      render()
      if !addonGallery, panel.isVisible, let screen = panel.screen { position(on: screen) }
      return
    }
    if gallery != nil { return closeGallery() }
    guard galleryTheme != nil else { return }
    gallery = ThemeGallery()
    first = selected
    render()
  }
  private func closeGallery() {
    guard let open = gallery else { return }
    gallery = nil
    open.close()
    first = selected / pageSize * pageSize
    render()
    if panel.isVisible, let screen = panel.screen { position(on: screen) }
  }
  private func followGallery() {
    guard let gallery else { return }
    guard let theme = galleryTheme else { return closeGallery() }
    guard panel.isVisible, let screen = panel.screen else { return }
    let room = screen.visibleFrame, size = ThemeGallery.fit(theme, room: room.height - panel.frame.height - 16)
    makeRoom(size.height, on: screen)
    gallery.show(theme, under: panel, size)
  }
  /// The keyboard stays in the search field, so VoiceOver has to be told which row is selected.
  private var announced = ""
  private func announce(_ row: Int) {
    guard panel.isVisible, NSWorkspace.shared.isVoiceOverEnabled else { return }
    let words = buttons.indices.contains(row) && !buttons[row].isHidden ? buttons[row].spoken : matches.isEmpty ? empty.stringValue : ""
    guard words != announced else { return }
    announced = words
    if !words.isEmpty {
      NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
  }
  private func highlight(bounce: Bool = false) {
    defer {
      news.fit(beside: footer)
      followGallery()
      followAddon()
    }
    tryTheme()
    if selected > matches.count - 30, let addon = Addons.taking(typed) {
      DispatchQueue.main.async { addon.more() }
    }
    let position = selected - first
    lens.isHidden =
      matches.isEmpty || foot.isHidden || !buttons.indices.contains(position) || !buttons[position].usesLens
    if !lens.isHidden {
      lens.place(buttons[position].frame, bounce: bounce && preferences?.animations != false)
    }
    for (i, b) in buttons.enumerated() where !b.isHidden { b.select(first + i == selected) }
    announce(position)
    if actions.isEnabled == matches.isEmpty { actions.isEnabled = !matches.isEmpty }
    let bare = matches.isEmpty || settingsRejected
    if enter.isHidden != bare { enter.isHidden = bare }
    let hint = settingsRejected || matches.isEmpty ? nil : footerHint
    let says = settingsRejected ? "rejected" : hint ?? (matches.isEmpty ? "esc Hide" : "↩ " + matches[selected].primaryAction)
    if says == footed { return }
    footed = says
    if settingsRejected {
      footer.show(says, KeyHints.plain("Settings rejected · Using last valid setup"))
      return
    }
    if let hint {
      footer.show(says, KeyHints.text(hint))
      footer.setAccessibilityLabel(KeyHints.spoken(hint))
    } else {
      footer.show(says, KeyHints.text(says))
    }
  }
  // Exercise the actual field editor without changing the input source,
  // sending global keystrokes or launching an application.
  func probeComposition() -> Bool {
    guard panel.isKeyWindow, let editor = field.currentEditor() as? NSTextView else { return false }
    let moved = panel.frame.offsetBy(dx: 12, dy: -12)
    panel.setFrameOrigin(moved.origin)
    select(1)
    guard selected == 1, matches[selected].name == "Slack",
      !buttons[1].usesLens || (!lens.isHidden && lens.frame == buttons[1].frame)
    else { return false }
    let original = base
    let added = Catalog([Command("OpenLogi", "/Applications/OpenLogi.app")] + base.items)
    replaceApps(added)
    guard matches[selected].name == "Slack" else { return false }
    editor.insertText("openlogic", replacementRange: NSRange(location: 0, length: 0))
    replaceApps(original)
    guard matches.isEmpty else { return false }
    replaceApps(added)
    guard editor.string == "openlogic", matches.first?.target == "/Applications/OpenLogi.app"
    else { return false }
    replaceApps(original)
    for text in ["ㄴ", "니", "님", "님ㅊ", "님차", "한글"] {
      editor.setMarkedText(
        text, selectedRange: NSRange(location: text.utf16.count, length: 0),
        replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
      guard editor.hasMarkedText(), field.stringValue == text, selected == 0,
        !buttons[0].usesLens || (!lens.isHidden && lens.frame == buttons[0].frame),
        matches.first?.name == (text == "한글" ? "한글" : "Slack")
      else { return false }
    }
    editor.insertText("slack", replacementRange: editor.markedRange())
    guard matches.first?.name == "Slack" else { return false }
    open(Command("Search", "https://example.org/?q={query}", aliases: ["gh"]))
    guard field.stringValue == "gh ", editor.string == "gh " else { return false }
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    guard !panel.isVisible else { return false }
    toggle()
    return panel.isKeyWindow && field.stringValue.isEmpty && matches.first?.name == "Other"
      && panel.frame.origin == moved.origin
  }

  func probe() {
    var samples = [UInt64]()
    var submitted = [UInt64]()
    func step() {
      panel.orderOut(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { measure() }
    }
    func measure() {
      let start = DispatchTime.now().uptimeNanoseconds
      toggle()
      submitted.append(DispatchTime.now().uptimeNanoseconds - start)
      panel.displayIfNeeded()
      samples.append(DispatchTime.now().uptimeNanoseconds - start)
      if samples.count < 50 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { step() }
      } else {
        samples.sort()
        submitted.sort()
        print(
          "50 warm shows through focus request, ms p50/p95/max",
          [25, 47, 49].map { Double(submitted[$0]) / 1e6 })
        print(
          "50 warm shows through displayIfNeeded, ms p50/p95/max",
          [25, 47, 49].map { Double(samples[$0]) / 1e6 }, "key", panel.isKeyWindow)
        NSApp.terminate(nil)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { step() }
  }
}

extension Palette {
  /// For Shots: the launcher with this typed, over a dark or pale desktop, without showing it.
  func picture(typing text: String, _ look: NSAppearance.Name) -> CGImage? {
    guard let view = panel.contentView else { return nil }
    panel.appearance = NSAppearance(named: look)
    type(text)
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    view.layoutSubtreeIfNeeded()
    let size = view.bounds.size
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    let out = NSImage(size: size, flipped: false) { rect in
      NSColor(white: look == .darkAqua ? 0.12 : 0.86, alpha: 1).setFill()
      rect.fill()
      rep.draw(in: rect)
      return true
    }
    var rect = NSRect(origin: .zero, size: NSSize(width: size.width * 2, height: size.height * 2))
    return out.cgImage(forProposedRect: &rect, context: nil, hints: nil)
  }
}

extension Palette {
  /// `Foray --shot-live <theme> <folder>`: the real glass exists only on a display. Shows the launcher there for a moment
  /// over made-up windows, on the display you are not using if there are two. Takes no keyboard and no clicks.
  func livePictures(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let used = pointerScreen(), let screen = NSScreen.screens.first(where: { $0 != used }) ?? NSScreen.main else { return }
    let area = NSRect(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20, width: 850, height: 560)
    let back = NSPanel(contentRect: area, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let board = NSImageView(frame: NSRect(origin: .zero, size: area.size))
    board.imageScaling = .scaleAxesIndependently
    (back.contentView, back.level, back.ignoresMouseEvents, panel.ignoresMouseEvents) = (board, .floating, true, true)
    func desk(_ kind: String) -> NSImage {
      NSImage(size: area.size, flipped: false) { r in
        if kind == "folds", let p = SceneView.picture(.clear, { var s = SceneState(); (s.size, s.time) = (area.size, 6); return s }()) {
          NSGraphicsContext.current?.cgContext.draw(p, in: r)
          return true
        }
        let night = kind == "code"
        (night ? NSColor(white: 0.09, alpha: 1) : .white).setFill()
        r.fill()
        for i in 0..<34 {
          let words = String(repeating: "Everything on your Mac, a few letters away. ", count: 4) as NSString
          let colours: [NSColor] = night ? [.systemGreen, .white, .systemOrange, .systemPink] : [.black, .black, .systemBlue, .darkGray]
          words.draw(at: NSPoint(x: 14 + i % 3 * 18, y: i * 17), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: i % 5 == 0 ? .bold : .regular), .foregroundColor: colours[i % 4]])
        }
        return true
      }
    }
    back.orderFrontRegardless()
    defer { panel.orderOut(nil); back.orderOut(nil) }
    // How long the launcher itself needs. What the window server adds isn't in it.
    func timed(_ name: String, _ before: () -> Void, _ act: () -> Void) {
      var ms = [Double]()
      for _ in 0..<60 {
        before()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let start = DispatchTime.now().uptimeNanoseconds
        act()
        panel.displayIfNeeded()
        CATransaction.flush()
        ms.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
      }
      ms.sort()
      print(String(format: "%@ %@: %.2f ms, 95%% under %.2f", Theme.current.name, name, ms[30], ms[56]))
    }
    panel.setFrameTopLeftPoint(NSPoint(x: area.minX + 50, y: area.maxY - 40))
    timed("opens", { panel.orderOut(nil); type("") }, { panel.orderFrontRegardless() })
    timed("first letter", { type("") }, { type("c") })
    timed("next letter", { type("c") }, { type("ca") })
    for (mode, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      for kind in ["folds", "page", "code"] {
        board.image = desk(kind)
        for (name, text) in [("field", ""), ("list", "cal")] {
          panel.appearance = NSAppearance(named: look)
          type(text)
          panel.setFrameTopLeftPoint(NSPoint(x: area.minX + 50, y: area.maxY - 40))
          panel.orderFrontRegardless()
          RunLoop.main.run(until: Date().addingTimeInterval(0.45))
          let task = Process()
          task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
          let top = (NSScreen.screens.first?.frame.maxY ?? 0) - area.maxY
          task.arguments = ["-x", "-R\(Int(area.minX)),\(Int(top)),\(Int(area.width)),\(Int(area.height))", folder.appendingPathComponent("live-\(mode)-\(kind)-\(name).png").path]
          try task.run()
          task.waitUntilExit()
        }
      }
    }
  }
}
