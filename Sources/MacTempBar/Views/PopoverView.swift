import SwiftUI

import SensorCore

/// Observable bridge: StatusItemController pushes the latest snapshot here
/// while the popover is open.
@MainActor
final class SnapshotStore: ObservableObject {
    @Published var snapshot: Snapshot?
}

/// Popover content: CPU / GPU / power / fan blocks, expandable "全部传感器"
/// list from `Snapshot.details`, and 设置…/退出 buttons (T2.3).
/// The menu-bar title already shows the values; this view never creates a
/// second status item.
struct PopoverView: View {
    @ObservedObject var store: SnapshotStore
    @ObservedObject var history: HistoryStore
    @ObservedObject var settings: AppSettings
    var openSettings: () -> Void
    var exportDiagnostics: () -> Void
    /// Popover height cap: 85 % of the screen the status item lives on.
    var maxHeightProvider: () -> CGFloat
    @State private var showAllSensors = false

    var body: some View {
        let lines = sparklines
        VStack(alignment: .leading, spacing: 8) {
            metricRow("CPU", temperature(store.snapshot?.cpuTemp),
                      store.snapshot?.cpuSource, lines["cpuTemp"])
            metricRow("GPU", temperature(store.snapshot?.gpuTemp),
                      store.snapshot?.gpuSource, lines["gpuTemp"])
            metricRow(settings.string(.power), watts(store.snapshot?.systemPowerW),
                      SourceText.power(store.snapshot?.powerSource), lines["power"])
            fans(lines)
            Divider()
            DisclosureGroup(settings.string(.allSensors), isExpanded: $showAllSensors) {
                // Scrolls when the capped popover height is reached; the four
                // metric rows above keep their fixed size and stay visible.
                ScrollView {
                    details
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 11))
            HStack {
                Button(settings.string(.settingsButton)) { openSettings() }
                Button(settings.string(.exportDiagnostics)) { exportDiagnostics() }
                Spacer()
                Button(settings.string(.quit)) { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 320)
        .frame(maxHeight: maxHeightProvider())
    }

    // MARK: - Sections

    /// One row: title, large value + source, inline sparkline on the right.
    /// The chart + min–max block is vertically centered against the value.
    private func metricRow(_ title: String, _ value: String,
                           _ source: String?, _ series: MetricSeries?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            MetricRow(title: title, value: value, source: source)
            if let series { SparklineView(series: series) }
        }
    }

    /// The fan rows; each fan carries its own rpm sparkline.
    private func fans(_ lines: [String: MetricSeries]) -> some View {
        Group {
            if let fans = store.snapshot?.fans, !fans.isEmpty {
                ForEach(fans, id: \.index) { fan in
                    HStack(alignment: .center, spacing: 8) {
                        MetricRow(title: fanTitle(fan.index),
                                  value: fan.rpm == 0 ? settings.string(.stopped)
                                                      : "\(Int(fan.rpm.rounded())) rpm",
                                  source: fanLimits(fan))
                        if let fanSeries = lines["fan\(fan.index)"] {
                            SparklineView(series: fanSeries)
                        }
                    }
                }
            } else {
                MetricRow(title: settings.string(.fan), value: "--", source: nil)
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        let entries = store.snapshot?.details ?? []
        if entries.isEmpty {
            Text(settings.string(.noDataSampling))
                .font(.system(size: 9))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(entries, id: \.label) { entry in
                    HStack {
                        Text(entry.label)
                        Spacer()
                        Text(formatted(entry))
                            .foregroundColor(.secondary)
                    }
                    .font(.system(size: 9))
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Formatting

    /// The four history series keyed by id, for the inline sparklines.
    private var sparklines: [String: MetricSeries] {
        Dictionary(uniqueKeysWithValues: history.series(settings).map { ($0.id, $0) })
    }

    /// "风扇1" / "Fan 1" — the space only reads well in English.
    private func fanTitle(_ index: Int) -> String {
        let word = settings.string(.fan)
        return settings.language == .zh ? "\(word)\(index)" : "\(word) \(index)"
    }

    /// Large value; °F conversion is display-only (T2.5).
    private func temperature(_ celsius: Double?) -> String {
        guard let celsius, let shown = settings.displayTemperature(celsius) else { return "--" }
        return "\(Int(shown.rounded()))\(settings.temperatureUnitSymbol)"
    }

    private func watts(_ value: Double?) -> String {
        value.map { String(format: "%.1fW", $0) } ?? "--"
    }

    /// Profile units: "W" → "4.9 W", "C" → "52.7°C" (or °F); anything else bare.
    private func formatted(_ entry: DetailReading) -> String {
        let value: Double
        let symbol: String
        if entry.unit == "C" {
            value = settings.displayTemperature(entry.value) ?? entry.value
            symbol = settings.temperatureUnitSymbol
        } else {
            value = entry.value
            symbol = entry.unit == "W" ? " W" : ""
        }
        return String(format: "%.1f%@", value, symbol)
    }

    /// "最低 1200 – 最高 7200 rpm" / "min 1200 – max 7200 rpm".
    private func fanLimits(_ fan: FanReading) -> String? {
        func rpm(_ value: Double?) -> String? { value.map { String(Int($0.rounded())) } }
        let minWord = settings.string(.minWord)
        let maxWord = settings.string(.maxWord)
        switch (rpm(fan.min), rpm(fan.max)) {
        case let (min?, max?): return "\(minWord) \(min) – \(maxWord) \(max) rpm"
        case let (min?, nil): return "\(minWord) \(min) rpm"
        case let (nil, max?): return "\(maxWord) \(max) rpm"
        case (nil, nil): return nil
        }
    }
}
