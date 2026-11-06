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
    /// Smallest y-domain span in display units (never start from 0).
    let minSpan: Double

    var minValue: Double? { points.compactMap(\.value).min() }
    var maxValue: Double? { points.compactMap(\.value).max() }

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
        // Minimum spans in display units: 2 °C == 3.6 °F.
        let tempSpan = settings.unit == .fahrenheit ? 3.6 : 2.0
        return [
            MetricSeries(id: "cpuTemp", title: "CPU", unit: tempUnit,
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: settings.displayTemperature($0.cpuTemp))
                         }, minSpan: tempSpan),
            MetricSeries(id: "gpuTemp", title: "GPU", unit: tempUnit,
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: settings.displayTemperature($0.gpuTemp))
                         }, minSpan: tempSpan),
            MetricSeries(id: "power", title: settings.string(.power), unit: "W",
                         points: snapshots.map { SparkPoint(date: $0.date, value: $0.systemPowerW) },
                         minSpan: 2.0),
            MetricSeries(id: "fan", title: settings.string(.fan), unit: " rpm",
                         points: snapshots.map {
                             SparkPoint(date: $0.date, value: $0.fans.map(\.rpm).max())
                         }, minSpan: 300),
        ]
    }
}
