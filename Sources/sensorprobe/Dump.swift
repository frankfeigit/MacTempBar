// sensorprobe dump — merged JSON export of all sensor sources (T0.9).
// The same format is consumed by `sensorprobe diff` and (T2.8) the app.
import Foundation

import SensorCore

struct DumpSMCValue: Codable {
    let key: String
    let type: String
    let size: Int
    let hex: String
    let value: Double?      // nil = unreadable key or unsupported type
}

struct DumpHIDSensor: Codable {
    let name: String
    let celsius: Double
}

struct DumpIOReportChannel: Codable {
    let group: String
    let name: String
    let unit: String
    let watts: Double
}

struct DumpIOReport: Codable {
    let cpuW: Double?
    let gpuW: Double?
    let aneW: Double?
    let channels: [DumpIOReportChannel]
}

struct DumpBattery: Codable {
    let batteryInstalled: Bool
    let hasTelemetry: Bool
    let systemLoadW: Double
    let systemPowerInW: Double
    let voltageV: Double
    let amperageA: Double
    let externalConnected: Bool
    let chargeState: String
}

struct ProbeDump: Codable {
    let timestamp: String
    let machine: MachineInfo
    let smc: [DumpSMCValue]
    let hid: [DumpHIDSensor]
    let ioreport: DumpIOReport?     // nil on Intel or when the library is unavailable
    let battery: DumpBattery?       // nil when there is no AppleSmartBattery service
}

func runDump(_ args: [String]) {
    guard let outIndex = args.firstIndex(of: "--out"), outIndex + 1 < args.count else {
        print("usage: sensorprobe dump --out <file.json>")
        exit(1)
    }
    let outPath = args[outIndex + 1]

    var smc: [DumpSMCValue] = []
    if let client = SMCClient() {
        for key in client.allKeys() {
            if let reading = client.read(key) {
                smc.append(.init(key: key, type: reading.type, size: reading.bytes.count,
                                 hex: hex(reading.bytes), value: reading.value))
            } else {
                smc.append(.init(key: key, type: "", size: 0, hex: "", value: nil))
            }
        }
    }

    var ioreport: DumpIOReport?
    if let source = IOReportEnergySource() {
        _ = source.sampleWatts()               // baseline
        Thread.sleep(forTimeInterval: 2)       // fixed 2-second window (T0.9)
        if let sample = source.sampleWatts() {
            ioreport = .init(
                cpuW: sample.cpu, gpuW: sample.gpu, aneW: sample.ane,
                channels: sample.channels.map {
                    .init(group: $0.group, name: $0.name, unit: $0.unit, watts: $0.watts)
                }
            )
        }
    }

    let battery = BatteryTelemetrySource.read().map {
        DumpBattery(batteryInstalled: $0.batteryInstalled, hasTelemetry: $0.hasTelemetry,
                    systemLoadW: $0.systemLoadW, systemPowerInW: $0.systemPowerInW,
                    voltageV: $0.voltageV, amperageA: $0.amperageA,
                    externalConnected: $0.externalConnected, chargeState: $0.chargeState.rawValue)
    }

    let dump = ProbeDump(
        timestamp: ISO8601DateFormatter().string(from: Date()),
        machine: MachineInfo.current,
        smc: smc,
        hid: HIDThermalSource.read().map { .init(name: $0.name, celsius: $0.celsius) },
        ioreport: ioreport,
        battery: battery
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
        try encoder.encode(dump).write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath)")
    } catch {
        print("cannot write \(outPath): \(error)")
        exit(1)
    }
}
