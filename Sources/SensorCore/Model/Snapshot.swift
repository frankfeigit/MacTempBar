import Foundation

/// One aggregated sample: what the menu bar shows and what history stores.
/// A `nil` metric renders as `--`.
public struct Snapshot: Codable {
    public let date: Date
    public let cpuTemp: Double?
    public let gpuTemp: Double?
    public let systemPowerW: Double?
    /// Which source produced `systemPowerW` (the fallback chain varies per machine).
    public let powerSource: SourceLabel?
    public let fans: [FanReading]
    /// Raw sensor values for the popover's "all sensors" list.
    public let details: [String: Double]

    public init(date: Date, cpuTemp: Double?, gpuTemp: Double?,
                systemPowerW: Double?, powerSource: SourceLabel?,
                fans: [FanReading], details: [String: Double]) {
        self.date = date
        self.cpuTemp = cpuTemp
        self.gpuTemp = gpuTemp
        self.systemPowerW = systemPowerW
        self.powerSource = powerSource
        self.fans = fans
        self.details = details
    }
}
