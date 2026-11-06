// sensorprobe dump — merged JSON export of all sensor sources (T0.9).
// Collection and format live in SensorCore's Diagnostics (T2.8), shared
// with the app; `sensorprobe diff` consumes the same JSON.
import Foundation

import SensorCore

func runDump(_ args: [String]) {
    guard let outIndex = args.firstIndex(of: "--out"), outIndex + 1 < args.count else {
        print("usage: sensorprobe dump --out <file.json>")
        exit(1)
    }
    let outPath = args[outIndex + 1]
    let dump = Diagnostics.collect(appVersion: nil, recentSnapshots: nil)
    do {
        try Diagnostics.encodeJSON(dump).write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath)")
    } catch {
        print("cannot write \(outPath): \(error)")
        exit(1)
    }
}
