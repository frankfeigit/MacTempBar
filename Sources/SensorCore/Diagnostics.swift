import Foundation

// MARK: - Dump JSON format (T0.9; shared by sensorprobe and the app since T2.8)

public struct DumpSMCValue: Codable {
    public let key: String
    public let type: String
    public let size: Int
    public let hex: String
    /// nil = unreadable key or unsupported type.
    public let value: Double?

    public init(key: String, type: String, size: Int, hex: String, value: Double?) {
        self.key = key; self.type = type; self.size = size; self.hex = hex; self.value = value
    }
}

public struct DumpHIDSensor: Codable {
    public let name: String
    public let celsius: Double

    public init(name: String, celsius: Double) { self.name = name; self.celsius = celsius }
}

public struct DumpIOReportChannel: Codable {
    public let group: String
    public let name: String
    public let unit: String
    public let watts: Double

    public init(group: String, name: String, unit: String, watts: Double) {
        self.group = group; self.name = name; self.unit = unit; self.watts = watts
    }
}

public struct DumpIOReport: Codable {
    public let cpuW: Double?
    public let gpuW: Double?
    public let aneW: Double?
    public let channels: [DumpIOReportChannel]

    public init(cpuW: Double?, gpuW: Double?, aneW: Double?, channels: [DumpIOReportChannel]) {
        self.cpuW = cpuW; self.gpuW = gpuW; self.aneW = aneW; self.channels = channels
    }
}

public struct DumpBattery: Codable {
    public let batteryInstalled: Bool
    public let hasTelemetry: Bool
    public let systemLoadW: Double
    public let systemPowerInW: Double
    public let voltageV: Double
    public let amperageA: Double
    public let externalConnected: Bool
    public let chargeState: String

    public init(batteryInstalled: Bool, hasTelemetry: Bool, systemLoadW: Double,
                systemPowerInW: Double, voltageV: Double, amperageA: Double,
                externalConnected: Bool, chargeState: String) {
        self.batteryInstalled = batteryInstalled; self.hasTelemetry = hasTelemetry
        self.systemLoadW = systemLoadW; self.systemPowerInW = systemPowerInW
        self.voltageV = voltageV; self.amperageA = amperageA
        self.externalConnected = externalConnected; self.chargeState = chargeState
    }
}

/// Full probe dump JSON. The three T2.8 fields are always encoded (explicit
/// `null` when absent); dumps written before T2.8 still decode (fields
/// optional on the way in).
public struct ProbeDump: Codable {
    public let timestamp: String
    public let machine: MachineInfo
    public let smc: [DumpSMCValue]
    public let hid: [DumpHIDSensor]
    /// nil on Intel or when the library is unavailable.
    public let ioreport: DumpIOReport?
    /// nil when there is no AppleSmartBattery service.
    public let battery: DumpBattery?
    public let appVersion: String?
    /// Matched profile id, `null` when no profile matched.
    public let matchedProfileId: String?
    /// Recent snapshots (app export only; `null` from sensorprobe).
    public let recentSnapshots: [Snapshot]?

    enum CodingKeys: String, CodingKey {
        case timestamp, machine, smc, hid, ioreport, battery
        case appVersion, matchedProfileId, recentSnapshots
    }

    public init(timestamp: String, machine: MachineInfo, smc: [DumpSMCValue],
                hid: [DumpHIDSensor], ioreport: DumpIOReport?, battery: DumpBattery?,
                appVersion: String?, matchedProfileId: String?, recentSnapshots: [Snapshot]?) {
        self.timestamp = timestamp; self.machine = machine; self.smc = smc; self.hid = hid
        self.ioreport = ioreport; self.battery = battery
        self.appVersion = appVersion; self.matchedProfileId = matchedProfileId
        self.recentSnapshots = recentSnapshots
    }

    /// T2.8 fields always present; `encode` (not `encodeIfPresent`) on an
    /// optional writes `null` instead of dropping the key.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(machine, forKey: .machine)
        try c.encode(smc, forKey: .smc)
        try c.encode(hid, forKey: .hid)
        try c.encodeIfPresent(ioreport, forKey: .ioreport)
        try c.encodeIfPresent(battery, forKey: .battery)
        try c.encode(appVersion, forKey: .appVersion)
        try c.encode(matchedProfileId, forKey: .matchedProfileId)
        try c.encode(recentSnapshots, forKey: .recentSnapshots)
    }
}

/// One-shot collection of every sensor source for `sensorprobe dump` and
/// the app's diagnostics export (T2.8).
public enum Diagnostics {
    /// Collects one dump from all sources. Blocks ~2 s (fixed IOReport
    /// sampling window, T0.9). Touches C-layer global state: callers must
    /// guarantee exclusive access — the Sampler actor does.
    public static func collect(appVersion: String?, recentSnapshots: [Snapshot]?) -> ProbeDump {
        ProbeDump(timestamp: ISO8601DateFormatter().string(from: Date()),
                  machine: .current,
                  smc: smcValues(),
                  hid: HIDThermalSource.read().map { DumpHIDSensor(name: $0.name, celsius: $0.celsius) },
                  ioreport: ioreportDump(),
                  battery: batteryDump(),
                  appVersion: appVersion,
                  matchedProfileId: ProfileStore.profile(for: .current)?.id,
                  recentSnapshots: recentSnapshots)
    }

    /// The canonical dump encoding: pretty JSON, sorted keys.
    public static func encodeJSON(_ dump: ProbeDump) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(dump)
    }

    /// `MacTempBar-diagnostics-<hw.model>-<yyyyMMdd-HHmmss>.json`.
    public static func defaultFileName(machine: MachineInfo = .current, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "MacTempBar-diagnostics-\(machine.hwModel)-\(formatter.string(from: date)).json"
    }

    // MARK: - Sources

    private static func smcValues() -> [DumpSMCValue] {
        guard let client = SMCClient() else { return [] }
        return client.allKeys().map { key in
            guard let reading = client.read(key) else {
                return DumpSMCValue(key: key, type: "", size: 0, hex: "", value: nil)
            }
            return DumpSMCValue(key: key, type: reading.type, size: reading.bytes.count,
                                hex: hexString(reading.bytes), value: reading.value)
        }
    }

    private static func ioreportDump() -> DumpIOReport? {
        guard let source = IOReportEnergySource() else { return nil }
        _ = source.sampleWatts()             // baseline
        Thread.sleep(forTimeInterval: 2)     // fixed 2-second window (T0.9)
        guard let sample = source.sampleWatts() else { return nil }
        return DumpIOReport(
            cpuW: sample.cpu, gpuW: sample.gpu, aneW: sample.ane,
            channels: sample.channels.map {
                DumpIOReportChannel(group: $0.group, name: $0.name, unit: $0.unit, watts: $0.watts)
            })
    }

    private static func batteryDump() -> DumpBattery? {
        BatteryTelemetrySource.read().map {
            DumpBattery(batteryInstalled: $0.batteryInstalled, hasTelemetry: $0.hasTelemetry,
                        systemLoadW: $0.systemLoadW, systemPowerInW: $0.systemPowerInW,
                        voltageV: $0.voltageV, amperageA: $0.amperageA,
                        externalConnected: $0.externalConnected, chargeState: $0.chargeState.rawValue)
        }
    }

    /// Raw bytes as space-separated hex, e.g. "00 1A FF".
    private static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
