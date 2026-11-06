import AppKit

import SensorCore

/// App lifecycle; owns the menu-bar controller (T2.2) and pauses sampling
/// during sleep and screen lock (T2.7).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusItemController?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Smoke test: the bundled SensorCore resource bundle must resolve in the .app.
        let info = MachineInfo.current
        NSLog("MacTempBar profile: \(ProfileStore.profile(for: info).map(\.id) ?? "heuristic")")

        let controller = StatusItemController()
        controller.start()
        self.controller = controller
        observeSleepAndScreenLock()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach { workspace.removeObserver($0) }
        workspaceTokens = []
        let distributed = DistributedNotificationCenter.default()
        distributedTokens.forEach { distributed.removeObserver($0) }
        distributedTokens = []
    }

    // MARK: - Sleep & screen lock (T2.7)

    /// Sleep/lock stops the Sampler; wake/unlock restarts it after 2 s.
    private func observeSleepAndScreenLock() {
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) {
            $0.pauseSampling()
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) {
            $0.resumeSampling()
        }
        observe(DistributedNotificationCenter.default(),
                NSNotification.Name("com.apple.screenIsLocked")) { $0.pauseSampling() }
        observe(DistributedNotificationCenter.default(),
                NSNotification.Name("com.apple.screenIsUnlocked")) { $0.resumeSampling() }
    }

    /// Adds a main-thread observer for one of the two notification centers.
    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping @MainActor (StatusItemController) -> Void) {
        let isWorkspace = center === NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            guard let self, let controller = self.controller else { return }
            MainActor.assumeIsolated { action(controller) }
        }
        if isWorkspace { workspaceTokens.append(token) } else { distributedTokens.append(token) }
    }
}
