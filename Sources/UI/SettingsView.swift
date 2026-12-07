import AppKit
import SwiftUI

/// Every setting in one black window, in the studio's style.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var music: MusicEffect
    @ObservedObject var speakerMode: SpeakerMode
    @ObservedObject var updater: Updater
    @State private var showTroubleshooting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            section(tr("All effects", "Все эффекты")) {
                VStack(alignment: .leading, spacing: 10) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.masterStrength, range: 0.3...2, format: "×%.1f")
                    Toggle(isOn: $model.requireTouch) {
                        label(tr("Only when a finger is on the trackpad", "Только когда палец на трекпаде"),
                              tr("Without a finger you'd only hear the motor tick, not feel it.",
                                 "Без пальца вибрацию не чувствуешь, только слышишь щелчки мотора."))
                    }
                    .toggleStyle(BrandSwitch())
                }
                .padding(.vertical, 12)
            }
            section(tr("Feel", "Ощущения")) {
                row(tr("Scroll", "Скролл"), tr("A fine tick as you scroll, like a wheel with notches.",
                                                "Мелкий щелчок при прокрутке, как у колёсика с насечками."), $model.scrollOn) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.scrollStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Spacing", "Шаг"), value: $model.scrollStep, range: 15...150, format: "%.0f pt")
                    Toggle(isOn: $model.scrollStopAtEnd) {
                        label(tr("Stop at the end of the page", "Тишина в конце страницы"),
                              tr("When the page can't move any further, the ticks stop and you feel one knock.",
                                 "Когда страница дальше не едет, щелчки стихают и один раз стучит упор.")
                              + (model.accessibilityGranted ? "" : tr(" Needs Accessibility access.", " Нужен «Универсальный доступ».")))
                    }
                    .toggleStyle(BrandSwitch(scale: 0.85))
                    .padding(.top, 4)
                }
                row(tr("Pinch & rotate", "Зум и поворот"), tr("A detent every 12 % of zoom and every 15° of turn.",
                                                              "Щелчок на каждые 12 % щипка и 15° поворота."), $model.zoomOn) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.zoomStrength, range: 0.2...2, format: "×%.1f")
                }
                row(tr("Swipes", "Свайпы"), tr("A thump when a three- or four-finger swipe switches desktops; a knock when there is no desktop that way.",
                                               "Толчок, когда свайп тремя-четырьмя пальцами листает столы; стук, если стола в ту сторону нет."), $model.swipeOn) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.swipeStrength, range: 0.2...2, format: "×%.1f")
                }
                row(tr("Screen edges", "Края экрана"), tr("A knock when the pointer runs into the edge of the screen.",
                                                          "Стук, когда курсор врезается в край экрана."), $model.edgesOn) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.edgesStrength, range: 0.2...2, format: "×%.1f")
                }
                row(tr("Feel buttons", "Кнопки наощупь"), tr("A tap when the pointer slides onto a button, link, menu item or Dock icon.",
                                                             "Лёгкий удар, когда курсор наезжает на кнопку, ссылку, пункт меню или иконку Дока."), $model.hoverOn) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.hoverStrength, range: 0.2...2, format: "×%.1f")
                }
                row(tr("Ribbed pointer", "Рифлёный курсор"), tr("A faint ripple while the pointer moves.",
                                                                "Мелкая рябь, пока ведёшь курсор."), $model.textureOn, last: true) {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.textureStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Spacing", "Шаг"), value: $model.textureStep, range: 8...80, format: "%.0f pt")
                }
            }
            section(tr("Music", "Музыка")) {
                row(tr("Beat haptics", "Вибрация под музыку"),
                    model.speakerOn && model.musicOn ? tr("Paused while the trackpad speaker plays.", "На паузе, пока играет трекпад-динамик.")
                                                     : tr("The kick and the snare of whatever your Mac plays, under your finger.",
                                                          "Бочка и малый барабан того, что играет на маке, под пальцем."),
                    $model.musicOn, last: true) {
                    HStack(spacing: 10) {
                        LevelBar(level: music.level)
                        Text(music.bpm.map { "\($0) BPM" } ?? "— BPM")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Brand.caption)
                            .frame(width: 60, alignment: .trailing)
                    }
                    .padding(.bottom, 4)
                    Picker("", selection: $model.musicMode) {
                        ForEach(MusicEffect.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.musicStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Sensitivity", "Чуткость"), value: $model.musicSensitivity, range: 0...1, format: "%.0f%%", scale: 100)
                    ValueSlider(title: tr("Offset", "Сдвиг"), value: $model.musicOffset, range: -150...300, format: tr("%+.0f ms", "%+.0f мс"))
                    if !music.status.isEmpty { note(music.status) }
                    if music.status.hasPrefix(tr("Silence", "Тишина")) {
                        Button(tr("Open System Audio Recording settings", "Открыть настройки записи звука")) { openPrivacy("Privacy_AudioCapture") }
                            .buttonStyle(BrandButton())
                    }
                }
            }
            section(tr("Experiment", "Эксперимент")) {
                row(tr("Trackpad speaker", "Трекпад-динамик"),
                    tr("Your music played by the haptic motor itself. The motor works without a break here and nobody knows what that does to it over time: short demos only, it switches off after 5 minutes.",
                       "Музыка из самого вибромотора. Мотор здесь работает без перерыва, и что это с ним делает со временем, никто не знает: только короткие показы, через 5 минут выключается сам."),
                    Binding(get: { model.speakerOn }, set: { model.requestSpeaker($0) }), last: true) {
                    HStack(spacing: 10) {
                        LevelBar(level: speakerMode.level)
                        Text(speakerMode.running ? tr("playing", "играет") : tr("stopped", "стоп"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Brand.caption)
                            .frame(width: 60, alignment: .trailing)
                    }
                    Picker("", selection: $model.speakerSound) {
                        ForEach(SpeakerMode.Sound.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Toggle(isOn: $model.speakerMute) { label(tr("Mute the Mac's speakers", "Глушить динамики мака"), nil) }
                        .toggleStyle(BrandSwitch(scale: 0.85))
                    ValueSlider(title: tr("Volume", "Громкость"), value: $model.speakerVolume, range: 0.2...0.8, format: "%.0f%%", scale: 100)
                    if !speakerMode.status.isEmpty { note(speakerMode.status) }
                }
            }
            section(tr("Access", "Доступ")) {
                HStack(spacing: 10) {
                    SignalDot(ok: model.accessibilityGranted)
                    label(tr("Accessibility", "Универсальный доступ"),
                          model.accessibilityGranted
                              ? tr("Allowed: Thrum can tell when a page ends and feel buttons.", "Разрешён: Thrum видит конец страницы и чувствует кнопки.")
                              : tr("Not allowed yet: scrolling can't tell where a page ends, and Feel buttons is silent.",
                                   "Пока не разрешён: скролл не знает, где кончается страница, а кнопки наощупь молчат."))
                    if !model.accessibilityGranted {
                        Button(tr("Allow…", "Разрешить…")) { model.askForAccessibility() }.buttonStyle(BrandButton(primary: true))
                    }
                }
                .padding(.vertical, 12)
            }
            section(tr("General", "Общее")) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                        label(tr("Open at login", "Запускать при входе"), nil)
                    }
                    .toggleStyle(BrandSwitch())
                    Toggle(isOn: $model.checkUpdates) {
                        label(tr("Check for updates once a day", "Проверять обновления раз в день"),
                              tr("Asks GitHub whether a newer version exists. Nothing else leaves your Mac.",
                                 "Спрашивает у GitHub, есть ли версия новее. Больше ничего с мака не уходит."))
                    }
                    .toggleStyle(BrandSwitch())
                    HStack(spacing: 10) {
                        if let release = updater.available {
                            Button(tr("Download \(release.version)", "Скачать \(release.version)")) { NSWorkspace.shared.open(release.page) }
                                .buttonStyle(BrandButton(primary: true))
                        }
                        Button(tr("Check now", "Проверить сейчас")) { model.updater.check(manual: true) }.buttonStyle(BrandButton())
                        Button(tr("Welcome window", "Окно приветствия")) { WelcomeWindow.show() }.buttonStyle(BrandButton())
                        if !updater.lastResult.isEmpty { Text(updater.lastResult).font(.system(size: 11.5)).foregroundStyle(Brand.caption) }
                    }
                }
                .padding(.vertical, 12)
            }
            troubleshooting
            footer
        }
        .padding(.horizontal, 34)
        .padding(.top, 34)
        .padding(.bottom, 28)
        .frame(width: 540)
        .background(Brand.background)
        .foregroundStyle(Brand.text)
        .environment(\.colorScheme, .dark)
        .tint(Brand.silver)
    }

    // MARK: pieces

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Thrum").font(Brand.name(48)).nameGlow(48)
                Text(tr("Haptics for the Mac trackpad", "Вибрация для трекпада мака"))
                    .font(Brand.subline(16))
                    .foregroundStyle(Brand.secondary)
                HStack(spacing: 7) {
                    SignalDot(ok: HapticEngine.shared.isAvailable)
                    Text(HapticEngine.shared.isAvailable ? tr("Force Touch trackpad found", "Трекпад с Force Touch на месте")
                                                         : tr("No Force Touch trackpad found", "Трекпад с Force Touch не найден"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Brand.caption)
                }
                .padding(.top, 6)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 10) {
                Toggle(isOn: $model.enabled) { EmptyView() }
                    .toggleStyle(BrandSwitch(scale: 1.2))
                    .accessibilityLabel(tr("Thrum on", "Thrum включён"))
                Button(tr("Feel it", "Пощупать")) { model.demo() }.buttonStyle(BrandButton())
                if !model.testStatus.isEmpty {
                    Text(model.testStatus).font(.system(size: 11)).foregroundStyle(Brand.caption)
                }
            }
        }
        .padding(.bottom, 8)
    }

    private var troubleshooting: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showTroubleshooting.toggle()
            } label: {
                HStack(spacing: 6) {
                    Tag(text: tr("If something is off", "Если что-то не так"))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Brand.caption)
                        .rotationEffect(.degrees(showTroubleshooting ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 28)
            .padding(.bottom, 10)
            Hairline()
            if showTroubleshooting {
                VStack(alignment: .leading, spacing: 10) {
                    note(tr("If taps go missing, try another way of holding the motor and run the test.",
                            "Если щелчки пропадают, попробуй другой способ работы с мотором и запусти проверку."))
                    HStack(spacing: 10) {
                        Picker("", selection: $model.openMode) {
                            ForEach(HapticEngine.OpenMode.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button(tr("5 taps", "5 щелчков")) { model.motorTest() }.buttonStyle(BrandButton())
                        Button(tr("Show the log", "Журнал")) { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }.buttonStyle(BrandButton())
                    }
                    Text(model.statsLine).font(.system(size: 11).monospacedDigit()).foregroundStyle(Brand.caption)
                }
                .padding(.vertical, 12)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text("Thrum \(Updater.currentVersion)")
                link("GitHub", URL(string: "https://github.com/\(Updater.repository)")!)
                link("nazaroff.studio", URL(string: "https://nazaroff.studio/thrum")!)
            }
            if UncorkPromo.relevant {
                Button {
                    model.openUncork("settings")
                } label: {
                    Text(tr("Also from us: Uncork runs Windows games from your Steam library on this Mac →",
                            "Ещё от нас: Uncork запускает Windows-игры из библиотеки Steam на этом маке →"))
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Brand.caption)
        .padding(.top, 22)
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Button(title) { NSWorkspace.shared.open(url) }.buttonStyle(.plain).underline()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Tag(text: title).padding(.top, 28).padding(.bottom, 10)
            Hairline()
            content()
        }
    }

    private func row<Content: View>(_ title: String, _ subtitle: String, _ isOn: Binding<Bool>, last: Bool = false,
                                    @ViewBuilder _ knobs: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: isOn) { label(title, subtitle) }
                .toggleStyle(BrandSwitch())
            if isOn.wrappedValue {
                VStack(alignment: .leading, spacing: 7) { knobs() }
                    .padding(.leading, 2)
                    .padding(.trailing, 46)
            }
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { if !last { Hairline() } }
    }

    private func label(_ title: String, _ subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Brand.text)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Brand.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(Brand.caption).fixedSize(horizontal: false, vertical: true)
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The Settings window: black, fixed width, scrolls when the screen is short.
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let model = AppModel.shared
        let content = ScrollView(.vertical) {
            SettingsView(model: model, music: model.music, speakerMode: model.speaker, updater: model.updater)
        }
        .scrollIndicators(.automatic)
        .background(Brand.background)
        let host = NSHostingController(rootView: content)
        let height = min(820, (NSScreen.main?.visibleFrame.height ?? 900) - 60)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: height),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.contentViewController = host
        w.setContentSize(NSSize(width: 540, height: height))
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = tr("Thrum Settings", "Настройки Thrum")
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
