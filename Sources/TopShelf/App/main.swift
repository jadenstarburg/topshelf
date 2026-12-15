import AppKit

// A closed hook socket must never take the app down.
signal(SIGPIPE, SIG_IGN)

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
// Accessory = no Dock icon, no app menu; it lives in the notch and the menu bar.
application.setActivationPolicy(.accessory)
application.run()
