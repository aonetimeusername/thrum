import AppKit
import SwiftUI

/// The menu under the menu bar icon: an ordinary macOS menu. Quick switches here,
/// everything finer in the Settings window.
struct MenuContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        if let release = updater.available {
            Button(tr("Update to \(release.version)…", "Обновить до \(release.version)…")) {
                NSWorkspace.shared.open(release.page)
            }
            Divider()
        }
        Toggle(tr("Thrum On", "Thrum включён"), isOn: $model.enabled)
        Divider()
        Section(tr("Feel", "Ощущения")) {
            Toggle(tr("Scroll Ticks", "Щелчки при скролле"), isOn: $model.scrollOn)
            Toggle(tr("Pinch & Rotate", "Зум и поворот"), isOn: $model.zoomOn)
            Toggle(tr("Swipes", "Свайпы"), isOn: $model.swipeOn)
            Toggle(tr("Screen Edges", "Края экрана"), isOn: $model.edgesOn)
            Toggle(tr("Feel Buttons", "Кнопки наощупь"), isOn: $model.hoverOn)
            Toggle(tr("Ribbed Pointer", "Рифлёный курсор"), isOn: $model.textureOn)
        }
        Section(tr("Music", "Музыка")) {
            Toggle(tr("Beat Haptics", "Вибрация под музыку"), isOn: $model.musicOn)
        }
        Divider()
        Picker(tr("Strength", "Сила"), selection: strength) {
            Text(tr("Soft", "Мягко")).tag(0.6)
            Text(tr("Normal", "Обычно")).tag(1.0)
            Text(tr("Strong", "Сильно")).tag(1.5)
        }
        if model.needsAccessibility {
            Divider()
            Button(tr("Allow Accessibility Access…", "Разрешить «Универсальный доступ»…")) { model.askForAccessibility() }
        }
        Divider()
        Button(tr("Feel It", "Пощупать")) { model.demo() }
        Button(tr("Settings…", "Настройки…")) { SettingsWindow.show() }
            .keyboardShortcut(",")
        if model.showUncorkCard {
            Divider()
            Menu(tr("Also from Us: Uncork", "Ещё от нас: Uncork")) {
                Button(tr("Windows Games from Steam on This Mac…", "Windows-игры из Steam на этом маке…")) { model.openUncork("card") }
                Button(tr("Don't Show Again", "Больше не показывать")) { model.dismissUncorkCard() }
            }
        }
        Divider()
        Button(tr("Quit Thrum", "Выйти из Thrum")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// The overall strength as three steps; a value set by the slider in Settings shows no check mark.
    private var strength: Binding<Double> {
        Binding(get: {
            [0.6, 1.0, 1.5].first { abs($0 - model.masterStrength) < 0.05 } ?? -1
        }, set: { model.masterStrength = $0 })
    }
}
