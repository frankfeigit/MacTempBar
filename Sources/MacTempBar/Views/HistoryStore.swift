import Foundation

import SensorCore

/// One chartable point; `value == nil` renders as a gap, never as 0.
struct SparkPoint {
    let date: Date
    let value: Double?
}

/// A metric's recent history for the popover sparklines (T2.4).
struct MetricSeries: Identifiable {
    let id: String
    let title: String
    let unit: String
    let points: [SparkPoint]

    var minValue: Double? { points.compactMap(\.value).min() }
    var maxValue: Double? { points.compactMap(\.value).max() }

    func format(_ value: Double?) -> String {
        guard let value else { return "--" }
        return String(format: "%.1f%@", value, unit)
    }
}

/// Sliding-window buffer of the latest 300 snapshots (~10 min at 2 s).
/// Fed from the Sampler stream, so it keeps recording while the popover is
/// closed; opening the popover shows the full window immediately.
@MainActor
final class HistoryStore: ObservableObject {
    static let capacity = 300

    @Published private(set) var snapshots: [Snapshot] = []

    func record(_ snapshot: Snapshot) {
        snapshots.append(snapshot)
        if snapshots.count > Self.capacity {
            snapshots.removeFirst(snapshots.count - Self.capacity)
        }
    }

    /// The four popover series, oldest → newest.
    func series() -> [MetricSeries] {
        [
            MetricSeries(id: "cpuTemp", title: "CPU", unit: "°C",
                         points: snapshots.map { SparkPoint(date: $0.date, value: $0.cpuTemp) }),
            MetricSeries(id: "gpuTemp", title: "GPU", unit: "°C",
                         points: snapshots.map { SparkPoint(date: $0.date, value: $0.gpuTemp) }),
            MetricSeries(id: "power", title: "功耗", unit: "W",
                         points: snapshots.map { SparkPoint(date: $0.date, value: $0.systemPowerW) }),
            MetricSeries(id: "fan", title: "风扇", unit: " rpm",
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: $0.fans.map(\.rpm).max())
                         }),
        ]
    }
}
