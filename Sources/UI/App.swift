import AppKit
import SwiftUI

struct ThrumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(model)
                .environmentObject(model.music)
                .environmentObject(model.speaker)
                .environmentObject(model.updater)
        } label: {
            Image(systemName: model.enabled ? "hand.point.up.braille.fill" : "hand.point.up.braille")
                .accessibilityLabel("Thrum")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        if !AppModel.shared.hasSeenWelcome {
            WelcomeWindow.show()
        }
    }
}
