// sensorprobe diff — keys that changed between two dumps (T0.9).
// Lists temperature keys (`T` prefix), power keys (`P` prefix) and HID
// sensors whose value moved by more than 3, largest change first.
import Foundation

import SensorCore

private struct DiffRow {
    let name: String
    let idle: Double
    let load: Double
    var delta: Double { load - idle }
}

private func loadDump(at path: String) -> ProbeDump {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let dump = try? JSONDecoder().decode(ProbeDump.self, from: data) else {
        print("cannot read dump: \(path)")
        exit(1)
    }
    return dump
}

/// Decoded SMC values whose key starts with `prefix`.
private func smcValues(_ dump: ProbeDump, prefix: Character) -> [String: Double] {
    var values: [String: Double] = [:]
    for entry in dump.smc {
        guard entry.key.first == prefix, let value = entry.value else { continue }
        values[entry.key] = value
    }
    return values
}

/// HID readings collapsed per name (duplicates -> group max, AGENTS.md rule).
private func hidValues(_ dump: ProbeDump) -> [String: Double] {
    var values: [String: Double] = [:]
    for sensor in dump.hid {
        values[sensor.name] = max(values[sensor.name] ?? -.infinity, sensor.celsius)
    }
    return values
}

private func collectRows(from idle: [String: Double], to load: [String: Double],
                         label: (String) -> String, into rows: inout [DiffRow]) {
    for name in Set(idle.keys).intersection(load.keys) {
        let (before, after) = (idle[name]!, load[name]!)
        if abs(after - before) > 3 {
            rows.append(.init(name: label(name), idle: before, load: after))
        }
    }
}

func runDiff(_ args: [String]) {
    guard args.count == 2 else {
        print("usage: sensorprobe diff <idle.json> <load.json>")
        exit(1)
    }
    let idle = loadDump(at: args[0])
    let load = loadDump(at: args[1])

    var rows: [DiffRow] = []
    collectRows(from: smcValues(idle, prefix: "T"), to: smcValues(load, prefix: "T"),
                label: { $0 }, into: &rows)
    collectRows(from: smcValues(idle, prefix: "P"), to: smcValues(load, prefix: "P"),
                label: { $0 }, into: &rows)
    collectRows(from: hidValues(idle), to: hidValues(load),
                label: { "HID \($0)" }, into: &rows)

    for row in rows.sorted(by: { abs($0.delta) > abs($1.delta) }) {
        print(String(format: "%-16@  %8.2f  %8.2f  %@%.2f",
                     row.name as NSString, row.idle, row.load, row.delta >= 0 ? "+" : "", row.delta))
    }
    print("\(rows.count) changed (idle: \(idle.timestamp), load: \(load.timestamp))")
}
