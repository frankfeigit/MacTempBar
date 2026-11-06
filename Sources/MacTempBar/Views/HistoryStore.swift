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

    @Published private(set) var snapshots: [Snapshot] = []

    func record(_ snapshot: Snapshot) {
        snapshots.append(snapshot)
        if snapshots.count > Self.capacity {
            snapshots.removeFirst(snapshots.count - Self.capacity)
        }
    }

    /// The four popover series, oldest → newest. Titles follow the current
    /// language; temperature values are converted for display only (T2.5).
    func series(_ settings: AppSettings) -> [MetricSeries] {
        let tempUnit = settings.temperatureUnitSymbol
        return [
            MetricSeries(id: "cpuTemp", title: "CPU", unit: tempUnit,
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: settings.displayTemperature($0.cpuTemp))
                         }),
            MetricSeries(id: "gpuTemp", title: "GPU", unit: tempUnit,
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: settings.displayTemperature($0.gpuTemp))
                         }),
            MetricSeries(id: "power", title: settings.string(.power), unit: "W",
                         points: snapshots.map { SparkPoint(date: $0.date, value: $0.systemPowerW) }),
            MetricSeries(id: "fan", title: settings.string(.fan), unit: " rpm",
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: $0.fans.map(\.rpm).max())
                         }),
        ]
    }
}
