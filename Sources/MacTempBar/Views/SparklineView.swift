import Charts
import SwiftUI

/// Mini line chart for one metric (T2.4): no axis text, only the window's
/// min/max on the right. `nil` samples split the line into segments, so
/// missing values leave a gap instead of being drawn as 0.
struct SparklineView: View {
    let series: MetricSeries

    var body: some View {
        HStack(spacing: 6) {
            Chart {
                ForEach(Array(Self.segments(from: series.points).enumerated()), id: \.offset) { _, segment in
                    ForEach(segment, id: \.date) { point in
                        LineMark(x: .value("时间", point.date), y: .value(series.title, point.value))
                            .foregroundStyle(.blue)
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 32)

            VStack(alignment: .trailing, spacing: 2) {
                Text(series.format(series.maxValue))
                Text(series.format(series.minValue))
                    .foregroundColor(.secondary)
            }
            .font(.system(size: 8))
            .frame(width: 34, alignment: .trailing)
        }
    }

    /// Maximal runs of consecutive non-nil points; each run is one line.
    private static func segments(from points: [SparkPoint]) -> [[DateValue]] {
        var segments: [[DateValue]] = []
        var current: [DateValue] = []
        for point in points {
            if let value = point.value {
                current.append(DateValue(date: point.date, value: value))
            } else if current.count >= 2 {
                segments.append(current)
                current = []
            } else {
                current = []
            }
        }
        if current.count >= 2 { segments.append(current) }
        return segments
    }

    private struct DateValue: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }
}
