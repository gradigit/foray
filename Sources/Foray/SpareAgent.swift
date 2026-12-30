import AppKit
import Catalog

/// One pre-started Claude (the first Claude among the agent words, in ~/ai-temp, if that folder exists) in a Ghostty window parked off-screen, so
/// starting it there shows a ready session at once instead of waiting ~1–1.6 s for Claude Code to start.
///
/// Created after 10 s without keyboard or mouse input (checked every 15 s); focus is handed back
/// to whatever had it, including the exact Ghostty terminal. Parked as a 90×48 window clamped into the bottom-left corner of the
/// leftmost display, behind LiquidBar's taskbar; its tab is named "QuickHUD spare", which LiquidBar
/// skips. Claiming moves and resizes it next to your current Ghostty window, clears the name and
/// focuses it (~50 ms). Costs one idle Claude Code process (~300 MB) while it waits.
final class SpareAgent {
    static let shared = SpareAgent()
    /// Foray used to be called QuickHUD. LiquidBar and THUD skip these tabs by this name, so it stays.
    static let title = "QuickHUD spare"
    var agent: Agent?
    var directory = NSHomeDirectory() + "/ai-temp"
    var enabled: Bool { Actions.shared.on(.warmAgent) && Companions.ghostty && agent != nil }
    /// How many ready sessions to keep (Settings: warmAgentCount, default 1). A replacement starts
    /// as soon as you close the window you were given (⌘W), not only after 10 s idle.
    var poolSize = 1
    private struct Spare {
        let terminal: String, window: String, tab: String, title: String
    }
    private var spares: [Spare] = []
    private var creating = false
    /// Watches the window handed out last; when it closes, refill at once.
    private var observer: AXObserver?
    private var observedPid: pid_t = 0

    // Raw Apple Events, not NSAppleScript: running a script inside Foray makes macOS load its malware
    // rules here and keep them, 12 MB (found 2026-12-24).
    private static let allTabs = AE.all("Gtab", of: AE.all("Gwnd"))
    private static let frontTerminal = AE.prop("GTfT", of: AE.prop("GWsT", of: AE.prop("GFWn", of: AE.app)))

    private func reveal(_ s: Spare) {
        AE.set(ghostty, AE.prop("GTno", of: AE.id("Gtab", s.tab, of: AE.id("Gwnd", s.window))), to: NSAppleEventDescriptor(string: ""))
        AE.command(ghostty, "Ghst", "Fcus", AE.id("Gtrm", s.terminal))
    }
    private func focusedTerminal() -> String? { AE.get(ghostty, AE.prop("ID  ", of: Self.frontTerminal))?.stringValue }
    /// A list of lists of strings, one per window.
    private func perWindow(_ object: NSAppleEventDescriptor) -> [[String]]? {
        func list(_ d: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
            guard d.descriptorType == AE.code("list") else { return [d] }
            return d.numberOfItems > 0 ? (1...d.numberOfItems).compactMap { d.atIndex($0) } : []
        }
        return AE.get(ghostty, object).map { list($0).map { list($0).map { $0.stringValue ?? "" } } }
    }
    private var timer: Timer?
    private let ghostty = "com.mitchellh.ghostty"

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.fillIfIdle() }
        timer?.tolerance = 3
        adoptExisting()
    }

    /// After a Foray restart, reuse a spare that is still parked.
    private func adoptExisting() {
        guard running() != nil, let windows = AE.get(ghostty, AE.prop("ID  ", of: AE.all("Gwnd"))),
              let tabs = perWindow(AE.prop("ID  ", of: Self.allTabs)), let names = perWindow(AE.prop("pnam", of: Self.allTabs)),
              windows.numberOfItems == tabs.count, tabs.map(\.count) == names.map(\.count) else { return }
        for (w, row) in tabs.enumerated() {
            guard let window = windows.atIndex(w + 1)?.stringValue else { continue }
            for (t, tab) in row.enumerated() where names[w][t].contains(Self.title) {
                let terminal = AE.prop("GTfT", of: AE.id("Gtab", tab, of: AE.id("Gwnd", window)))
                guard let id = AE.get(ghostty, AE.prop("ID  ", of: terminal))?.stringValue else { continue }
                spares.append(Spare(terminal: id, window: window, tab: tab, title: names[w][t]))
            }
        }
    }

    private func running() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: ghostty).first
    }

    /// Refill right away (after the window you were given closes): the closing window already
    /// changes the screen, so the new spare's brief appearance hides in that moment.
    private func refillNow() {
        guard enabled, !creating, spares.count < poolSize, FileManager.default.fileExists(atPath: directory),
              let app = running(), AXIsProcessTrusted() else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let focused = front == app ? focusedTerminal() : nil
        create(pid: app.processIdentifier) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if let focused, !focused.isEmpty {
                    AE.command(self?.ghostty ?? "", "Ghst", "Fcus", AE.id("Gtrm", focused))
                } else if let front, front != app {
                    front.activate(options: [])
                }
            }
        }
    }

    /// Terminals handed out; when one disappears, its window was closed.
    private var claimed: Set<String> = []

    private func watchClose(terminal: String, pid: pid_t) {
        claimed.insert(terminal)
        guard observer == nil || observedPid != pid else { return }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let me = Unmanaged<SpareAgent>.fromOpaque(refcon).takeUnretainedValue()
            me.somethingClosed()
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        // App level: Ghostty's per-window destroyed notification does not arrive reliably.
        AXObserverAddNotification(created, AXUIElementCreateApplication(pid),
                                  kAXUIElementDestroyedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
        observer = created
        observedPid = pid
    }

    private var checkPending = false
    private func somethingClosed() {
        guard !claimed.isEmpty, !checkPending else { return }
        checkPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            checkPending = false
            guard let all = AE.get(ghostty, AE.prop("ID  ", of: AE.all("Gtrm"))) else { return }
            let live = Set(all.numberOfItems > 0 ? (1...all.numberOfItems).compactMap { all.atIndex($0)?.stringValue } : [])
            let gone = claimed.subtracting(live)
            guard !gone.isEmpty else { return }
            claimed.subtract(gone)
            refillNow()
        }
    }

    private func fillIfIdle() {
        guard enabled, !creating, spares.count < poolSize, FileManager.default.fileExists(atPath: directory),
              let app = running(), AXIsProcessTrusted(),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 10
        else { return }
        // Remember what had focus; the new window can take it for a moment.
        let front = NSWorkspace.shared.frontmostApplication
        let focused = front == app ? focusedTerminal() : nil
        create(pid: app.processIdentifier) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if let focused, !focused.isEmpty {
                    AE.command(self?.ghostty ?? "", "Ghst", "Fcus", AE.id("Gtrm", focused))
                } else if let front, front != app {
                    front.activate(options: [])
                }
            }
        }
    }

    /// Testing: create now, ignoring idle and frontmost checks.
    func createForTesting() -> String? {
        guard let app = running() else { return nil }
        let before = spares.count
        create(pid: app.processIdentifier) {}
        let end = Date().addingTimeInterval(5)
        while spares.count == before, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return spares.count > before ? spares.last?.terminal : nil
    }
    var newestTerminalForTesting: String? { spares.last?.terminal }
    var parkedFrameForTesting: CGRect? {
        guard let app = running(), let title = spares.last?.title, let w = spareWindow(pid: app.processIdentifier, title: title) else { return nil }
        var pos: CFTypeRef?, size: CFTypeRef?
        AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &pos)
        AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &size)
        var p = CGPoint.zero, s = CGSize.zero
        if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &p) }
        if let size { AXValueGetValue(size as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }

    /// `made` runs on the main thread once the window exists (or Ghostty refused).
    private func create(pid: pid_t, made: @escaping () -> Void) {
        let title = "\(Self.title) \(UUID().uuidString.prefix(4))"
        creating = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            // Rare, and it needs Ghostty's configuration record: left to a helper that takes its memory with it.
            let ids = osascript("""
                on run argv
                  with timeout of 2 seconds
                    tell application id "com.mitchellh.ghostty"
                      set cfg to new surface configuration
                      set initial working directory of cfg to item 1 of argv
                      set initial input of cfg to (item 2 of argv) & return
                      set w to new window with configuration cfg
                      set t to selected tab of w
                      set name override of t to item 3 of argv
                      return (id of focused terminal of t) & " " & (id of w) & " " & (id of t)
                    end tell
                  end timeout
                end run
                """, [directory, agent?.startCommand ?? "", title])?.split(separator: " ").map(String.init) ?? []
            DispatchQueue.main.async { [self] in
                creating = false
                if ids.count == 3 {
                    spares.append(Spare(terminal: ids[0], window: ids[1], tab: ids[2], title: title))
                    // The title updates a moment later; then shrink and park the window.
                    for delay in [0, 0.15, 0.4, 0.9, 1.8] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.park(pid: pid, title: title) }
                    }
                }
                made()
            }
        }
    }

    private func spareWindow(pid: pid_t, title wanted: String) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        return (value as? [AXUIElement])?.first { window in
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return (title as? String)?.contains(wanted) == true
        }
    }

    private func park(pid: pid_t, title: String) {
        guard let w = spareWindow(pid: pid, title: title) else { return }
        var size = CGSize(width: 100, height: 100)      // Ghostty's minimum: it won't resize it back
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
        // Bottom-left corner of the lowest-left display, all but a sliver past the edges; macOS keeps
        // a few points on screen, which LiquidBar's bottom taskbar covers.
        guard let main = NSScreen.screens.first?.frame else { return }
        guard let corner = NSScreen.screens.min(by: { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) })
        else { return }
        // Two steps: macOS only clamps a move toward a corner correctly from inside the display.
        var inside = CGPoint(x: corner.frame.minX, y: main.maxY - corner.frame.minY - 100)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &inside)!)
        var p = CGPoint(x: corner.frame.minX - 2_000, y: main.maxY - corner.frame.minY + 2_000)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
        if ProcessInfo.processInfo.environment["QH_SPARE_DEBUG"] != nil {
            fputs("park inside=\(inside) far=\(p) now=\(String(describing: parkedFrameForTesting))\n", stderr)
        }
    }

    /// Shows the spare for `alias` in `directory` if one is ready. False means launch normally.
    func claim(alias wanted: String, directory dir: String) -> Bool {
        guard enabled, wanted == agent?.alias,
              (dir as NSString).standardizingPath == (directory as NSString).standardizingPath,
              let app = running()
        else { return false }
        // Oldest first; drop any that were closed by hand.
        while let spare = spares.first {
            spares.removeFirst()
            guard let w = spareWindow(pid: app.processIdentifier, title: spare.title) else { continue }
            var frame = targetFrame(pid: app.processIdentifier)
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &frame.size)!)
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &frame.origin)!)
            reveal(spare)
            watchClose(terminal: spare.terminal, pid: app.processIdentifier)
            return true
        }
        return false
    }

    /// Next to your front Ghostty window (offset like a new window), else centred under the pointer.
    private func targetFrame(pid: pid_t) -> CGRect {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        for w in (value as? [AXUIElement]) ?? [] {
            var title: CFTypeRef?, pos: CFTypeRef?, size: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &title)
            guard (title as? String)?.contains(Self.title) != true,
                  AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &pos) == .success,
                  AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &size) == .success
            else { continue }
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(pos as! AXValue, .cgPoint, &p)
            AXValueGetValue(size as! AXValue, .cgSize, &s)
            if s.width > 300 && s.height > 200 { return CGRect(origin: CGPoint(x: p.x + 28, y: p.y + 28), size: s) }
        }
        let mouse = NSEvent.mouseLocation
        guard let main = NSScreen.screens.first?.frame, let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.screens.first
        else { return .zero }
        let v = screen.visibleFrame
        let size = CGSize(width: min(1100, v.width * 0.7), height: min(720, v.height * 0.7))
        // AX uses top-left origin from the primary display.
        return CGRect(x: v.midX - size.width / 2, y: main.maxY - v.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}

/// Runs a script in its own short-lived process and returns what it says, or nil if it failed.
@discardableResult func osascript(_ source: String, _ arguments: [String] = []) -> String? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", source] + arguments
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return p.terminationStatus == 0 ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
}
