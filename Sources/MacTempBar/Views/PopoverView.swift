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
    @State private var showAllSensors = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MetricRow(title: "CPU", value: temperature(store.snapshot?.cpuTemp),
                      source: store.snapshot?.cpuSource)
            MetricRow(title: "GPU", value: temperature(store.snapshot?.gpuTemp),
                      source: store.snapshot?.gpuSource)
            MetricRow(title: settings.string(.power), value: watts(store.snapshot?.systemPowerW),
                      source: SourceText.power(store.snapshot?.powerSource))
            fans
            Divider()
            ForEach(history.series(settings)) { series in
                SparklineView(series: series)
            }
            Divider()
            DisclosureGroup(settings.string(.allSensors), isExpanded: $showAllSensors) {
                details
            }
            .font(.system(size: 11))
            HStack {
                Button(settings.string(.settingsButton)) { openSettings() }
                Spacer()
                Button(settings.string(.quit)) { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 260)
    }

    // MARK: - Sections

    private var fans: some View {
        Group {
            if let fans = store.snapshot?.fans, !fans.isEmpty {
                ForEach(fans, id: \.index) { fan in
                    MetricRow(title: fanTitle(fan.index),
                              value: fan.rpm == 0 ? settings.string(.stopped)
                                                  : "\(Int(fan.rpm.rounded())) rpm",
                              source: fanLimits(fan))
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
