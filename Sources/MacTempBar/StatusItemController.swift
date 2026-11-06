import AppKit
import SwiftUI

import SensorCore

/// Renders Sampler snapshots into the menu-bar item (T2.2) and toggles the
/// details popover (T2.3).
///
/// Snapshots arrive from the Sampler actor's background loop; this class is
/// `@MainActor`, so every `NSStatusItem` update hops back to the main thread.
/// Default layout `52° 47° 18W 2150`; unreadable items show `--`.
@MainActor
final class StatusItemController: NSObject {
    /// Menu-bar item toggles; wired to settings in a later task.
    var showsCPU = true
    var showsGPU = true
    var showsPower = true
    var showsFan = true

    private let statusItem: NSStatusItem
    private let sampler: Sampler
    private var streamTask: Task<Void, Never>?

    private let store = SnapshotStore()
    private let history = HistoryStore()
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(store: store, history: history))
        popover.delegate = self
        return popover
    }()

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    init(sampler: Sampler = Sampler()) {
        self.sampler = sampler
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover(_:))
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
        popover.close()
        Task { await sampler.stop() }
    }

    // MARK: - Popover

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Rendering

    private func update(_ snapshot: Snapshot) {
        store.snapshot = snapshot
        history.record(snapshot) // keeps filling while the popover is closed
        var parts: [String] = []
        if showsCPU { parts.append(Self.prefixed("C", snapshot.cpuTemp, "°")) }
        if showsGPU { parts.append(Self.prefixed("G", snapshot.gpuTemp, "°")) }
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

    /// `C54°` / `C--` — prefixed so the four values stay distinguishable.
    private static func prefixed(_ prefix: String, _ value: Double?, _ unit: String) -> String {
        guard let value else { return "\(prefix)--" }
        return "\(prefix)\(Int(value.rounded()))\(unit)"
    }

    /// With several fans the fastest one wins; a parked fan (0 rpm) is a
    /// real reading (`F0`), not `F--`.
    private static func fanText(_ snapshot: Snapshot) -> String {
        guard let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm }) else { return "F--" }
        return "F\(Int(fan.rpm.rounded()))"
    }
}

// MARK: - NSPopoverDelegate

extension StatusItemController: NSPopoverDelegate {
    /// Detailed reads (popover's "全部传感器") only while it is open.
    nonisolated func popoverWillShow(_ notification: Notification) {
        Task { await sampler.setDetailed(true) }
    }

    /// The disclosure control would otherwise grab keyboard focus and show a
    /// stray blue focus ring (macOS 13-compatible: clear the first responder).
    nonisolated func popoverDidShow(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        Task { @MainActor in
            popover.contentViewController?.view.window?.makeFirstResponder(nil)
        }
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        Task { await sampler.setDetailed(false) }
    }
}
