import AppKit
import Catalog
import Darwin

/// `Foray --bench-keys <theme> [folder]`: what opening, typing and moving cost, on screen, with your own list. Takes no
/// keyboard. Instructions are the figure to compare: other programs change the time, not the work. With a folder it also
/// keeps the pixels of many searches, so two builds can be compared.
extension Palette {
  private static func counted() -> (instructions: UInt64, cpu: UInt64) {
    var r = rusage_info_v4()
    withUnsafeMutablePointer(to: &r) { p in
      p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return (r.ri_instructions, clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
  }
  static let benchWords = [
    "c", "ca", "cal", "cale", "calen", "s", "sy", "sys", "syst", "t", "te", "ter", "gohstty", "5 km to mi", "한", "g slack", "zzzz", "theme", "x.com", "Finder",
  ]

  func benchKeys(_ folder: URL?) throws {
    guard let used = pointerScreen(), let screen = ProcessInfo.processInfo.environment["FORAY_SCALE"].flatMap(Double.init).map({ k in NSScreen.screens.first { $0.backingScaleFactor == k } }) ?? NSScreen.screens.first(where: { $0 != used }) ?? NSScreen.main else { return }
    setlinebuf(stdout)
    let panel = panelForTests, words = Self.benchWords
    panel.ignoresMouseEvents = true
    let corner = NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 560)
    let keys = NSTextView(), pause = ProcessInfo.processInfo.environment["FORAY_PAUSE"].flatMap(Double.init) ?? 0.03  // a fast typist needs 60 ms
    func finish() {
      panel.contentView?.layoutSubtreeIfNeeded()
      panel.displayIfNeeded()
      CATransaction.flush()
    }
    func rest(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    // Typed through the field's own editor, as keys are. The panel need not have the keyboard for that.
    let mode = ProcessInfo.processInfo.environment["FORAY_MODE"] ?? ""  // "sp " times letters inside that mode
    func type(_ word: String) {
      let text = mode + word
      guard let editor = panel.firstResponder as? NSTextView else { return self.type(text) }
      let all = NSRange(location: 0, length: (editor.string as NSString).length), old = editor.string
      if text.hasPrefix(old), !old.isEmpty { editor.insertText(String(text.dropFirst(old.count)), replacementRange: NSRange(location: all.length, length: 0)) }
      else { editor.insertText(text, replacementRange: all) }
    }
    self.type("")
    panel.setFrameTopLeftPoint(corner)
    panel.orderFrontRegardless()
    panel.makeFirstResponder(panel.contentView.flatMap { v in
      func find(_ v: NSView) -> NSView? { (v as? NSTextField)?.isEditable == true ? v : v.subviews.lazy.compactMap(find).first }
      return find(v)
    })
    print("editor", panel.firstResponder is NSTextView)
    for w in words + words { type(w); finish(); rest(0.03) }  // icons arrive
    func run(_ name: String, _ n: Int, _ before: (Int) -> Void, _ act: (Int) -> Void) {
      var wall = [Double](), cpu = [Double](), work = [Double]()
      for i in 0..<n {
        before(i)
        finish()
        rest(pause)
        let a = Self.counted(), t = DispatchTime.now().uptimeNanoseconds
        act(i)
        finish()
        let e = DispatchTime.now().uptimeNanoseconds, b = Self.counted()
        wall.append(Double(e - t) / 1e6)
        cpu.append(Double(b.cpu - a.cpu) / 1e3)
        work.append(Double(b.instructions - a.instructions) / 1e6)
      }
      for i in [0, 1, 2] { if i == 0 { wall.sort() } else if i == 1 { cpu.sort() } else { work.sort() } }
      print(String(format: "%@ %@ M instructions %6.2f | cpu ms %5.2f, 95%% %5.2f | wall ms %5.2f, 95%% %5.2f",
        Theme.current.name, name.padding(toLength: 14, withPad: " ", startingAt: 0), work[n / 2], cpu[n / 2] / 1e3, cpu[n * 19 / 20] / 1e3, wall[n / 2], wall[n * 19 / 20]))
    }
    run("opens", 120, { _ in panel.orderOut(nil); type("") }, { _ in panel.orderFrontRegardless() })
    run("first letter", 160, { _ in type("") }, { type(["c", "s", "t", "f"][$0 % 4]) })
    run("next letter", 160, { type(["c", "s", "t", "ca"][$0 % 4]) }, { type(["ca", "sa", "te", "cal"][$0 % 4]) })
    run("back to field", 160, { type(["c", "s", "t", "f"][$0 % 4]) }, { _ in type("") })
    type("s")
    run("arrow", 160, { _ in }, { _ in _ = self.control(NSTextField(), textView: keys, doCommandBy: #selector(NSResponder.moveDown(_:))) })
    if let folder {
      // Photographed from the display over a plain ground: off screen, macOS draws layers differently
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let area = NSRect(x: corner.x - 10, y: corner.y - 500, width: 770, height: 510)
      let back = NSPanel(contentRect: area, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
      (back.level, back.ignoresMouseEvents, back.colorSpace) = (.floating, true, .sRGB)
      panel.makeFirstResponder(nil)  // no blinking cursor
      for look in [NSAppearance.Name.darkAqua, .aqua] {
        back.backgroundColor = NSColor(white: look == .aqua ? 0.86 : 0.12, alpha: 1)
        back.orderFrontRegardless()
        panel.appearance = NSAppearance(named: look)
        panel.orderFrontRegardless()
        for (i, w) in ([""] + words).enumerated() {
          self.type(w)
          rest(0.25)
          let task = Process()
          task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
          let top = (NSScreen.screens.first?.frame.maxY ?? 0) - area.maxY
          task.arguments = ["-x", "-R\(Int(area.minX)),\(Int(top)),\(Int(area.width)),\(Int(area.height))", folder.appendingPathComponent("\(look == .aqua ? "light" : "dark")-\(i).png").path]
          try task.run()
          task.waitUntilExit()
        }
      }
      back.orderOut(nil)
    }
    if let seconds = ProcessInfo.processInfo.environment["FORAY_LOOP"].flatMap(Double.init) {  // for `sample`
      let end = Date().addingTimeInterval(seconds)
      var i = 0
      let loop = ProcessInfo.processInfo.environment["FORAY_WORDS"]?.components(separatedBy: ",") ?? Array(words.prefix(12))
      while Date() < end {
        let w = loop[i % loop.count]
        if w == "down" { _ = control(NSTextField(), textView: keys, doCommandBy: #selector(NSResponder.moveDown(_:))) } else { type(w) }
        finish()
        i += 1
      }
      print("loop", i)
    }
    panel.orderOut(nil)
  }
}
