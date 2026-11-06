/// Heuristic sensor classification for machines without a profile
/// (docs/HARDWARE.md §2). The rules are deliberately minimal — do not add
/// keys here; the authoritative data lives in Resources/profiles/*.json.
public enum HeuristicClassifier {
    public struct Result {
        /// SMC keys usable for CPU temperature, priority order.
        public let cpuTempKeys: [String]
        public let gpuTempKeys: [String]
        /// `FNum` plus `F{n}Ac` / `F{n}Mn` / `F{n}Mx`.
        public let fanKeys: [String]
        /// §2 defines no heuristic power keys; the power fallback chain is §3's job.
        public let powerKeys: [String]
        /// HID sensor names usable as a CPU temperature fallback (deduplicated).
        public let hidCPUSensorNames: [String]
    }

    private static let intelCPUPriority = ["TCXC", "TC0P", "TC0D", "TC0E", "TC0F"]
    private static let intelGPUPriority = ["TCGC", "TG0D", "TG0P"]
    private static let hidExclusions = ["tcal", "tdev", "battery", "gas gauge", "NAND"]

    /// Classify SMC keys (name + 4-char type) and HID sensor names.
    public static func classify(smcKeys: [(key: String, type: String)],
                                hidNames: [String],
                                isAppleSilicon: Bool) -> Result {
        let names = smcKeys.map(\.key)
        let present = Set(names)

        let cpu: [String]
        let gpu: [String]
        if isAppleSilicon {
            cpu = smcKeys.filter { $0.type == "flt " && ($0.key.hasPrefix("Tp") || $0.key.hasPrefix("Te")) }.map(\.key)
            gpu = smcKeys.filter { $0.type == "flt " && $0.key.hasPrefix("Tg") }.map(\.key)
        } else {
            cpu = intelCPUPriority.filter { present.contains($0) }
            gpu = intelGPUPriority.filter { present.contains($0) }
        }

        return Result(
            cpuTempKeys: cpu,
            gpuTempKeys: gpu,
            fanKeys: names.filter { $0 == "FNum" || isFanKey($0) },
            powerKeys: [],
            hidCPUSensorNames: deduplicatedHIDNames(hidNames)
        )
    }

    /// `F{n}Ac` / `F{n}Mn` / `F{n}Mx` (case-sensitive: `D1Ac`/`f000` are not fans).
    private static func isFanKey(_ key: String) -> Bool {
        guard key.hasPrefix("F"), key.count >= 4 else { return false }
        let tail = key.dropFirst()
        let digits = tail.dropLast(2)
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return false }
        let suffix = tail.suffix(2)
        return suffix == "Ac" || suffix == "Mn" || suffix == "Mx"
    }

    /// Keep `tdie` names, drop the exclusion list, deduplicate (same name
    /// appears several times per sensor; value-level max grouping is the
    /// Aggregator's job).
    private static func deduplicatedHIDNames(_ names: [String]) -> [String] {
        Set(names.filter { name in
            name.contains("tdie") && !hidExclusions.contains(where: { name.contains($0) })
        }).sorted()
    }
}
