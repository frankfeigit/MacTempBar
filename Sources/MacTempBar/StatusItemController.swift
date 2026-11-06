import AppKit

import SensorCore

/// Renders Sampler snapshots into the menu-bar item (T2.2).
///
/// Snapshots arrive from the Sampler actor's background loop; this class is
/// `@MainActor`, so every `NSStatusItem` update hops back to the main thread.
/// Default layout `52° 47° 18W 2150`; unreadable items show `--`.
@MainActor
final class StatusItemController {
    /// Menu-bar item toggles; wired to settings in a later task.
    var showsCPU = true
    var showsGPU = true
    var showsPower = true
    var showsFan = true

    private let statusItem: NSStatusItem
    private let sampler: Sampler
    private var streamTask: Task<Void, Never>?

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    init(sampler: Sampler = Sampler()) {
        self.sampler = sampler
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        render("--")
    }

    /// Starts the Sampler and keeps the button title in sync with its stream.
    func start() {
        guard streamTask == nil else { return }
        let sampler = self.sampler
        let stream = sampler.snapshots
        streamTask = Task { [weak self] in
            await sampler.start()
            for await snapshot in stream {
                // The Task inherits this class's @MainActor context, so the
                // NSStatusItem update already runs on the main thread.
                self?.update(snapshot)
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        Task { await sampler.stop() }
    }

    // MARK: - Rendering

    private func update(_ snapshot: Snapshot) {
        var parts: [String] = []
        if showsCPU { parts.append(Self.celsius(snapshot.cpuTemp)) }
        if showsGPU { parts.append(Self.celsius(snapshot.gpuTemp)) }
        if showsPower {
            parts.append(snapshot.systemPowerW.map { "\(Int($0.rounded()))W" } ?? "--")
        }
        if showsFan { parts.append(Self.fanText(snapshot)) }
        render(parts.isEmpty ? "--" : parts.joined(separator: " "))
    }

    private func render(_ text: String) {
        statusItem.button?.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: Self.font,
            .foregroundColor: NSColor.labelColor,
        ])
    }

    private static func celsius(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))°" } ?? "--"
    }

    /// With several fans the fastest one wins; a parked fan (0 rpm) is a
    /// real reading, not `--`.
    private static func fanText(_ snapshot: Snapshot) -> String {
        guard let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm }) else { return "--" }
        return String(format: "%.0f", fan.rpm)
    }
}
