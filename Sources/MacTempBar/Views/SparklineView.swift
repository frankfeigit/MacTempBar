import Charts
import SwiftUI

/// Mini line chart for one metric, shown inline on its metric row: no axis
/// text, the window's min–max in small type below the chart. The x-axis is
/// the snapshot timestamps, spanning the last 10 minutes but starting at the
/// first sample when there is less data. A line breaks at
/// `nil` samples and wherever two neighbours are more than 2.5 × the
/// sampling interval apart — sleep, screen lock and stalls all leave a gap.
struct SparklineView: View {
    let series: MetricSeries

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            chart
                .frame(width: 90, height: 26)
                // Swift Charts does not clip marks outside its scale domains;
                // never let the line spill over the value text.
                .clipped()

            Text(series.rangeText)
                .font(.system(size: 8))
                .foregroundColor(.secondary)
        }
    }

    /// The line plot with the padded [min, max] y-domain applied.
    private var chart: some View {
        Chart {
            ForEach(Array(Self.segments(from: series.points, interval: series.interval).enumerated()), id: \.offset) { index, segment in
                ForEach(segment, id: \.date) { point in
                    // Per-segment series id: without it Swift Charts merges
                    // every segment into one line and bridges the gaps.
                    LineMark(x: .value("时间", point.date), y: .value(series.title, point.value),
                             series: .value("segment", index))
                        .foregroundStyle(.blue)
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .modifier(Self.XScale(xDomain: series.xDomain))
        .modifier(Self.YScale(yDomain: series.yDomain))
    }

    /// Scales applied only when a domain exists; the x left edge grows out
    /// from the first sample (see `MetricSeries.xDomain`).
    private struct XScale: ViewModifier {
        let xDomain: ClosedRange<Date>?
        @ViewBuilder func body(content: Content) -> some View {
            if let xDomain { content.chartXScale(domain: xDomain) } else { content }
        }
    }

    private struct YScale: ViewModifier {
        let yDomain: ClosedRange<Double>?
        @ViewBuilder func body(content: Content) -> some View {
            if let yDomain { content.chartYScale(domain: yDomain) } else { content }
        }
    }

    /// Maximal runs of consecutive readable points; a run ends at a `nil`
    /// value or when the timestamp gap exceeds 2.5 × `interval`. Single-point
    /// runs are kept: they draw nothing on their own, but keep the split
    /// count honest (a 60 s gap between two points ⇒ two segments).
    static func segments(from points: [SparkPoint],
                         interval: TimeInterval) -> [[DateValue]] {
        var segments: [[DateValue]] = []
        var current: [DateValue] = []
        for point in points {
            let breaks = point.value == nil
                || (current.last.map { point.date.timeIntervalSince($0.date) > 2.5 * interval } ?? false)
            if breaks, !current.isEmpty {
                segments.append(current)
                current = []
            }
            if let value = point.value {
                current.append(DateValue(date: point.date, value: value))
            }
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    struct DateValue: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }
}
