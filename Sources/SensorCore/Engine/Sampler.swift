import Foundation

/// Periodic sampling actor: MachineInfo → ProfileStore/HeuristicClassifier →
/// SMC/HID/IOReport/battery reads → MetricResolver (power) + Aggregator
/// (temperatures) → Snapshot (docs/HARDWARE.md §1/§3/§4).
///
/// The C layer has global state, so this actor is its only owner: sources are
/// opened in `start()` and closed in `stop()`/deinit.
public actor Sampler {
    /// Immutable per-run wiring derived from the profile or heuristics.
    private struct Config {
        let cpuMetric: MachineProfile.TempMetric
        let gpuMetric: MachineProfile.TempMetric
        let resolver: MetricResolver
        /// SMC keys feeding the temperature metrics, read once per sample.
        let tempKeys: [String]
        let details: [MachineProfile.Detail]
    }

    private let info = MachineInfo.current
    private let aggregator = Aggregator()
    private var interval: TimeInterval
    private var detailed = false

    private var smc: SMCClient?
    private var ioreport: IOReportEnergySource?
    private var lastIOReport: (cpu: Double?, gpu: Double?, ane: Double?)?
    private var config: Config?
    private var task: Task<Void, Never>?

    // AsyncStream is thread-safe; the compiler does not infer its Sendability.
    nonisolated(unsafe) private let stream: AsyncStream<Snapshot>
    private let continuation: AsyncStream<Snapshot>.Continuation

    public init(interval: TimeInterval = 2) {
        self.interval = interval
        (stream, continuation) = AsyncStream.makeStream(of: Snapshot.self)
    }

    deinit { continuation.finish() }

    /// Snapshot stream; safe to iterate from any concurrency context.
    public nonisolated var snapshots: AsyncStream<Snapshot> { stream }

    // MARK: - Control

    /// Opens SMC/IOReport and starts the sampling loop (no-op when running).
    public func start() {
        guard task == nil, let client = SMCClient() else { return }
        smc = client
        ioreport = IOReportEnergySource()
        _ = ioreport?.sampleWatts() // first call only sets the baseline
        config = buildConfig(smc: client)
        task = Task { [weak self] in await self?.runLoop() }
    }

    /// Stops the loop and closes SMC/IOReport (their deinits close the C handles).
    public func stop() {
        task?.cancel()
        task = nil
        config = nil
        smc = nil
        ioreport = nil
        lastIOReport = nil
    }

    /// T2.7 sleep/wake: close and reopen the hardware, then sample again.
    /// The new `MetricResolver` re-selects the power source from the top of
    /// the chain, and the reopened IOReport subscription uses its first sample
    /// only as a baseline, so the energy accumulated during sleep can never
    /// appear as a power spike.
    public func restart() {
        stop()
        start()
    }

    /// T2.8: one-shot dump of every source for the diagnostics export.
    /// Pauses the sampling loop while it runs (the C layer has global
    /// state), then resumes it when it had been running. Blocks ~2 s
    /// (IOReport window) — call off the main thread.
    public func collectDiagnostics(appVersion: String?,
                                   recentSnapshots: [Snapshot]?) -> ProbeDump {
        let wasRunning = task != nil
        stop()
        defer { if wasRunning { start() } }
        return Diagnostics.collect(appVersion: appVersion, recentSnapshots: recentSnapshots)
    }

    public func setInterval(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        interval = seconds
    }

    /// `false` (default): only menu-bar metrics; `true` also reads `details`.
    public func setDetailed(_ on: Bool) {
        detailed = on
    }

    /// T2.5 setting: overrides the aggregate of the profile's first cpuTemp
    /// source; takes effect from the next sample.
    public func setCPUMaximum(_ on: Bool) {
        cpuAggregateOverride = on ? .max : .avg
    }

    private var cpuAggregateOverride: MachineProfile.Aggregate?

    /// `cpuMetric` with `cpuAggregateOverride` applied to the first source.
    private func effectiveCPUMetric(_ metric: MachineProfile.TempMetric) -> MachineProfile.TempMetric {
        guard let override = cpuAggregateOverride, let first = metric.sources.first,
              first.aggregate != override else { return metric }
        let replaced = MachineProfile.TempSource(kind: first.kind, keys: first.keys,
                                                 namePattern: first.namePattern,
                                                 aggregate: override, label: first.label)
        return MachineProfile.TempMetric(sources: [replaced] + metric.sources.dropFirst(),
                                         fallbackToCpu: metric.fallbackToCpu,
                                         holdSeconds: metric.holdSeconds)
    }

    private func runLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled else { break }
            continuation.yield(sampleNow())
        }
    }

    // MARK: - Wiring

    private func buildConfig(smc client: SMCClient) -> Config {
        if let profile = ProfileStore.profile(for: info) {
            let tempKeys = (profile.cpuTemp.sources + profile.gpuTemp.sources)
                .flatMap { $0.keys ?? [] }
            return Config(cpuMetric: profile.cpuTemp, gpuMetric: profile.gpuTemp,
                          resolver: MetricResolver(profile: profile, isAppleSilicon: info.isAppleSilicon),
                          tempKeys: tempKeys, details: profile.details ?? [])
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
                      tempKeys: guess.cpuTempKeys + guess.gpuTempKeys, details: [])
    }

    /// §3 fallback chains for machines without a profile.
    private static let appleSiliconChain = [
        PowerCandidate(kind: .smc, detail: "PSTR", scope: "system"),
        PowerCandidate(kind: .battery, detail: "systemLoad", scope: "system"),
        PowerCandidate(kind: .ioreport, detail: "soc", scope: "SoC"),
    ]
    private static let intelChain = [
        PowerCandidate(kind: .smc, detail: "PSTR", scope: "system"),
        PowerCandidate(kind: .smc, detail: "PDTR", scope: "system"),
        PowerCandidate(kind: .battery, detail: "vi", scope: "system"),
        PowerCandidate(kind: .smc, detail: "PCPT", scope: "CPU only"),
    ]

    // MARK: - One sample

    private func sampleNow() -> Snapshot {
        let date = Date()
        guard let smc, let config else {
            return Snapshot(date: date, cpuTemp: nil, cpuSource: nil, gpuTemp: nil, gpuSource: nil,
                            systemPowerW: nil, powerSource: nil, fans: [], details: [])
        }

        let readings = config.tempKeys.compactMap { key -> SensorReading? in
            guard let value = smc.read(key) else { return nil }
            return SensorReading(key: key, bytes: value.bytes, value: value.value)
        }
        let hid = HIDThermalSource.read()
        let battery = BatteryTelemetrySource.read()

        // IOReport must be sampled before the resolver (it feeds the SoC
        // source and the SystemLoad staleness reference).
        if let sample = ioreport?.sampleWatts() {
            lastIOReport = (sample.cpu, sample.gpu, sample.ane)
        }

        let temps = aggregator.sample(cpu: effectiveCPUMetric(config.cpuMetric),
                                      gpu: config.gpuMetric,
                                      smc: readings, hid: hid, at: date)
        let power = config.resolver.sample(battery: battery, reference: powerReference(),
                                           read: readPower)
        return Snapshot(date: date,
                        cpuTemp: temps.cpu?.valueC, cpuSource: temps.cpu?.label,
                        gpuTemp: temps.gpu?.valueC, gpuSource: temps.gpu?.label,
                        systemPowerW: power?.value, powerSource: power?.source,
                        fans: readFans(smc: smc),
                        details: detailed ? readDetails(config.details, hid: hid) : [])
    }

    /// PSTR first, IOReport SoC as the alternate staleness reference (§3).
    private func powerReference() -> Double? {
        if let pstr = smc?.read("PSTR")?.value, Aggregator.isPlausiblePower(pstr) { return pstr }
        return socWatts()
    }

    private func socWatts() -> Double? {
        let parts = [lastIOReport?.cpu, lastIOReport?.gpu, lastIOReport?.ane].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let watts = parts.reduce(0, +)
        return Aggregator.isPlausiblePower(watts) ? watts : nil
    }

    /// MetricResolver reader: candidate detail → watts (§3).
    private func readPower(_ candidate: PowerCandidate, battery: BatteryTelemetry?) -> Double? {
        let watts: Double?
        switch candidate.kind {
        case .smc: watts = smc?.read(candidate.detail)?.value
        case .battery:
            guard let battery else { return nil }
            watts = candidate.detail == "vi"
                ? battery.voltageV * abs(battery.amperageA)
                : battery.systemLoadW
        case .ioreport: watts = socWatts()
        case .hid: watts = nil
        }
        guard let watts, Aggregator.isPlausiblePower(watts) else { return nil }
        return watts
    }

    // MARK: - Fans & details

    /// `FNum` + `F{n}Ac`/`F{n}Mn`/`F{n}Mx`; 0 rpm is a valid parked fan (§1).
    private func readFans(smc client: SMCClient) -> [FanReading] {
        guard let count = client.read("FNum")?.value.map({ Int($0.rounded()) }), count > 0 else { return [] }
        var fans: [FanReading] = []
        for index in 0 ..< count {
            guard let rpm = client.read("F\(index)Ac")?.value,
                  Aggregator.isPlausibleFanRPM(rpm) else { continue }
            func limit(_ suffix: String) -> Double? {
                guard let value = client.read("F\(index)\(suffix)")?.value,
                      Aggregator.isPlausibleFanRPM(value) else { return nil }
                return value
            }
            fans.append(FanReading(index: index, rpm: rpm, min: limit("Mn"), max: limit("Mx")))
        }
        return fans
    }

    private func readDetails(_ details: [MachineProfile.Detail],
                             hid: [(name: String, celsius: Double)]) -> [DetailReading] {
        var values: [DetailReading] = []
        for detail in details {
            guard let value = detailValue(detail, hid: hid), isPlausible(value, unit: detail.unit)
            else { continue }
            values.append(DetailReading(label: detail.label, value: value, unit: detail.unit))
        }
        return values
    }

    private func detailValue(_ detail: MachineProfile.Detail,
                             hid: [(name: String, celsius: Double)]) -> Double? {
        switch detail.kind {
        case .smc:
            guard let key = detail.key else { return nil }
            return smc?.read(key)?.value
        case .hid:
            guard let pattern = detail.namePattern else { return nil }
            let values = hid.filter { $0.name.contains(pattern) }
                .map(\.celsius).filter(Aggregator.isPlausibleTemperature)
            guard let mode = detail.aggregate else { return values.max() }
            return Aggregator.aggregate(values, mode: mode)
        case .ioreport:
            switch detail.field {
            case "cpu": return lastIOReport?.cpu
            case "gpu": return lastIOReport?.gpu
            case "ane": return lastIOReport?.ane
            default: return nil
            }
        case .battery:
            return nil // no profile defines a battery detail today
        }
    }

    private func isPlausible(_ value: Double, unit: String) -> Bool {
        switch unit {
        case "W": return Aggregator.isPlausiblePower(value)
        case "C": return Aggregator.isPlausibleTemperature(value)
        default: return value.isFinite
        }
    }
}
