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
    @State private var showAllSensors = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MetricRow(title: "CPU", value: celsius(store.snapshot?.cpuTemp),
                      source: store.snapshot?.cpuSource)
            MetricRow(title: "GPU", value: celsius(store.snapshot?.gpuTemp),
                      source: store.snapshot?.gpuSource)
            MetricRow(title: "功耗", value: watts(store.snapshot?.systemPowerW),
                      source: SourceText.power(store.snapshot?.powerSource))
            fans
            Divider()
            ForEach(history.series()) { series in
                SparklineView(series: series)
            }
            Divider()
            DisclosureGroup("全部传感器", isExpanded: $showAllSensors) {
                details
            }
            .font(.system(size: 11))
            HStack {
                Button("设置…") {} // settings window arrives in a later task
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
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
                    MetricRow(title: "风扇\(fan.index)",
                              value: fan.rpm == 0 ? "停转" : "\(Int(fan.rpm.rounded())) rpm",
                              source: Self.fanLimits(fan))
                }
            } else {
                MetricRow(title: "风扇", value: "--", source: nil)
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        let entries = store.snapshot?.details ?? []
        if entries.isEmpty {
            Text("无数据（采样中…）")
                .font(.system(size: 9))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(entries, id: \.label) { entry in
                    HStack {
                        Text(entry.label)
                        Spacer()
                        Text(Self.formatted(entry))
                            .foregroundColor(.secondary)
                    }
                    .font(.system(size: 9))
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Formatting

    private func celsius(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))°C" } ?? "--"
    }

    private func watts(_ value: Double?) -> String {
        value.map { String(format: "%.1fW", $0) } ?? "--"
    }

    /// Profile units: "W" → "4.9 W", "C" → "52.7°C"; anything else bare.
    private static func formatted(_ entry: DetailReading) -> String {
        let value = String(format: "%.1f", entry.value)
        switch entry.unit {
        case "W": return "\(value) W"
        case "C": return "\(value)°C"
        default: return value
        }
    }

    /// "最低 1200 – 最高 7200 rpm"; partial limits degrade gracefully.
    private static func fanLimits(_ fan: FanReading) -> String? {
        func rpm(_ value: Double?) -> String? { value.map { String(Int($0.rounded())) } }
        switch (rpm(fan.min), rpm(fan.max)) {
        case let (min?, max?): return "最低 \(min) – 最高 \(max) rpm"
        case let (min?, nil): return "最低 \(min) rpm"
        case let (nil, max?): return "最高 \(max) rpm"
        case (nil, nil): return nil
        }
    }
}
