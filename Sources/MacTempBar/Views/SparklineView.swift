import Charts
import SwiftUI

/// Mini line chart for one metric, shown inline on its metric row: no axis
/// text, the window's min–max in small type below the chart. `nil` samples
/// split the line into segments, so missing values leave a gap instead of
/// being drawn as 0.
struct SparklineView: View {
    let series: MetricSeries

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            chart
                .frame(width: 90, height: 26)

            Text(series.rangeText)
                .font(.system(size: 8))
                .foregroundColor(.secondary)
        }
    }

    /// The line plot with the padded [min, max] y-domain applied.
    @ViewBuilder
    private var chart: some View {
        let plot = Chart {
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
        if let domain = series.yDomain {
            plot.chartYScale(domain: domain)
        } else {
            plot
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
