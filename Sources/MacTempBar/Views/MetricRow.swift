import SwiftUI

import SensorCore

/// One metric block: title, large value, small source line (T2.3).
struct MetricRow: View {
    let title: String
    let value: String
    /// Small gray source line, e.g. "SMC PSTR · system" / "GPU (nearby sensor)".
    var source: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .frame(width: 40, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                if let source {
                    Text(source)
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8) // shrink before ever truncating
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Formats Snapshot source labels for the popover's small text.
enum SourceText {
    /// "SMC PSTR · system"; IOReport entries carry the "SoC" scope (§3).
    static func power(_ label: SourceLabel?) -> String? {
        guard let label else { return nil }
        return "\(label.kind.rawValue.uppercased()) \(label.detail) · \(label.scope)"
    }
}
