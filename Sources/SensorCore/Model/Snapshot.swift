import Foundation

/// One entry of the popover's "all sensors" list: profile order is kept,
/// `unit` comes from the profile detail ("W" / "C").
public struct DetailReading: Codable {
    public let label: String
    public let value: Double
    public let unit: String

    public init(label: String, value: Double, unit: String) {
        self.label = label
        self.value = value
        self.unit = unit
    }
}

/// One aggregated sample: what the menu bar shows and what history stores.
/// A `nil` metric renders as `--`.
public struct Snapshot: Codable {
    public let date: Date
    public let cpuTemp: Double?
    /// Label of the temperature source actually used, e.g. "CPU (P + E cores)".
    public let cpuSource: String?
    public let gpuTemp: Double?
    /// Source label for `gpuTemp`; "≈CPU" when it falls back to the CPU.
    public let gpuSource: String?
    public let systemPowerW: Double?
    /// Which source produced `systemPowerW` (the fallback chain varies per machine).
    public let powerSource: SourceLabel?
    public let fans: [FanReading]
    /// Extra sensors for the popover's "all sensors" list, in profile order.
    public let details: [DetailReading]

    public init(date: Date, cpuTemp: Double?, cpuSource: String?, gpuTemp: Double?, gpuSource: String?,
                systemPowerW: Double?, powerSource: SourceLabel?,
                fans: [FanReading], details: [DetailReading]) {
        self.date = date
        self.cpuTemp = cpuTemp
        self.cpuSource = cpuSource
        self.gpuTemp = gpuTemp
        self.gpuSource = gpuSource
        self.systemPowerW = systemPowerW
        self.powerSource = powerSource
        self.fans = fans
        self.details = details
    }

    /// All metrics empty: a gap marker that splits the sparklines (T2.7).
    /// Never carries values — a gap must not copy the previous snapshot.
    public var isGap: Bool {
        cpuTemp == nil && gpuTemp == nil && systemPowerW == nil && fans.isEmpty
    }
}
