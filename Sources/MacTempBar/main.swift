// MacTempBar menu bar app (T2.1 skeleton).
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu-bar only, never in the Dock
app.run()
