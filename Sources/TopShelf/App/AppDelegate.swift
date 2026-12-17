import AppKit
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel.shared
    private var controller: NotchController?
    private var statusItem: NSStatusItem?
    private var smokeTest: SmokeTest?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isSmokeTest = CommandLine.arguments.contains("--smoke-test")

        // Diagnostics for replies into Claude Desktop (see DesktopBridge).
        if CommandLine.arguments.contains("--ax-dump-claude") {
            DesktopBridge.dump()
            exit(0)
        }

        // Two copies would fight over the hook socket.
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
            NSApp.terminate(nil)
            return
        }

        model.start(smokeTest: isSmokeTest)

        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 380))
        let root = NotchRootView(
            state: model.notch,
            nowPlaying: model.nowPlaying,
            agents: model.agents,
            timer: model.timer,
            inbox: model.inbox,
            model: model,
            calendar: model.calendar,
            camera: model.camera
        )
        let hosting = FirstMouseHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.setScreenSafeAreaIgnored(true)
        hosting.frame = NSRect(x: 0, y: 0, width: 760, height: 380)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        let controller = NotchController(state: model.notch, panel: panel)
        model.attach(controller)
        controller.start()
        self.controller = controller

        setUpStatusItem()

        if isSmokeTest {
            let test = SmokeTest(model: model, controller: controller, panel: panel)
            smokeTest = test
            test.run()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        model.stop()
    }

    // MARK: - Menu bar item

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "TopShelf")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open TopShelf", action: #selector(openIsland), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TopShelf", action: #selector(quit), keyEquivalent: "q").target = self
        item.menu = menu
        statusItem = item
    }

    @objc private func openIsland() {
        controller?.peek(tab: .home, seconds: 6)
    }

    @objc private func openSettings() {
        controller?.peek(tab: .settings, seconds: 10)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// Launch-at-login, via the modern ServiceManagement API (shows up in
/// System Settings > General > Login Items).
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("TopShelf: login item change failed: %@", error.localizedDescription)
        }
    }
}
