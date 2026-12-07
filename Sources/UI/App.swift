import AppKit
import SwiftUI

struct ThrumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model, updater: model.updater)
        } label: {
            Image(systemName: model.enabled ? "hand.point.up.braille.fill" : "hand.point.up.braille")
                .accessibilityLabel("Thrum")
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        if !AppModel.shared.hasSeenWelcome {
            WelcomeWindow.show()
        }
    }

    /// Opening Thrum again from Finder or Spotlight while it runs shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.show()
        return false
    }
}
