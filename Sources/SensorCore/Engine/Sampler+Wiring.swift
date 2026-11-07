import Foundation

/// Profile/heuristic wiring, split out of Sampler.swift for the 300-line
/// file limit. Runs only in the Sampler's serial context.
extension Sampler {
    /// `cpuMetric` with `cpuAggregateOverride` applied to the first source.
    func effectiveCPUMetric(_ metric: MachineProfile.TempMetric) -> MachineProfile.TempMetric {
        guard let override = cpuAggregateOverride, let first = metric.sources.first,
              first.aggregate != override else { return metric }
        let replaced = MachineProfile.TempSource(kind: first.kind, keys: first.keys,
                                                 namePattern: first.namePattern,
                                                 aggregate: override, label: first.label)
        return MachineProfile.TempMetric(sources: [replaced] + metric.sources.dropFirst(),
                                         fallbackToCpu: metric.fallbackToCpu,
                                         holdSeconds: metric.holdSeconds)
    }

    func buildConfig(smc client: SMCClient) -> Config {
        if let profile = ProfileStore.profile(for: info) {
            let tempKeys = (profile.cpuTemp.sources + profile.gpuTemp.sources)
                .flatMap { $0.keys ?? [] }
            return Config(cpuMetric: profile.cpuTemp, gpuMetric: profile.gpuTemp,
                          resolver: MetricResolver(profile: profile, isAppleSilicon: info.isAppleSilicon),
                          tempKeys: tempKeys, details: profile.details ?? [],
                          hasHIDSources: (profile.cpuTemp.sources + profile.gpuTemp.sources)
                              .contains { $0.kind == .hid })
        }
        // No profile: §2 heuristics + §3 chains for unknown machines.
        let hidNames = HIDThermalSource.read().map(\.name)
        let guess = HeuristicClassifier.classify(
            smcKeys: client.allKeys().map { (key: $0, type: client.read($0)?.type ?? "") },
            hidNames: hidNames, isAppleSilicon: info.isAppleSilicon)
        var cpuSources = [MachineProfile.TempSource(kind: .smc, keys: guess.cpuTempKeys,
                                                    namePattern: nil, aggregate: .max,
                                                    label: "CPU (heuristic)")]
        if !guess.hidCPUSensorNames.isEmpty {
            cpuSources.append(MachineProfile.TempSource(kind: .hid, keys: nil, namePattern: "tdie",
                                                        aggregate: .max, label: "SoC die (HID)"))
        }
        let gpuSources = guess.gpuTempKeys.isEmpty ? []
            : [MachineProfile.TempSource(kind: .smc, keys: guess.gpuTempKeys,
                                         namePattern: nil, aggregate: .max, label: "GPU (heuristic)")]
        let chain = info.isAppleSilicon ? Self.appleSiliconChain : Self.intelChain
        return Config(cpuMetric: MachineProfile.TempMetric(sources: cpuSources, fallbackToCpu: false),
                      gpuMetric: MachineProfile.TempMetric(sources: gpuSources, fallbackToCpu: false),
                      resolver: MetricResolver(candidates: chain, isAppleSilicon: info.isAppleSilicon),
                      tempKeys: guess.cpuTempKeys + guess.gpuTempKeys, details: [],
                      hasHIDSources: !guess.hidCPUSensorNames.isEmpty)
    }

    /// §3 fallback chains for machines without a profile.
    static let appleSiliconChain = [
        PowerCandidate(kind: .smc, detail: "PSTR", scope: "system"),
        PowerCandidate(kind: .battery, detail: "systemLoad", scope: "system"),
        PowerCandidate(kind: .ioreport, detail: "soc", scope: "SoC"),
    ]
    static let intelChain = [
        PowerCandidate(kind: .smc, detail: "PSTR", scope: "system"),
        PowerCandidate(kind: .smc, detail: "PDTR", scope: "system"),
        PowerCandidate(kind: .battery, detail: "vi", scope: "system"),
        PowerCandidate(kind: .smc, detail: "PCPT", scope: "CPU only"),
    ]
}
