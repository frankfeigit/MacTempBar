import AppKit

import SensorCore

/// App lifecycle; owns the menu-bar controller (T2.2).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Smoke test: the bundled SensorCore resource bundle must resolve in the .app.
        let info = MachineInfo.current
        NSLog("MacTempBar profile: \(ProfileStore.profile(for: info).map(\.id) ?? "heuristic")")

        let controller = StatusItemController()
        controller.start()
        self.controller = controller
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
    }
}
