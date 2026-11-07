import Foundation

/// Periodic sampling actor: MachineInfo → ProfileStore/HeuristicClassifier →
/// SMC/HID/IOReport/battery reads → MetricResolver (power) + Aggregator
/// (temperatures) → Snapshot (docs/HARDWARE.md §1/§3/§4).
///
/// The C layer has global state, so this actor is its only owner: sources are
/// opened in `start()` and closed in `stop()`/deinit.
public actor Sampler {
    /// Immutable per-run wiring derived from the profile or heuristics.
    struct Config {
        let cpuMetric: MachineProfile.TempMetric
        let gpuMetric: MachineProfile.TempMetric
        let resolver: MetricResolver
        /// SMC keys feeding the temperature metrics, read once per sample.
        let tempKeys: [String]
        let details: [MachineProfile.Detail]
        /// True when a temperature metric falls back to HID (gates HID reads).
        let hasHIDSources: Bool
    }

    // Module-internal: used by the Sampler+Wiring extension.
    let info = MachineInfo.current
    private let aggregator = Aggregator()
    // Module-internal: used by the Sampler+Lifecycle extension.
    var interval: TimeInterval
    private var detailed = false

    // Module-internal (not private): used by the Sampler+Details extension.
    var smc: SMCClient?
    var ioreport: IOReportEnergySource?
    var lastIOReport: (cpu: Double?, gpu: Double?, ane: Double?)?
    /// IOReport perf gate: baseline established / sample taken this tick.
    var ioreportPrimed = false
    var ioreportSampledThisTick = false
    private var config: Config?
    // Module-internal: used by the Sampler+Lifecycle extension.
    var task: Task<Void, Never>?
    /// Wall-clock time of the previous sample; drives the sleep-gap guard.
    var lastSampleDate: Date?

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

    /// `sensorprobe live --perf`: called once per sample with the phase
    /// timings. Set before `start()`; `nil` disables the measurement.
    public func setTimingsHandler(_ handler: (@Sendable (SampleTimings) -> Void)?) {
        timingsHandler = handler
    }

    // Module-internal: used by the Sampler+Lifecycle extension.
    var timingsHandler: (@Sendable (SampleTimings) -> Void)?
    var liveTimings: SampleTimings?

    // MARK: - Control

    /// Opens SMC/IOReport and starts the sampling loop (no-op when running).
    public func start() {
        guard task == nil, let client = SMCClient() else { return }
        smc = client
        ioreport = IOReportEnergySource()
        _ = ioreport?.sampleWatts() // first call only sets the baseline
        ioreportPrimed = ioreport != nil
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
        lastSampleDate = nil
        ioreportPrimed = false
        ioreportSampledThisTick = false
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

    var cpuAggregateOverride: MachineProfile.Aggregate?

    private func runLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled else { break }
            if wakeGapDetected() { continuation.yield(gapSnapshot()) }
            continuation.yield(sampleNow())
        }
    }

    // MARK: - One sample

    private func sampleNow() -> Snapshot {
        let date = Date()
        guard let smc, let config else {
            return Snapshot(date: date, cpuTemp: nil, cpuSource: nil, gpuTemp: nil, gpuSource: nil,
                            systemPowerW: nil, powerSource: nil, fans: [], details: [])
        }

        liveTimings = timingsHandler == nil ? nil : SampleTimings()
        ioreportSampledThisTick = false
        let start = DispatchTime.now()
        var mark = start

        let readings = config.tempKeys.compactMap { key -> SensorReading? in
            guard let value = smc.read(key) else { return nil }
            return SensorReading(key: key, bytes: value.bytes, value: value.value)
        }
        mark = elapsed(since: mark, into: \SampleTimings.smc)

        // Perf: HID costs ~100 ms per read; only run it when a metric can
        // actually use it (SMC sources produced no plausible temperature)
        // or the popover's detail list needs it.
        let smcHealthy = readings.contains { value in
            guard let value = value.value else { return false }
            return Aggregator.isPlausibleTemperature(value)
        }
        let needHID = detailed || (config.hasHIDSources && !smcHealthy)
        let hid = needHID ? HIDThermalSource.read() : []
        mark = elapsed(since: mark, into: \SampleTimings.hid)

        let battery = BatteryTelemetrySource.read()
        mark = elapsed(since: mark, into: \SampleTimings.battery)

        // IOReport is sampled at most once per tick and only when needed:
        // detail mode, or the resolver reading the SoC power source below.
        if detailed { _ = socWattsSampled() }
        mark = elapsed(since: mark, into: \SampleTimings.ioreport)

        let temps = aggregator.sample(cpu: effectiveCPUMetric(config.cpuMetric),
                                      gpu: config.gpuMetric,
                                      smc: readings, hid: hid, at: date)
        let power = config.resolver.sample(battery: battery, reference: powerReference(),
                                           read: readPower)
        let snapshot = Snapshot(date: date,
                                cpuTemp: temps.cpu?.valueC, cpuSource: temps.cpu?.label,
                                gpuTemp: temps.gpu?.valueC, gpuSource: temps.gpu?.label,
                                systemPowerW: power?.value, powerSource: power?.source,
                                fans: readFans(smc: smc),
                                details: detailed ? readDetails(config.details, hid: hid) : [])
        reportTimings(since: start)
        return snapshot
    }

    /// PSTR first, IOReport SoC as the alternate staleness reference (§3).
    /// Uses only cached IOReport values — never triggers a sample.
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

    /// On-demand IOReport sample (perf): called only when the SoC power
    /// source or detail mode actually needs watts. At most one real sample
    /// per tick; the first sample after (re)opening only sets the baseline.
    private func socWattsSampled() -> Double? {
        if ioreportSampledThisTick { return socWatts() }
        ioreportSampledThisTick = true
        guard let ioreport else { return nil }
        let start = DispatchTime.now()
        defer {
            if liveTimings != nil {
                let micros = Int(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1000
                liveTimings?.ioreport += micros
            }
        }
        if !ioreportPrimed {
            _ = ioreport.sampleWatts() // baseline only
            ioreportPrimed = true
            return nil
        }
        guard let sample = ioreport.sampleWatts() else { return nil }
        lastIOReport = (sample.cpu, sample.gpu, sample.ane)
        return socWatts()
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
        case .ioreport: watts = socWattsSampled()
        case .hid: watts = nil
        }
        guard let watts, Aggregator.isPlausiblePower(watts) else { return nil }
        return watts
    }

    // MARK: - Fans & details

    /// Readers live in `Sampler+Details.swift` (file-size limit).
}
