import Foundation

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
    /// Raw sensor values for the popover's "all sensors" list.
    public let details: [String: Double]

    public init(date: Date, cpuTemp: Double?, cpuSource: String?, gpuTemp: Double?, gpuSource: String?,
                systemPowerW: Double?, powerSource: SourceLabel?,
                fans: [FanReading], details: [String: Double]) {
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
}
