// sensorprobe — CLI probe tool. Subcommands arrive in tasks T0.5-T0.9.
import Foundation

import SensorCore

let arguments = Array(CommandLine.arguments.dropFirst())

/// Formats raw bytes as space-separated hex.
func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

func formatValue(_ value: Double?) -> String {
    guard let value else { return "-" }
    return value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
}

switch arguments.first {
case "help":
    print(commandList)
case "version":
    printVersionInfo()
case "load":
    runLoad(Array(arguments.dropFirst()))
case "live":
    runLive(Array(arguments.dropFirst()))
case "dump":
    runDump(Array(arguments.dropFirst()))
case "watch":
    runWatch(Array(arguments.dropFirst()))
case "diff":
    runDiff(Array(arguments.dropFirst()))
case "info":
    let m = MachineInfo.current
    print("hw.model:       \(m.hwModel)")
    print("cpu:            \(m.cpuBrand)")
    print("apple silicon:  \(m.isAppleSilicon ? "yes" : "no")")
    print("ncpu:           \(m.ncpu)")
    print("perf cores:     \(m.perfCoreCount.map(String.init(describing:)) ?? "--")")
    print("macOS:          \(m.macosVersion)")
case "smc":
    guard let client = SMCClient() else {
        print("SMC unavailable")
        break
    }
    let keys = client.allKeys()
    print("SMC keys: \(keys.count)")
    for key in keys {
        if let reading = client.read(key) {
            print("\(key)  \(reading.type)  \(reading.bytes.count)  \(hex(reading.bytes))  \(formatValue(reading.value))")
        } else {
            print("\(key)  ----  -  -  -")   // exists but not readable
        }
    }
case "ioreport":
    guard let source = IOReportEnergySource() else {
        print("IOReport unavailable")
        break
    }
    _ = source.sampleWatts()   // baseline
    if arguments.contains("--channels") {
        // Sample for 2 seconds, then list active channels, loudest first.
        Thread.sleep(forTimeInterval: 2)
        guard let sample = source.sampleWatts() else {
            print("no sample")
            break
        }
        for ch in sample.channels.filter({ $0.watts > 0.01 }).sorted(by: { $0.watts > $1.watts }) {
            print("\(ch.group) | \(ch.name) | \(ch.unit) | \(String(format: "%.3f", ch.watts))")
        }
    } else {
        for _ in 0 ..< 5 {
            Thread.sleep(forTimeInterval: 1)
            if let sample = source.sampleWatts() {
                func watts(_ w: Double?) -> String { w.map { String(format: "%.2f", $0) } ?? "--" }
                print("CPU \(watts(sample.cpu)) W  GPU \(watts(sample.gpu)) W  ANE \(watts(sample.ane)) W  (\(sample.channels.count) channels)")
            } else {
                print("no sample")
            }
        }
    }
case "hid":
    let temps = HIDThermalSource.read()
    print("\(temps.count) sensors")
    for sensor in temps.sorted(by: { $0.name < $1.name }) {
        print("\(sensor.name)  \(String(format: "%.2f", sensor.celsius))")
    }
case "battery":
    guard let b = BatteryTelemetrySource.read() else {
        print("no battery")
        break
    }
    func telemetry(_ value: Double, present: Bool) -> String {
        present ? String(format: "%.2f W", value) : "--"
    }
    if !b.batteryInstalled {
        print("no physical battery (telemetry only)")
        print("SystemLoad:     \(telemetry(b.systemLoadW, present: b.hasTelemetry))")
        print("SystemPowerIn:  \(telemetry(b.systemPowerInW, present: b.hasTelemetry))")
        break
    }
    print("SystemLoad:     \(telemetry(b.systemLoadW, present: b.hasTelemetry))")
    print("SystemPowerIn:  \(telemetry(b.systemPowerInW, present: b.hasTelemetry))")
    print(String(format: "Voltage:        %.2f V", b.voltageV))
    print(String(format: "Amperage:       %.2f A (%@)", b.amperageA, b.chargeState.rawValue))
    print("ExternalConnected: \(b.externalConnected ? "yes" : "no")")
case nil:
    // No arguments: keep the smoke-probe output from T0.1/T0.2.
    guard let client = SMCClient() else {
        print("sensorprobe ok")
        print("SMC unavailable")
        break
    }
    print("sensorprobe ok")
    print("SMC keys: \(client.allKeys().count)")
    if let fnum = client.read("FNum") {
        print("FNum  \(fnum.type)  size=\(fnum.bytes.count)  bytes=[\(hex(fnum.bytes))]")
    } else {
        print("FNum unavailable")
    }
default:
    print("unknown command: \(arguments[0])")
    print(commandList)
    exit(1)
}
