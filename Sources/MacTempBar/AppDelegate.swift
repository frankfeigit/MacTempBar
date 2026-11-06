import AppKit

import SensorCore

/// App lifecycle; T2.2 replaces the placeholder status item with
/// StatusItemController wired to the Sampler.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "—"
        statusItem = item

        // Prove the bundled SensorCore resource bundle resolves inside the .app.
        let info = MachineInfo.current
        NSLog("MacTempBar profile: \(ProfileStore.profile(for: info).map(\.id) ?? "heuristic")")
    }
}
