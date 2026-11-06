// sensorprobe watch — print SMC key values once per second (T0.9).
import Foundation

import SensorCore

func runWatch(_ keys: [String]) {
    guard !keys.isEmpty else {
        print("usage: sensorprobe watch <KEY...>")
        exit(1)
    }
    guard let client = SMCClient() else {
        print("SMC unavailable")
        exit(1)
    }

    // Unbuffered stdout: `watch` is long-running and often piped/redirected.
    setbuf(stdout, nil)

    let clock = DateFormatter()
    clock.dateFormat = "HH:mm:ss"
    while true {
        var parts = [clock.string(from: Date())]
        for key in keys {
            let value = client.read(key)?.value
            parts.append("\(key)=\(value.map { String(format: "%.2f", $0) } ?? "--")")
        }
        print(parts.joined(separator: "  "))
        Thread.sleep(forTimeInterval: 1)
    }
}
