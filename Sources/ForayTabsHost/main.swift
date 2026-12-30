import Foundation

// Firefox native messaging host for the Foray Tabs extension.
// stdin: length-prefixed JSON snapshots from Firefox → written atomically to
// firefox-tabs.json, which Foray watches. Foray writes a tab id to
// firefox-activate; this host forwards it to Firefox. Idle: blocked reads only.
let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("Foray", isDirectory: true)
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let snapshot = dir.appendingPathComponent("firefox-tabs.json")
let command = dir.appendingPathComponent("firefox-activate")
let out = FileHandle.standardOutput
let writeLock = NSLock()

func send(_ object: [String: Any]) {
  guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
  var length = UInt32(data.count).littleEndian
  writeLock.lock()
  out.write(Data(bytes: &length, count: 4))
  out.write(data)
  writeLock.unlock()
}

// Watch the command file's directory; Foray replaces the file atomically.
FileManager.default.createFile(atPath: command.path, contents: nil)
let fd = open(dir.path, O_EVTONLY)
let watcher = DispatchSource.makeFileSystemObjectSource(
  fileDescriptor: fd, eventMask: [.write, .rename], queue: .global(qos: .userInitiated))
var lastCommand = ""
watcher.setEventHandler {
  guard let text = try? String(contentsOf: command, encoding: .utf8), text != lastCommand else { return }
  lastCommand = text
  let parts = text.split(separator: " ")  // "<tab id> <nonce>"
  if let id = parts.first.flatMap({ Int($0) }) { send(["activate": id]) }
}
watcher.resume()

let input = FileHandle.standardInput
while true {
  let header = input.readData(ofLength: 4)
  guard header.count == 4 else { break }  // Firefox closed the port
  let length = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
  guard length > 0, length < 64 << 20 else { break }
  let body = input.readData(ofLength: length)
  guard body.count == length else { break }
  try? body.write(to: snapshot, options: .atomic)
}
try? FileManager.default.removeItem(at: snapshot)  // Firefox quit: no stale tabs
exit(0)
