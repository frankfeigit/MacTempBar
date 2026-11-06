import Charts
import SwiftUI

/// Mini line chart for one metric, shown inline on its metric row: no axis
/// text, the window's min–max in small type below the chart. The x-axis is
/// the snapshot timestamps, fixed to the last 10 minutes. A line breaks at
/// `nil` samples and wherever two neighbours are more than 2.5 × the
/// sampling interval apart — sleep, screen lock and stalls all leave a gap.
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
            ForEach(Array(Self.segments(from: series.points, interval: series.interval).enumerated()), id: \.offset) { _, segment in
                ForEach(segment, id: \.date) { point in
                    LineMark(x: .value("时间", point.date), y: .value(series.title, point.value))
                        .foregroundStyle(.blue)
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartXScale(domain: series.xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        if let domain = series.yDomain {
            plot.chartYScale(domain: domain)
        } else {
            plot
        }
    }

    /// Maximal runs of consecutive readable points; a run ends at a `nil`
    /// value or when the timestamp gap exceeds 2.5 × `interval`. Runs of a
    /// single point cannot draw a line and are dropped.
    static func segments(from points: [SparkPoint],
                         interval: TimeInterval) -> [[DateValue]] {
        var segments: [[DateValue]] = []
        var current: [DateValue] = []
        for point in points {
            let breaks = point.value == nil
                || (current.last.map { point.date.timeIntervalSince($0.date) > 2.5 * interval } ?? false)
            if breaks {
                if current.count >= 2 { segments.append(current) }
                current = []
            }
            if let value = point.value {
                current.append(DateValue(date: point.date, value: value))
            }
        }
        if current.count >= 2 { segments.append(current) }
        return segments
    }

    struct DateValue: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }
}
