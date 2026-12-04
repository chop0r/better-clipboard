import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(ProcessInfo.processInfo.environment["BC_TEST_MODE"] == "1" ? .regular : .accessory)
app.run()
