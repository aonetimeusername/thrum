import AppKit
import SwiftUI

/// First-launch window: what Thrum does and where it lives (menu bar apps are easy to lose).
struct WelcomeView: View {
    @ObservedObject var model: AppModel
    var close: () -> Void = {}

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                Image(nsImage: AppIcon.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 104, height: 104)
                Text(tr("Welcome to Thrum", "Это Thrum"))
                    .font(.system(size: 28, weight: .bold))
                Text(tr("Your trackpad already clicks back when you click. Now it answers when you scroll, pinch, swipe, run into a screen edge or play music.",
                        "Трекпад и так щёлкает в ответ на клик. Теперь он отвечает и на скролл, щипок, свайп, удар курсора о край экрана и на музыку."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }

            VStack(alignment: .leading, spacing: 12) {
                line("scroll.fill", Brand.scroll, tr("Scroll you can feel", "Скролл, который чувствуешь"),
                     tr("Fine ticks under your fingers, like a wheel with notches.", "Мелкие щелчки под пальцами, как у колёсика с насечками."))
                line("arrow.up.left.and.arrow.down.right", Brand.pinch, tr("Pinch, rotate, swipe", "Щипок, поворот, свайп"),
                     tr("Detents while you zoom, a thump when a desktop swipe goes through.", "Щелчки на зуме, толчок, когда свайп между столами сработал."))
                line("rectangle.dashed", Brand.edges, tr("Screen edges", "Края экрана"),
                     tr("The pointer knocks when it runs into an edge.", "Курсор стукается о край экрана."))
                line("waveform", Brand.music, tr("Music you can feel", "Музыка под пальцами"),
                     tr("Bass and drums of whatever your Mac plays, if you turn it on.", "Бас и ударные того, что играет на маке, если включишь."))
            }
            .padding(.horizontal, 6)

            HStack(spacing: 10) {
                Image(systemName: "menubar.arrow.up.rectangle")
                    .font(.system(size: 18))
                    .foregroundStyle(Brand.accent)
                Text(tr("Thrum lives in the menu bar: click the hand icon at the top of the screen to tune every effect.",
                        "Thrum живёт в строке меню: нажми на значок ладони вверху экрана, там настройки всех эффектов."))
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.accent.opacity(0.12)))

            VStack(spacing: 10) {
                HStack {
                    Toggle(tr("Open at login", "Запускать при входе"), isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                        .font(.system(size: 12))
                        .toggleStyle(ThrumSwitch(scale: 0.9))
                    Spacer()
                    Button {
                        model.demo()
                    } label: {
                        Label(tr("Feel it", "Пощупать"), systemImage: "hand.tap.fill")
                    }
                    Button(tr("Get started", "Поехали")) { model.askForAccessibilityOnce(); close() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                if !model.testStatus.isEmpty {
                    Text(model.testStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            if UncorkPromo.relevant {
                Button {
                    model.openUncork("welcome")
                } label: {
                    Text(tr("From the makers of Uncork, which runs Windows games from Steam on your Mac →",
                            "От авторов Uncork, который запускает Windows-игры из Steam на маке →"))
                        .font(.system(size: 11))
                }
                .buttonStyle(.link)
            }
            Text(tr("Needs a Force Touch trackpad. Thrum talks to the haptic motor through private macOS interfaces, so a future macOS update may break it.",
                    "Нужен трекпад с Force Touch. Thrum говорит с вибромотором через закрытые интерфейсы macOS, поэтому будущее обновление macOS может его сломать."))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 30)
        .padding(.top, 26)
        .padding(.bottom, 22)
        .frame(width: 480)
        .tint(Brand.accent)
    }

    private func line(_ symbol: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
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
