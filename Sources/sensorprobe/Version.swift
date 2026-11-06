// sensorprobe version — build info for the running executable.
// Deliberately not __DATE__/__TIME__: they do not update on incremental builds.
import Foundation

import CryptoKit

/// Shared between `help` and the unknown-command error path.
let commandList = """
commands:
  info       hardware and OS identity
  smc        list all SMC keys
  hid        list HID temperature sensors
  ioreport   SoC power via Energy Model (--channels: per-channel watts)
  battery    battery telemetry
  dump       export all sources as JSON (--out <file.json>)
  load       generate test load (load <cpu|gpu> <seconds>)
  live       print Sampler summary every 2 s (live [seconds])
  watch      print SMC key values every second (watch <KEY...>)
  diff       keys changed >3 between two dumps (<idle.json> <load.json>)
  version    build info of this executable
  help       show this help
"""

/// Prints the executable's absolute path, modification time (local timezone),
/// the first 12 hex digits of its SHA-256, and the running architecture.
func printVersionInfo() {
    let url = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    print("executable: \(url.path)")

    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    if let modified = attributes?[.modificationDate] as? Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"   // DateFormatter uses the local timezone
        print("modified: \(formatter.string(from: modified))")
    } else {
        print("modified: --")
    }

    if let data = try? Data(contentsOf: url) {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        print("sha256: \(digest.prefix(12))")
    } else {
        print("sha256: --")
    }

    #if arch(arm64)
    print("arch: arm64")
    #elseif arch(x86_64)
    print("arch: x86_64")
    #endif
}
