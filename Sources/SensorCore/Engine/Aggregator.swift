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
/// Temperature sources are re-chosen **every sample** (M4 keys are only
/// intermittently valid): the first source with ≥1 valid reading this sample
/// wins; with none, the last valid value is held for up to `holdInterval`.
/// Use from Sampler's serial context only (internal mutable state).
public final class Aggregator {
    public struct TemperatureResult {
        public let valueC: Double
        /// Label of the source actually used, or "≈CPU" for the GPU fallback.
        public let label: String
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
            gpu = TemperatureResult(valueC: cpu.valueC, label: "≈CPU")
        }
        return (cpu, gpu)
    }

    // MARK: - Per-metric pipeline

    private func sampleMetric(_ metric: MachineProfile.TempMetric, byKey: [String: SensorReading],
                              hid: [(name: String, celsius: Double)], date: Date,
                              state: TempState) -> TemperatureResult? {
        for source in metric.sources {
            let values = validValues(for: source, byKey: byKey, hid: hid, state: state)
            guard let raw = Self.aggregate(values, mode: source.aggregate) else { continue }
            let smoothed = Self.smooth(previous: state.ema, raw, alpha: alpha)
            state.ema = smoothed
            state.held = (smoothed, source.label, date)
            return TemperatureResult(valueC: smoothed, label: source.label)
        }
        guard let held = state.held, date.timeIntervalSince(held.date) <= holdInterval else { return nil }
        return TemperatureResult(valueC: held.value, label: held.label)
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
        var ema: Double?
        var held: (value: Double, label: String, date: Date)?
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
