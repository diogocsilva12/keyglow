import AppKit
import KeyGlowCore
import SwiftUI

@main
struct KeyGlowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("KeyGlow", systemImage: "light.max") {
            if let controller = delegate.controller {
                PanelView(controller: controller, updater: delegate.updater)
            } else {
                UnsupportedView(updater: delegate.updater)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = SystemBacklight().map {
        LightingController(backlight: $0, keyPresses: BuiltInKeyPressDetector(), music: SystemMusicListener(),
                           battery: SystemBattery())
    }

    let updater = Updater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(didFallAsleep), name: name, object: nil)
        }
        // A background wake leaves the display off, so only the display waking counts.
        center.addObserver(self, selector: #selector(didWake),
                           name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutDown()
    }

    @objc private func didFallAsleep() { controller?.setAsleep(true) }
    @objc private func didWake() { controller?.setAsleep(false) }
}
