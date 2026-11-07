import Foundation

/// Wall-clock time of one sample per hardware phase, microseconds
/// (`sensorprobe live --perf`).
public struct SampleTimings: Sendable {
    public var smc = 0
    public var hid = 0
    public var ioreport = 0
    public var battery = 0
    public var compute = 0
    public var total = 0
}

/// Sleep-gap guard and `--perf` timing helpers, split out of Sampler.swift
/// for the 300-line file limit. Stored state lives in the main declaration.
extension Sampler {
    /// Sleep-gap guard (T2.7): `willSleepNotification` is unreliable during
    /// DarkWake, so a wall-clock gap of more than 3 × the interval also means
    /// "the machine slept". The first sample after such a gap is treated as
    /// the first one after wake: the IOReport baseline is rebuilt (sleep
    /// energy must never show up as a spike) and a gap point is recorded.
    func wakeGapDetected() -> Bool {
        let now = Date()
        defer { lastSampleDate = now }
        guard let last = lastSampleDate, now.timeIntervalSince(last) > 3 * interval
        else { return false }
        _ = ioreport?.sampleWatts() // first call after a gap: baseline only
        lastIOReport = nil
        return true
    }

    /// All-nil snapshot: splits every sparkline instead of bridging the gap.
    func gapSnapshot() -> Snapshot {
        Snapshot(date: Date(), cpuTemp: nil, cpuSource: nil, gpuTemp: nil, gpuSource: nil,
                 systemPowerW: nil, powerSource: nil, fans: [], details: [])
    }

    // MARK: - --perf timing helpers (no-op unless a handler is set)

    /// Adds the time since `mark` to one phase; returns the new mark.
    func elapsed(since mark: DispatchTime, into phase: WritableKeyPath<SampleTimings, Int>) -> DispatchTime {
        guard liveTimings != nil else { return mark }
        let now = DispatchTime.now()
        let micros = Int(now.uptimeNanoseconds - mark.uptimeNanoseconds) / 1000
        liveTimings?[keyPath: phase] += micros
        return now
    }

    /// Finishes timing: `compute` is whatever the named phases did not cover.
    func reportTimings(since start: DispatchTime) {
        guard var timings = liveTimings, let timingsHandler else { return }
        let micros = Int(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1000
        timings.total = micros
        timings.compute = micros - timings.smc - timings.hid - timings.battery - timings.ioreport
        timingsHandler(timings)
        liveTimings = nil
    }
}
