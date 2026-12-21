import Foundation
import Darwin

// Debug trace to <user dir>/log/kx-trace.log, on only when that log dir holds a
// file named "trace-on". Uses pre-encoded POSIX C paths so the disabled hot path
// performs zero Swift String allocations and zero Foundation/ObjC bridging.
enum Trace {
  private static var flagPathC: [CChar]?
  private static var logPathStr: String?
  private static let maxBytes: UInt64 = 5 * 1024 * 1024

  static var dir: String? {
    didSet {
      if let d = dir {
        flagPathC = (d + "/trace-on").utf8CString.map { $0 }
        logPathStr = d + "/kx-trace.log"
      } else {
        flagPathC = nil
        logPathStr = nil
      }
    }
  }

  static var isEnabled: Bool {
    guard let flag = flagPathC else { return false }
    return flag.withUnsafeBufferPointer { ptr in
      guard let base = ptr.baseAddress else { return false }
      return access(base, F_OK) == 0
    }
  }

  static func log(_ s: @autoclosure () -> String) {
    guard isEnabled, let p = logPathStr else { return }
    let line = "\(Date()) \(s())\n"
    if let h = FileHandle(forWritingAtPath: p) {
      let size = h.seekToEndOfFile()
      if size > maxBytes {
        try? h.truncate(atOffset: 0)
        h.seekToEndOfFile()
      }
      if let data = line.data(using: .utf8) { h.write(data) }
      try? h.close()
    } else {
      try? line.write(toFile: p, atomically: false, encoding: .utf8)
    }
  }
}
