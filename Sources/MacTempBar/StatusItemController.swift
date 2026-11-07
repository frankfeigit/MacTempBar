import AppKit
import Combine
import os
import SwiftUI
import UniformTypeIdentifiers

import SensorCore

/// Renders Sampler snapshots into the menu-bar item (T2.2) and toggles the
/// details popover (T2.3).
///
/// Snapshots arrive from the Sampler actor's background loop; this class is
/// `@MainActor`, so every `NSStatusItem` update hops back to the main thread.
/// Menu-bar items, temperature unit and language follow `AppSettings` and
/// update immediately; unreadable items show `--`.
@MainActor
final class StatusItemController: NSObject {
    let settings = AppSettings()

    private let statusItem: NSStatusItem
    private let sampler: Sampler
    private var streamTask: Task<Void, Never>?
    private var settingsCancellable: AnyCancellable?

    private let store = SnapshotStore()
    private let history = HistoryStore()
    private var lastSnapshot: Snapshot?
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(store: store, history: history, settings: settings,
                                  openSettings: { [weak self] in self?.openSettings() },
                                  exportDiagnostics: { [weak self] in self?.exportDiagnostics() },
                                  maxHeightProvider: { [weak self] in Self.popoverMaxHeight(button: self?.statusItem.button) }))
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
        // Any settings change (toggles, unit, language) re-renders right away.
        // objectWillChange fires just before the value changes, hence async.
        settingsCancellable = settings.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.refreshFromSettings() }
        }
    }

    /// Starts the Sampler and keeps the button title in sync with its stream.
    func start() {
        guard streamTask == nil else { return }
        let sampler = self.sampler
        let stream = sampler.snapshots
        streamTask = Task { [weak self] in
            let interval = self?.settings.refreshInterval ?? 2
            let cpuMax = self?.settings.cpuAggregate == .maximum
            await sampler.setInterval(TimeInterval(interval))
            await sampler.setCPUMaximum(cpuMax)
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

    // MARK: - Sleep & screen lock (T2.7)

    /// Lifecycle trace for diagnosing sleep gaps: `log stream --category lifecycle`.
    let lifecycleLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.frank.mactempbar",
                              category: "lifecycle")

    private var samplingPaused = false
    private var resumeTask: Task<Void, Never>?

    /// Sleep or screen lock: stop sampling; the history stops recording (the
    /// sleep window later shows as a gap in the sparklines).
    func pauseSampling() {
        guard !samplingPaused else { return }
        samplingPaused = true
        lifecycleLog.log("pauseSampling")
        resumeTask?.cancel()
        history.setPaused(true)
        Task { await sampler.stop() }
    }

    /// Wake or unlock: wait 2 s for the hardware to settle, then reopen
    /// SMC/IOReport. `restart()` re-selects the power source and makes the
    /// first IOReport sample baseline-only, so no sleep-energy spike.
    func resumeSampling() {
        guard samplingPaused else { return }
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, self.samplingPaused else { return }
            self.samplingPaused = false
            self.lifecycleLog.log("resumeSampling after wake/unlock")
            self.history.setPaused(false) // records the sleep gap
            await self.sampler.restart()
        }
    }

    // MARK: - Popover

    /// Cap: 85 % of the visible height of the screen the status item lives
    /// on (the popover must never run off the top of a small display).
    private static func popoverMaxHeight(button: NSStatusBarButton?) -> CGFloat {
        let screen = button?.window?.screen ?? NSScreen.main
        return (screen?.visibleFrame.height ?? 900) * 0.85
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Diagnostics export (T2.8)

    private var exportTask: Task<Void, Never>?

    /// Collects a dump off the main thread (the Sampler actor blocks ~2 s in
    /// its IOReport window), then asks `NSSavePanel` where to write it.
    private func exportDiagnostics() {
        guard exportTask == nil else { return }
        let sampler = self.sampler
        let recent = history.recentSnapshots()
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        exportTask = Task { [weak self] in
            let dump = await sampler.collectDiagnostics(appVersion: appVersion, recentSnapshots: recent)
            let data = try? Diagnostics.encodeJSON(dump)
            guard let self else { return }
            self.exportTask = nil
            guard let data, let url = Self.savePanelURL() else { return }
            try? data.write(to: url)
        }
    }

    /// Save panel with the timestamped default name; nil when cancelled.
    private static func savePanelURL() -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Diagnostics.defaultFileName()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    // MARK: - Settings window

    private var settingsWindow: NSWindow?

    /// Opens the settings window; if it is already open just raise it.
    /// The app runs as `.accessory`, so it must be activated explicitly or
    /// the window would appear behind other apps' windows.
    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settings.refreshLaunchAtLoginStatus() // the switch follows the real status
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: SettingsView(settings: settings))
        let window = NSWindow(contentViewController: hosting)
        window.title = settings.string(.settingsTitle)
        window.styleMask = [.titled, .closable] // fixed width: not resizable
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Rendering

    private func update(_ snapshot: Snapshot) {
        lastSnapshot = snapshot
        // Perf: while the popover is closed nothing SwiftUI-observed changes;
        // the history records silently and refreshes once when it opens.
        let shown = popover.isShown
        if shown { store.snapshot = snapshot }
        history.record(snapshot, publishing: shown)
        render(Self.title(for: snapshot, settings: settings))
    }

    /// Settings changed: apply interval/aggregate to the Sampler and redraw
    /// the menu bar from the last snapshot (no restart needed).
    private func refreshFromSettings() {
        let sampler = self.sampler
        let interval = TimeInterval(settings.refreshInterval)
        let aggregate: Bool = (settings.cpuAggregate == .maximum)
        Task { await sampler.setInterval(interval) }
        Task { await sampler.setCPUMaximum(aggregate) }
        if let snapshot = lastSnapshot {
            render(Self.title(for: snapshot, settings: settings))
        }
    }

    /// Menu-bar title like `CPU 54° GPU 51° 10W FAN 0`. The prefixes are
    /// fixed English (never localized, and "CPU"/"GPU" cannot be misread as
    /// °C in °F mode); hidden items leave no prefix, value or spacing behind.
    static func title(for snapshot: Snapshot, settings: AppSettings) -> String {
        var parts: [String] = []
        if settings.shows(.cpu) {
            parts.append(prefixed("CPU", settings.displayTemperature(snapshot.cpuTemp), "°"))
        }
        if settings.shows(.gpu) {
            parts.append(prefixed("GPU", settings.displayTemperature(snapshot.gpuTemp), "°"))
        }
        if settings.shows(.power) {
            parts.append(snapshot.systemPowerW.map { "\(Int($0.rounded()))W" } ?? "--")
        }
        if settings.shows(.fan) { parts.append(fanText(snapshot)) }
        return parts.isEmpty ? "--" : parts.joined(separator: " ")
    }

    private func render(_ text: String) {
        // Perf: identical title (the common case between changes) — skip the
        // NSAttributedString rebuild and the status-item redraw entirely.
        guard text != lastRenderedTitle else { return }
        lastRenderedTitle = text
        statusItem.button?.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: Self.font,
            .foregroundColor: NSColor.labelColor,
        ])
    }

    private var lastRenderedTitle: String?

    /// `CPU 54°` / `CPU --` — the space keeps the prefix from reading as a unit.
    private static func prefixed(_ prefix: String, _ value: Double?, _ unit: String) -> String {
        guard let value else { return "\(prefix) --" }
        return "\(prefix) \(Int(value.rounded()))\(unit)"
    }

    /// With several fans the fastest one wins; a parked fan (0 rpm) is a
    /// real reading (`FAN 0`), not `FAN --`.
    private static func fanText(_ snapshot: Snapshot) -> String {
        guard let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm }) else { return "FAN --" }
        return "FAN \(Int(fan.rpm.rounded()))"
    }
}

// MARK: - NSPopoverDelegate

extension StatusItemController: NSPopoverDelegate {
    /// Detailed reads (popover's "全部传感器") only while it is open.
    /// Also publishes the silently-collected history once (perf).
    nonisolated func popoverWillShow(_ notification: Notification) {
        Task { @MainActor in
            store.snapshot = lastSnapshot
            history.refresh()
            await sampler.setDetailed(true)
        }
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
