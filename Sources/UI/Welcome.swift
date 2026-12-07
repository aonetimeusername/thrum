import AppKit
import SwiftUI

/// First-launch window: what Thrum does, where it lives, and the one permission worth giving now.
struct WelcomeView: View {
    @ObservedObject var model: AppModel
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Thrum").font(Brand.name(64)).nameGlow(64)
            Text(tr("Haptics for the Mac trackpad", "Вибрация для трекпада мака"))
                .font(Brand.subline(19))
                .foregroundStyle(Brand.secondary)
                .padding(.top, 2)
            Text(tr("Your trackpad already clicks back when you click. Thrum makes it answer when you scroll, pinch, swipe, run into the edge of the screen, and, if you like, to the beat of your music.",
                    "Трекпад и так щёлкает в ответ на клик. Thrum делает так, чтобы он отвечал и на скролл, щипок, свайп, удар о край экрана, а если захочешь, и на ритм музыки."))
                .font(.system(size: 13.5))
                .foregroundStyle(Brand.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)

            VStack(alignment: .leading, spacing: 0) {
                line(tr("Scroll", "Скролл"), tr("Fine ticks under your fingers, and one knock where the page ends.",
                                                "Мелкие щелчки под пальцами и один стук там, где кончается страница."))
                line(tr("Pinch, rotate, swipe", "Щипок, поворот, свайп"), tr("Detents as you zoom; a thump when a swipe switches desktops.",
                                                                            "Щелчки на зуме; толчок, когда свайп листает столы."))
                line(tr("Screen edges", "Края экрана"), tr("The pointer knocks when it runs into the edge.",
                                                          "Курсор стукается о край экрана."))
                line(tr("Music", "Музыка"), tr("The kick and the snare of whatever plays, if you switch it on.",
                                               "Бочка и малый барабан того, что играет, если включишь."), last: true)
            }
            .padding(.top, 22)

            HStack(alignment: .center, spacing: 12) {
                SignalDot(ok: model.accessibilityGranted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Accessibility access", "Универсальный доступ")).font(.system(size: 13, weight: .medium))
                    Text(model.accessibilityGranted
                         ? tr("Allowed. Thrum can tell where a page ends and feel buttons.", "Разрешён. Thrum видит конец страницы и чувствует кнопки.")
                         : tr("Lets Thrum tell where a page ends and feel buttons. macOS asks you once.",
                              "Нужен, чтобы Thrum видел конец страницы и чувствовал кнопки. macOS спросит один раз."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Brand.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !model.accessibilityGranted {
                    Button(tr("Allow…", "Разрешить…")) { model.askForAccessibility() }.buttonStyle(BrandButton())
                }
            }
            .padding(.top, 22)

            Text(tr("Thrum lives in the menu bar, under the hand icon at the top of the screen.",
                    "Thrum живёт в строке меню, под значком ладони вверху экрана."))
                .font(.system(size: 12))
                .foregroundStyle(Brand.secondary)
                .padding(.top, 22)

            HStack(spacing: 12) {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text(tr("Open at login", "Запускать при входе")).font(.system(size: 12.5))
                }
                .toggleStyle(BrandSwitch())
                .fixedSize()
                Spacer()
                Button(tr("Feel it", "Пощупать")) { model.demo() }.buttonStyle(BrandButton())
                Button(tr("Get started", "Поехали")) { model.askForAccessibilityOnce(); close() }
                    .buttonStyle(BrandButton(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
            if !model.testStatus.isEmpty {
                Text(model.testStatus).font(.system(size: 11)).foregroundStyle(Brand.caption).padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 6) {
                if UncorkPromo.relevant {
                    Button {
                        model.openUncork("welcome")
                    } label: {
                        Text(tr("From the makers of Uncork, which runs Windows games from Steam on your Mac →",
                                "От авторов Uncork, который запускает Windows-игры из Steam на маке →"))
                    }
                    .buttonStyle(.plain)
                }
                Text(tr("Needs a Force Touch trackpad. Thrum talks to the haptic motor through private macOS interfaces, so a future macOS update may break it.",
                        "Нужен трекпад с Force Touch. Thrum говорит с вибромотором через закрытые интерфейсы macOS, поэтому будущее обновление macOS может его сломать."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(Brand.caption)
            .padding(.top, 24)
        }
        .padding(.horizontal, 40)
        .padding(.top, 40)
        .padding(.bottom, 30)
        .frame(width: 520)
        .background(Brand.background)
        .foregroundStyle(Brand.text)
        .environment(\.colorScheme, .dark)
        .tint(Brand.silver)
    }

    private func line(_ title: String, _ text: String, last: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 140, alignment: .leading)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Brand.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { if last { Hairline() } }
    }
}

enum WelcomeWindow {
    private static var window: NSWindow?

    static func show() {
        AppModel.shared.hasSeenWelcome = true
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: WelcomeView(model: AppModel.shared, close: { close() }))
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.title = "Thrum"
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close()
    }
}
