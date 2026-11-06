import Foundation

/// A machine profile from `Resources/profiles/*.json` — authoritative,
/// hand-curated data (docs/HARDWARE.md §2); agents must not change its keys.
public struct MachineProfile: Codable {
    public enum Aggregate: String, Codable {
        case avg
        case max
    }

    public struct Match: Codable {
        /// "arm64" / "x86_64".
        public let arch: String
        /// sysctl `hw.model` values this profile covers.
        public let hwModel: [String]
    }

    /// One temperature source: SMC `keys` or an HID `namePattern`.
    public struct TempSource: Codable {
        public let kind: SourceKind
        public let keys: [String]?
        public let namePattern: String?
        public let aggregate: Aggregate
        public let label: String
    }

    public struct TempMetric: Codable {
        /// Candidate sources in priority order.
        public let sources: [TempSource]
        /// When true and GPU has no data, show the CPU temperature as "≈CPU".
        public let fallbackToCpu: Bool?
        /// How long an invalid current source keeps its last value before
        /// switching (docs/HARDWARE.md §1); default 10 when absent.
        public let holdSeconds: Double?

        public init(sources: [TempSource], fallbackToCpu: Bool? = nil, holdSeconds: Double? = nil) {
            self.sources = sources
            self.fallbackToCpu = fallbackToCpu
            self.holdSeconds = holdSeconds
        }
    }

    /// One entry of the system-power fallback chain, priority order.
    public struct PowerSource: Codable {
        public let kind: SourceKind
        /// SMC key (kind == .smc).
        public let key: String?
        /// battery: "vi" / "systemLoad"; ioreport: "soc".
        public let field: String?
        /// "system" / "SoC" / "CPU only".
        public let scope: String
    }

    public struct FanConfig: Codable {
        public let kind: SourceKind
    }

    /// An extra sensor shown in the popover's "all sensors" list.
    public struct Detail: Codable {
        public let kind: SourceKind
        public let key: String?
        public let field: String?
        public let namePattern: String?
        public let aggregate: Aggregate?
        public let label: String
        public let unit: String
    }

    public let id: String
    public let description: String
    public let match: Match
    public let cpuTemp: TempMetric
    public let gpuTemp: TempMetric
    public let systemPower: [PowerSource]
    public let fans: FanConfig
    public let details: [Detail]?
}

/// Loads the bundled profiles and matches them against a machine.
public enum ProfileStore {
    /// All profiles shipped in the resource bundle, sorted by id.
    public static let all: [MachineProfile] = load()

    /// The profile for this machine: `match.hwModel` must contain the
    /// machine's `hwModel` and `match.arch` must agree.
    /// - Returns: `nil` when nothing matches; callers fall back to
    ///   `HeuristicClassifier`.
    public static func profile(for info: MachineInfo) -> MachineProfile? {
        let arch = info.isAppleSilicon ? "arm64" : "x86_64"
        return all.first { $0.match.hwModel.contains(info.hwModel) && $0.match.arch == arch }
    }

    private static func load() -> [MachineProfile] {
        // `.process("Resources")` flattens profiles/ into the bundle root.
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        return urls.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let profile = try? JSONDecoder().decode(MachineProfile.self, from: data)
            else { return nil }
            return profile
        }
        .sorted { $0.id < $1.id }
    }
}
