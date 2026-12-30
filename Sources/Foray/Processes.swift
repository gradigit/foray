import AppKit
import Catalog
import Darwin

// "k " lists your apps and processes with memory and CPU, read only while that
// mode is open: one libproc pass, then a second 0.5 s later for CPU %.
let processTargetPrefix = "foray-proc:"

final class Processes {
  static let shared = Processes()
  private(set) var rows = [Command]()
  private var details = [Int32: String]()
  private var paths = [Int32: String]()
  /// The app behind a row, for its icon.
  func app(_ target: String) -> String? { Int32(target.dropFirst(processTargetPrefix.count)).flatMap { paths[$0] } }
  private var stamp = Date.distantPast
  private var busy = false
  var changed: (() -> Void)?

  func detail(_ target: String) -> String? {
    Int32(target.dropFirst(processTargetPrefix.count)).flatMap { details[$0] }
  }

  private struct Sample { let pid: Int32; let name: String; let memory: UInt64; let cpu: UInt64 }

  private static func sample() -> [Sample] {
    let uid = getuid()
    var pids = [Int32](repeating: 0, count: 4096)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
    var out = [Sample]()
    for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
      var info = proc_bsdinfo()
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
        info.pbi_uid == uid
      else { continue }
      var usage = rusage_info_v2()
      let ok = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
      }
      guard ok == 0 else { continue }
      var name = [CChar](repeating: 0, count: 256)
      proc_name(pid, &name, UInt32(name.count))
      out.append(
        Sample(
          pid: pid, name: String(cString: name), memory: usage.ri_phys_footprint,
          cpu: usage.ri_user_time + usage.ri_system_time))
    }
    return out
  }

  /// Rereads when the mode opens (at most every 2 s).
  func refresh() {
    guard !busy, Date().timeIntervalSince(stamp) > 2 else { return }
    busy = true
    DispatchQueue.global(qos: .userInitiated).async {
      let first = Self.sample()
      let apps = Dictionary(
        NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
      DispatchQueue.main.async { self.publish(first, nil, apps) }
      usleep(500_000)
      let second = Self.sample()
      DispatchQueue.main.async {
        self.publish(second, first, apps)
        self.busy = false
        self.stamp = Date()
      }
    }
  }

  private func publish(_ now: [Sample], _ before: [Sample]?, _ apps: [Int32: NSRunningApplication]) {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    let previous = Dictionary((before ?? []).map { ($0.pid, $0.cpu) }, uniquingKeysWith: { a, _ in a })
    var scored = [(Command, Double, UInt64)]()
    details.removeAll()
    paths = apps.compactMapValues { $0.bundleURL?.path }
    for s in now where s.pid != getpid() {
      let app = apps[s.pid]
      let name = app?.localizedName ?? s.name
      guard !name.isEmpty else { continue }
      var cpu = 0.0
      if let p = previous[s.pid], s.cpu >= p {
        let ns = Double(s.cpu - p) * Double(timebase.numer) / Double(timebase.denom)
        cpu = ns / 5e6  // percent of one core over 0.5 s
      }
      let mb = Double(s.memory) / 1_048_576
      let mem = mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
      details[s.pid] = before == nil ? mem : String(format: "%@ · %.0f%%", mem, cpu)
      let label = app != nil ? name : "\(name) (\(s.pid))"
      scored.append((Command(label, processTargetPrefix + String(s.pid)), cpu, s.memory))
    }
    // Busiest first: CPU, then memory.
    rows = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 > $1.2 }.map(\.0)
    changed?()
  }

  /// ↩ quits (apps) or sends SIGTERM; ⌘↩ force quits (SIGKILL).
  func kill(_ target: String, force: Bool) {
    guard let pid = Int32(target.dropFirst(processTargetPrefix.count)) else { return }
    if let app = NSRunningApplication(processIdentifier: pid) {
      _ = force ? app.forceTerminate() : app.terminate()
    } else {
      Darwin.kill(pid, force ? SIGKILL : SIGTERM)
    }
    stamp = .distantPast
  }
}
