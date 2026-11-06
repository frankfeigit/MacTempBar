import Foundation

/// One raw SMC reading for the Aggregator; `bytes` drives the §1 placeholder
/// filter and `value` is the decoded double (`nil` = unreadable/unsupported).
public struct SensorReading {
    public let key: String
    public let bytes: [UInt8]
    public let value: Double?

    public init(key: String, bytes: [UInt8], value: Double?) {
        self.key = key
        self.bytes = bytes
        self.value = value
    }
}

/// Turns raw readings into smoothed display metrics (docs/HARDWARE.md §1).
///
/// Temperature sources follow the §1 (2026-11-05) switching rules: the active
/// source keeps its value while invalid but within `holdSeconds` (no flapping
/// across sources with a few degrees of offset); only after the hold expires
/// does the next source take over, and an earlier source switches back the
/// moment it becomes valid again.
/// Use from Sampler's serial context only (internal mutable state).
public final class Aggregator {
    public struct TemperatureResult {
        public let valueC: Double
        /// Label of the source actually used, or "≈CPU" for the GPU fallback.
        public let label: String
        /// Diagnostics for `sensorprobe live --debug`.
        public let debug: TemperatureDebug
    }

    /// Per-sample diagnostics of the source that produced the result.
    public struct TemperatureDebug {
        /// Valid (post-filter) readings of that source in this sample.
        public let validCount: Int
        /// Raw aggregate of those readings; `nil` when none were valid.
        public let rawAggregate: Double?
        /// True when this sample had no valid reading and reused the held EMA.
        public let holding: Bool
        /// Seconds since that source's last valid reading.
        public let secondsSinceValid: Double?
        /// EMA output after this sample.
        public let ema: Double?
    }

    private let alpha: Double
    private let holdInterval: TimeInterval
    private let cpuState: TempState
    private let gpuState: TempState

    /// - Parameters:
    ///   - alpha: EMA weight of the newest sample (docs/HARDWARE.md §1: 0.3).
    ///   - holdInterval: how long a value may be reused, seconds.
    ///   - staleSampleLimit: identical consecutive readings that mark a key
    ///     stuck when sibling keys moved meanwhile.
    public init(alpha: Double = 0.3, holdInterval: TimeInterval = 10, staleSampleLimit: Int = 60) {
        self.alpha = alpha
        self.holdInterval = holdInterval
        cpuState = TempState(staleSampleLimit: staleSampleLimit)
        gpuState = TempState(staleSampleLimit: staleSampleLimit)
    }

    /// One sample pass: CPU first, then GPU (its `fallbackToCpu` uses the
    /// CPU result of this same pass).
    public func sample(cpu cpuMetric: MachineProfile.TempMetric, gpu gpuMetric: MachineProfile.TempMetric,
                       smc readings: [SensorReading],
                       hid: [(name: String, celsius: Double)],
                       at date: Date) -> (cpu: TemperatureResult?, gpu: TemperatureResult?) {
        var byKey: [String: SensorReading] = [:]
        for reading in readings { byKey[reading.key] = reading }

        let cpu = sampleMetric(cpuMetric, byKey: byKey, hid: hid, date: date, state: cpuState)
        var gpu = sampleMetric(gpuMetric, byKey: byKey, hid: hid, date: date, state: gpuState)
        if gpu == nil, gpuMetric.fallbackToCpu == true, let cpu {
            let debug = TemperatureDebug(validCount: 0, rawAggregate: nil, holding: true,
                                         secondsSinceValid: nil, ema: cpu.valueC)
            gpu = TemperatureResult(valueC: cpu.valueC, label: "≈CPU", debug: debug)
        }
        return (cpu, gpu)
    }

    // MARK: - Per-metric pipeline

    private func sampleMetric(_ metric: MachineProfile.TempMetric, byKey: [String: SensorReading],
                              hid: [(name: String, celsius: Double)], date: Date,
                              state: TempState) -> TemperatureResult? {
        if state.sources.count != metric.sources.count {
            state.sources = Array(repeating: TempState.SourceState(), count: metric.sources.count)
            state.active = nil
        }
        let hold = metric.holdSeconds ?? holdInterval

        // Aggregate every source each sample so an earlier source that
        // recovers can be switched back to immediately (§1 rule 3).
        var raws: [Int: Double] = [:]
        var counts: [Int: Int] = [:]
        for (index, source) in metric.sources.enumerated() {
            let values = validValues(for: source, byKey: byKey, hid: hid, state: state)
            counts[index] = values.count
            if let raw = Self.aggregate(values, mode: source.aggregate) { raws[index] = raw }
        }
        func freshHold(_ index: Int) -> Bool {
            guard let last = state.sources[index].lastValid else { return false }
            return date.timeIntervalSince(last.date) <= hold
        }
        func use(_ index: Int, raw: Double?) -> TemperatureResult {
            var sourceState = state.sources[index]
            if let raw {
                sourceState.ema = Self.smooth(previous: sourceState.ema, raw, alpha: alpha)
                sourceState.lastValid = (sourceState.ema!, date)
                state.sources[index] = sourceState
            }
            state.active = index
            let debug = TemperatureDebug(validCount: counts[index] ?? 0,
                                         rawAggregate: raw,
                                         holding: raw == nil,
                                         secondsSinceValid: sourceState.lastValid
                                            .map { date.timeIntervalSince($0.date) },
                                         ema: sourceState.ema)
            return TemperatureResult(valueC: sourceState.lastValid!.value,
                                     label: metric.sources[index].label, debug: debug)
        }

        let earliestValid = raws.keys.min()
        // §1 rule 2: an invalid-but-still-held active source keeps its value;
        // only an earlier source recovering may take over (rule 3, switch back).
        if let active = state.active, active < metric.sources.count,
           raws[active] == nil, freshHold(active) {
            if let earliestValid, earliestValid < active { return use(earliestValid, raw: raws[earliestValid]) }
            return use(active, raw: nil)
        }
        if let earliestValid { return use(earliestValid, raw: raws[earliestValid]) }
        // All invalid: fall back to any source still inside its hold window.
        if let index = (0 ..< metric.sources.count).first(where: { freshHold($0) }) {
            return use(index, raw: nil)
        }
        state.active = nil
        return nil
    }

    /// Readings of one source that pass §1 filtering; stale keys are excluded.
    private func validValues(for source: MachineProfile.TempSource, byKey: [String: SensorReading],
                             hid: [(name: String, celsius: Double)],
                             state: TempState) -> [Double] {
        var values: [Double] = []
        switch source.kind {
        case .smc:
            for key in source.keys ?? [] {
                guard let reading = byKey[key], let value = reading.value,
                      !Self.isInvalidFltPlaceholder(reading.bytes),
                      Self.isPlausibleTemperature(value),
                      !state.tracker.isStale(key: key, value: value)
                else { continue }
                values.append(value)
            }
        case .hid:
            guard let pattern = source.namePattern else { return [] }
            // Same name appears several times per sensor: group, keep max (§2).
            var grouped: [String: Double] = [:]
            for sensor in hid where sensor.name.contains(pattern) {
                grouped[sensor.name] = max(grouped[sensor.name] ?? -.infinity, sensor.celsius)
            }
            for (name, value) in grouped.sorted(by: { $0.key < $1.key }) {
                guard Self.isPlausibleTemperature(value),
                      !state.tracker.isStale(key: name, value: value)
                else { continue }
                values.append(value)
            }
        case .battery, .ioreport:
            break // temperature never comes from these sources
        }
        return values
    }

    // MARK: - Pure rules (docs/HARDWARE.md §1)

    /// Plausible temperature range, 5–125 °C.
    public static func isPlausibleTemperature(_ celsius: Double) -> Bool {
        celsius >= 5 && celsius <= 125
    }

    /// Plausible system power range, 0–300 W.
    public static func isPlausiblePower(_ watts: Double) -> Bool {
        watts >= 0 && watts <= 300
    }

    /// Plausible fan speed range, 0–10000 RPM (0 = parked, valid).
    public static func isPlausibleFanRPM(_ rpm: Double) -> Bool {
        rpm >= 0 && rpm <= 10000
    }

    /// Apple Silicon `flt` keys intermittently return the placeholder 40.0;
    /// its raw bytes are exactly `00 00 20 42` (docs/HARDWARE.md §1).
    public static func isInvalidFltPlaceholder(_ bytes: [UInt8]) -> Bool {
        bytes == [0x00, 0x00, 0x20, 0x42]
    }

    /// avg/max over already-filtered readings; `nil` when empty.
    public static func aggregate(_ values: [Double], mode: MachineProfile.Aggregate) -> Double? {
        switch mode {
        case .avg:
            guard !values.isEmpty else { return nil }
            return values.reduce(0, +) / Double(values.count)
        case .max:
            return values.max()
        }
    }

    /// EMA step; the first sample seeds the average. Fans/power: not smoothed.
    public static func smooth(previous: Double?, _ value: Double, alpha: Double) -> Double {
        guard let previous else { return value }
        return alpha * value + (1 - alpha) * previous
    }

    // MARK: - State

    private final class TempState {
        struct SourceState {
            var ema: Double?
            var lastValid: (value: Double, date: Date)?
        }
        var sources: [SourceState] = []
        /// Index of the source used by the previous sample (§1 switching).
        var active: Int?
        let tracker: StaleTracker
        init(staleSampleLimit: Int) { tracker = StaleTracker(limit: staleSampleLimit) }
    }
}

/// Stuck-key detection (docs/HARDWARE.md §1): `limit` consecutive identical
/// readings while a sibling reading changed ⇒ permanently excluded.
final class StaleTracker {
    private struct Track { let value: Double; let streak: Int; let serialAtStart: Int }

    private let limit: Int
    private var tracks: [String: Track] = [:]
    private var changeSerial = 0
    private(set) var staleKeys: Set<String> = []

    init(limit: Int) { self.limit = limit }

    /// Record one valid reading; `true` ⇒ exclude this reading (stuck key).
    func isStale(key: String, value: Double) -> Bool {
        if staleKeys.contains(key) { return true }
        if let track = tracks[key], track.value == value {
            let streak = track.streak + 1
            tracks[key] = Track(value: value, streak: streak, serialAtStart: track.serialAtStart)
            if streak >= limit, track.serialAtStart < changeSerial {
                staleKeys.insert(key)
                tracks[key] = nil
                return true
            }
            return false
        }
        changeSerial += 1
        tracks[key] = Track(value: value, streak: 1, serialAtStart: changeSerial)
        return false
    }
}
