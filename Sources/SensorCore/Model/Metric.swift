/// The four metrics the menu bar shows.
public enum MetricKind: String, Codable {
    case cpuTemp
    case gpuTemp
    case systemPower
    case fan
}

/// Hardware data source a reading came from.
public enum SourceKind: String, Codable {
    case smc
    case hid
    case ioreport
    case battery
}

/// Where a displayed value came from; the UI shows it verbatim,
/// e.g. "SMC PSTR · system" or "IOReport · SoC".
public struct SourceLabel: Codable, Hashable {
    public let kind: SourceKind
    /// Source-specific detail, e.g. "PSTR", "tdie", "CPU+GPU+ANE".
    public let detail: String
    /// What the number covers: "system" / "SoC" / "CPU only".
    public let scope: String

    public init(kind: SourceKind, detail: String, scope: String) {
        self.kind = kind
        self.detail = detail
        self.scope = scope
    }
}
