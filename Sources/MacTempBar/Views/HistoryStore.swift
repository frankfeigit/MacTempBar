import Foundation
import os

import SensorCore

/// One chartable point; `value == nil` renders as a gap, never as 0.
struct SparkPoint {
    let date: Date
    let value: Double?
}

/// A metric's recent history for the popover sparklines (T2.4).
/// `interval` is the configured sampling period: the chart splits its line
/// where two points are further apart than 2.5 × it, so sleep, screen lock
/// and stalls all leave a visible gap.
struct MetricSeries: Identifiable {
    let id: String
    let title: String
    let unit: String
    let points: [SparkPoint]
    /// Smallest y-domain span in display units (never start from 0).
    let minSpan: Double
    let interval: TimeInterval

    var minValue: Double? { points.compactMap(\.value).min() }
    var maxValue: Double? { points.compactMap(\.value).max() }

    /// X-axis: "now − 10 minutes" … "now", but the left edge grows out from
    /// the first sample so a freshly started app is not squeezed into a
    /// narrow strip on the right. `nil` without points (no scale set).
    static let windowSeconds: TimeInterval = 600
    /// Single point: widen to 1 minute so the range never has zero width.
    static let singlePointSeconds: TimeInterval = 60
    let now: Date
    var xDomain: ClosedRange<Date>? {
        guard let first = points.first else { return nil }
        if points.count == 1 {
            return first.date.addingTimeInterval(-Self.singlePointSeconds) ... now
        }
        let earliest = max(now.addingTimeInterval(-Self.windowSeconds), first.date)
        return earliest ... now
    }

    /// Chart y-domain: window [min, max] with 10 % headroom top and bottom;
    /// flat or near-flat windows expand to `minSpan` around the midpoint.
    var yDomain: ClosedRange<Double>? {
        guard let low = minValue, let high = maxValue else { return nil }
        let pad = (high - low) * 0.1
        var domain = (low - pad)...(high + pad)
        if domain.upperBound - domain.lowerBound < minSpan {
            let mid = (low + high) / 2
            domain = (mid - minSpan / 2)...(mid + minSpan / 2)
        }
        return domain
    }

    /// "51.2–58.4°C" / "9.8–10.4W" / "2490–2515 rpm"; "--" without data.
    var rangeText: String {
        guard let minValue, let maxValue else { return "--" }
        return "\(formatted(minValue))–\(formatted(maxValue))\(unit)"
    }

    /// Temperatures and watts keep one decimal; rpm reads better as integer.
    private func formatted(_ value: Double) -> String {
        unit == " rpm" ? String(Int(value.rounded())) : String(format: "%.1f", value)
    }
}

/// Sliding-window buffer of the latest 300 snapshots (~10 min at 2 s).
/// Fed from the Sampler stream, so it keeps recording while the popover is
/// closed; opening the popover shows the full window immediately.
@MainActor
final class HistoryStore: ObservableObject {
    static let capacity = 300

    /// Not `@Published`: while the popover is closed nothing may publish (perf);
    /// `record(_:publishing:)` and `refresh()` fire `objectWillChange` manually.
    private(set) var snapshots: [Snapshot] = []

    /// T2.7: while paused (sleep / screen lock) nothing is recorded and the
    /// resume inserts an all-nil gap snapshot so the sparklines break
    /// instead of connecting the pre-sleep and post-wake points.
    private var paused = false

    /// Lifecycle trace shared with the controller (sleep-gap diagnosis).
    private var lifecycleLog: Logger {
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.frank.mactempbar", category: "lifecycle")
    }

    /// Records one snapshot. `publishing` (popover open) fires
    /// `objectWillChange`; closed, recording stays silent (perf).
    func record(_ snapshot: Snapshot, publishing: Bool = false) {
        guard !paused else { return }
        // One gap marker is enough: never stack two (resume + wakeGap guard).
        if snapshot.isGap, snapshots.last?.isGap == true {
            lifecycleLog.log("record gap skipped, previous point is already a gap")
            return
        }
        let epoch = String(format: "%.3f", snapshot.date.timeIntervalSince1970)
        if snapshot.isGap {
            lifecycleLog.log("record date \(epoch, privacy: .public) gap")
        } else if let last = snapshots.last {
            let delta = String(format: "%.3f", snapshot.date.timeIntervalSince(last.date))
            lifecycleLog.log("record date \(epoch, privacy: .public) delta \(delta, privacy: .public)s")
        } else {
            lifecycleLog.log("record date \(epoch, privacy: .public) first")
        }
        append(snapshot)
        if publishing { objectWillChange.send() }
    }

    /// Popover about to open: publish the silently-collected history once.
    func refresh() {
        objectWillChange.send()
    }

    /// Pauses recording (sleep/lock) or resumes it (wake/unlock) with a gap.
    func setPaused(_ value: Bool) {
        guard value != paused else { return }
        paused = value
        guard !value else { return }
        // All-nil gap marker (never the previous snapshot's values), routed
        // through record so it is logged and deduplicated.
        record(Snapshot(date: Date(), cpuTemp: nil, cpuSource: nil, gpuTemp: nil,
                        gpuSource: nil, systemPowerW: nil, powerSource: nil,
                        fans: [], details: []))
    }

    /// Snapshots of the last `seconds` (diagnostics export, T2.8).
    func recentSnapshots(seconds: TimeInterval = 60) -> [Snapshot] {
        let cutoff = Date().addingTimeInterval(-seconds)
        return snapshots.filter { $0.date >= cutoff }
    }

    private func append(_ snapshot: Snapshot) {
        snapshots.append(snapshot)
        if snapshots.count > Self.capacity {
            snapshots.removeFirst(snapshots.count - Self.capacity)
        }
    }

    /// The popover series: CPU / GPU / power plus one series per fan index
    /// seen in the history — fan count follows the snapshots (1 or 2).
    /// Titles follow the current language; temperature values are converted
    /// for display only (T2.5).
    func series(_ settings: AppSettings) -> [MetricSeries] {
        let tempUnit = settings.temperatureUnitSymbol
        // Minimum spans in display units: 2 °C == 3.6 °F.
        let tempSpan = settings.unit == .fahrenheit ? 3.6 : 2.0
        let interval = TimeInterval(settings.refreshInterval)
        let now = Date()
        // The buffer is count-based (300 samples), so at slow refresh rates or
        // across sleep gaps it reaches back further than the chart's 10-minute
        // x-domain. Points outside the domain are drawn outside the plot area
        // (over the value text), and would skew the min–max range: keep only
        // the visible window.
        let cutoff = now.addingTimeInterval(-MetricSeries.windowSeconds)
        let visible = snapshots.filter { $0.date >= cutoff }
        func make(_ id: String, _ title: String, _ unit: String, _ minSpan: Double,
                  _ value: (Snapshot) -> Double?) -> MetricSeries {
            MetricSeries(id: id, title: title, unit: unit,
                         points: visible.map { SparkPoint(date: $0.date, value: value($0)) },
                         minSpan: minSpan, interval: interval, now: now)
        }
        var result = [
            make("cpuTemp", "CPU", tempUnit, tempSpan) { settings.displayTemperature($0.cpuTemp) },
            make("gpuTemp", "GPU", tempUnit, tempSpan) { settings.displayTemperature($0.gpuTemp) },
            make("power", settings.string(.power), "W", 2.0) { $0.systemPowerW },
        ]
        let fanIndices = Set(snapshots.flatMap { $0.fans.map(\.index) }).sorted()
        for index in fanIndices {
            result.append(make("fan\(index)", fanTitle(index, settings), " rpm", 300) {
                $0.fans.first { $0.index == index }?.rpm
            })
        }
        return result
    }

    /// "风扇1" / "Fan 1" — same wording as the popover row titles.
    private func fanTitle(_ index: Int, _ settings: AppSettings) -> String {
        let word = settings.string(.fan)
        return settings.language == .zh ? "\(word)\(index)" : "\(word) \(index)"
    }
}
