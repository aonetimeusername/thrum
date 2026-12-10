import AppKit
import SwiftUI

/// The window that drops down from the menu bar icon.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var music: MusicEffect
    @EnvironmentObject private var speakerMode: SpeakerMode
    @EnvironmentObject private var updater: Updater
    @State private var showExperiments: Bool
    @State private var contentHeight: CGFloat = 640
    private let scrolls: Bool

    /// `scrolls`: wrap the effects in a scroll view that never grows past the screen (live app).
    init(expandExperiments: Bool = false, scrolls: Bool = true) {
        _showExperiments = State(initialValue: expandExperiments)
        self.scrolls = scrolls
    }

    private var maxBodyHeight: CGFloat {
        ((NSScreen.main?.visibleFrame.height) ?? 900) - 150
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .padding(.trailing, 14)
            if scrolls {
                ScrollView(.vertical) {
                    effects
                        // Keep overlay scrollers in the panel margin, clear of the controls.
                        .padding(.trailing, 14)
                        .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
                }
                .scrollIndicators(.automatic)
                .frame(height: min(contentHeight, maxBodyHeight))
                .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
            } else {
                effects
                    .padding(.trailing, 14)
            }
            footer
                .padding(.trailing, 14)
        }
        .padding([.leading, .vertical], 14)
        .frame(width: 368)
        .tint(Brand.accent)
    }

    private var effects: some View {
        VStack(alignment: .leading, spacing: 12) {
            master
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: tr("Feel", "Ощущения"))
                feelCard
            }
            if PressureEffect.forceSupported {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: tr("Games", "Игры"))
                    Card { zonesRow }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: tr("Music", "Музыка"))
                Card { musicRow }
            }
            experiments
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIcon.image)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Thrum").font(.system(size: 17, weight: .bold))
                Text(HapticEngine.shared.isAvailable ? tr("Your trackpad, alive", "Трекпад, который отвечает")
                                                     : tr("No Force Touch trackpad found", "Трекпад с Force Touch не найден"))
                    .font(.system(size: 11))
                    .foregroundStyle(HapticEngine.shared.isAvailable ? Color.secondary : Color.orange)
            }
            Spacer()
            Toggle(isOn: $model.enabled) { EmptyView() }
                .toggleStyle(ThrumSwitch(scale: 1.1))
                .accessibilityLabel(tr("Thrum on", "Thrum включён"))
        }
    }

    private var master: some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueSlider(title: tr("Strength", "Сила"), value: $model.masterStrength, range: 0.3...2, format: "×%.1f")
            Toggle(tr("Only when a finger is on the trackpad", "Только когда палец на трекпаде"), isOn: $model.requireTouch)
                .font(.system(size: 12))
                .help(tr("Without a finger you can't feel the motor, only hear it tick. This keeps it quiet.",
                         "Без пальца вибрацию не чувствуешь, только слышишь щелчки. Галочка их глушит."))
        }
        .opacity(model.enabled ? 1 : 0.5)
    }

    // MARK: effects

    private var feelCard: some View {
        Card {
            FeatureRow(symbol: "scroll.fill", color: Brand.scroll, title: tr("Scroll", "Скролл"),
                       subtitle: tr("Ticks as you scroll, like a wheel", "Щелчки при прокрутке, как у колёсика"), isOn: $model.scrollOn) {
                ValueSlider(title: tr("Strength", "Сила"), value: $model.scrollStrength, range: 0.2...2, format: "×%.1f")
                ValueSlider(title: tr("Spacing", "Шаг"), value: $model.scrollStep, range: 15...150, format: "%.0f pt")
                Toggle(tr("Quiet at the end of the page", "Тишина в конце страницы"), isOn: $model.scrollStopAtEnd)
                    .font(.system(size: 11))
                    .help(tr("When the page can't move any further, the ticks stop and you feel one knock. Needs Accessibility access.",
                             "Когда страница дальше не едет, щелчки стихают и один раз стучит упор. Нужен «Универсальный доступ»."))
                if model.scrollStopAtEnd && !model.accessibilityGranted {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.orange)
                        Text(tr("Needs Accessibility access", "Нужен доступ «Универсальный доступ»"))
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(tr("Open", "Открыть")) { model.askForAccessibility(); openPrivacy("Privacy_Accessibility") }
                            .controlSize(.mini)
                    }
                }
            }
            FeatureRow(symbol: "hand.tap", color: Brand.pinch, title: tr("Two-finger tap", "Касание двумя пальцами"),
                       subtitle: tr("A light pulse as you lift your fingers", "Лёгкий отклик, когда вы поднимаете пальцы"), isOn: $model.tapOn) {
                ValueSlider(title: tr("Strength", "Сила"), value: $model.tapStrength, range: 0.2...2, format: "×%.1f")
            }
            FeatureRow(symbol: "arrow.up.left.and.arrow.down.right", color: Brand.pinch, title: tr("Pinch & rotate", "Зум и поворот"),
                       subtitle: tr("Detents while you zoom or turn", "Щелчки при щипке и повороте"), isOn: $model.zoomOn) {
                ValueSlider(title: tr("Strength", "Сила"), value: $model.zoomStrength, range: 0.2...2, format: "×%.1f")
            }
            FeatureRow(symbol: "hand.draw.fill", color: Brand.swipe, title: tr("Swipes", "Жесты"),
                       subtitle: tr("A thump when a 3–4 finger swipe goes through, a knock at the last desktop", "Толчок, когда свайп 3–4 пальцами срабатывает, стук на последнем столе"), isOn: $model.swipeOn) {
                ValueSlider(title: tr("Strength", "Сила"), value: $model.swipeStrength, range: 0.2...2, format: "×%.1f")
            }
            FeatureRow(symbol: "rectangle.dashed", color: Brand.edges, title: tr("Screen edges", "Края экрана"),
                       subtitle: tr("A knock when the pointer hits the edge", "Упор, когда курсор врезается в край"), isOn: $model.edgesOn) {
                ValueSlider(title: tr("Strength", "Сила"), value: $model.edgesStrength, range: 0.2...2, format: "×%.1f")
            }
            FeatureRow(symbol: "cursorarrow.click.2", color: Brand.buttons, title: tr("Feel buttons", "Кнопки наощупь"),
                       subtitle: tr("A tap over buttons, links, menus and the Dock", "Тап на кнопках, ссылках, меню и в Доке"), isOn: $model.hoverOn) {
                if !model.accessibilityGranted {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.orange)
                        Text(tr("Needs Accessibility access", "Нужен доступ «Универсальный доступ»"))
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(tr("Open", "Открыть")) { openPrivacy("Privacy_Accessibility") }
                            .controlSize(.mini)
                    }
                }
                ValueSlider(title: tr("Strength", "Сила"), value: $model.hoverStrength, range: 0.2...2, format: "×%.1f")
            }
            FeatureRow(symbol: "water.waves", color: Brand.texture, title: tr("Pointer texture", "Текстура курсора"),
                       subtitle: tr("Sand or ripples under your finger as the pointer moves", "Песок или рябь под пальцем, пока ведёшь курсор"),
                       isOn: $model.textureOn, showsDivider: PressureEffect.forceSupported) {
                Picker("", selection: $model.textureStyle) {
                    ForEach(TextureStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                if model.textureStyle == .sand {
                    HStack(spacing: 8) {
                        Text(tr("Grain", "Зерно")).font(.system(size: 11)).foregroundStyle(.secondary)
                        Picker("", selection: $model.sandGrain) {
                            ForEach(SandGrain.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.sandStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Density", "Густота"), value: $model.sandDensity, range: 0.5...4, format: "%.1f /mm")
                    if PressureEffect.forceSupported {
                        ValueSlider(title: tr("Pressure", "Нажим"), value: $model.sandPressure, range: 0...1, format: "%.0f%%", scale: 100)
                            .help(tr("Press harder than usual and the sand gets coarser. 0 % = the same however you press.",
                                     "Давишь сильнее обычного — песок грубее. 0 % — одинаково, как ни дави."))
                    }
                } else {
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.textureStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Spacing", "Шаг"), value: $model.textureStep, range: 8...80, format: "%.0f pt")
                }
            }
            if PressureEffect.forceSupported {
                FeatureRow(symbol: "hand.point.down.fill", color: Brand.press, title: tr("Press travel", "Ход нажатия"),
                           subtitle: tr("Faint steps as you press slowly toward the click, and on to the deep click",
                                        "Лёгкие ступеньки, пока медленно дожимаешь до клика и дальше до глубокого"),
                           isOn: $model.pressOn, showsDivider: false) {
                    ForceMeter(pressure: model.input.pressure)
                    ValueSlider(title: tr("Strength", "Сила"), value: $model.pressStrength, range: 0.2...2, format: "×%.1f")
                    ValueSlider(title: tr("Steps", "Ступени"), value: $model.pressSteps, range: 1...3, format: "%.0f")
                    if model.deepForce == 0 {
                        Text(tr("To feel the way to the deep click, press through to the second click right here on this panel, 2–3 times.",
                                "Чтобы чувствовать путь до глубокого клика, дожми до второго щелчка прямо здесь, на панели, 2–3 раза."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .opacity(model.enabled ? 1 : 0.5)
    }

    private var zonesRow: some View {
        FeatureRow(symbol: "gamecontroller.fill", color: Brand.zones, title: tr("Game zones", "Игровые зоны"),
                   subtitle: tr("Gas, brake and buttons on the trackpad, pressed with force",
                                "Газ, тормоз и кнопки на трекпаде — силой нажатия"),
                   isOn: $model.zonesOn, showsDivider: false) {
            HStack(spacing: 8) {
                Text(ZoneSet.presets.first { $0.id == model.zoneSet.preset }?.title ?? tr("Own set", "Свой набор"))
                    .font(.system(size: 12))
                Spacer()
                Button(tr("Set up…", "Настроить…")) { ZonesWindow.show() }
                    .controlSize(.small)
            }
            Text(model.zoneApps.isEmpty
                 ? tr("In a game press ⌃⌥G and the zones turn on there.", "В игре нажми ⌃⌥G — зоны включатся в ней.")
                 : (model.zonesActive ? tr("On now in ", "Сейчас работают в ") : tr("Turn on in ", "Включаются в "))
                    + model.zoneApps.map(\.name).joined(separator: ", "))
                .font(.system(size: 11))
                .foregroundStyle(model.zonesActive ? Brand.zones : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.accessibilityGranted {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.orange)
                    Text(tr("Needs Accessibility access", "Нужен доступ «Универсальный доступ»"))
                        .font(.system(size: 11)).foregroundStyle(.orange)
                    Spacer()
                    Button(tr("Open", "Открыть")) { model.askForAccessibility(); openPrivacy("Privacy_Accessibility") }
                        .controlSize(.mini)
                }
            }
        }
    }

    private var musicRow: some View {
        FeatureRow(symbol: "waveform", color: Brand.music, title: tr("Beat haptics", "Под музыку"),
                   subtitle: model.speakerOn && model.musicOn ? tr("Paused while the trackpad speaker plays", "На паузе, пока играет трекпад-динамик")
                                                             : tr("Feel the bass and drums of whatever plays", "Бас и ударные того, что играет на маке"),
                   isOn: $model.musicOn, showsDivider: false) {
            HStack(spacing: 8) {
                LevelBar(level: music.level)
                Circle()
                    .fill(music.beatFlash ? Brand.accent : Brand.accent.opacity(0.3))
                    .frame(width: 8, height: 8)
                    .animation(.easeOut(duration: 0.08), value: music.beatFlash)
                Text(music.bpm.map { "\($0) BPM" } ?? "— BPM")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .trailing)
            }
            Picker("", selection: $model.musicMode) {
                ForEach(MusicEffect.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            ValueSlider(title: tr("Strength", "Сила"), value: $model.musicStrength, range: 0.2...2, format: "×%.1f")
            ValueSlider(title: tr("Sensitivity", "Чуткость"), value: $model.musicSensitivity, range: 0...1, format: "%.0f%%", scale: 100)
            ValueSlider(title: tr("Offset", "Сдвиг"), value: $model.musicOffset, range: -150...300, format: tr("%+.0f ms", "%+.0f мс"))
            if !music.status.isEmpty {
                Text(music.status).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if music.status.hasPrefix(tr("Silence", "Тишина")) {
                Button(tr("Open System Audio Recording settings", "Открыть настройки записи звука")) { openPrivacy("Privacy_AudioCapture") }
                    .controlSize(.small)
            }
        }
        .opacity(model.enabled ? 1 : 0.5)
    }

    // MARK: experiments

    private var experiments: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showExperiments.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showExperiments ? 90 : 0))
                    SectionTitle(text: tr("Experiments", "Эксперименты")).padding(.leading, -4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            if showExperiments {
                Card {
                    FeatureRow(symbol: "hifispeaker.fill", color: Brand.speaker, title: tr("Trackpad speaker", "Трекпад-динамик"),
                               subtitle: tr("Your music, played by the haptic motor", "Музыка из самого вибромотора"),
                               isOn: Binding(get: { model.speakerOn }, set: { model.requestSpeaker($0) }), showsDivider: false) {
                        HStack(spacing: 8) {
                            LevelBar(level: speakerMode.level)
                            Text(speakerMode.running ? tr("playing", "играет") : tr("stopped", "стоп"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 54, alignment: .trailing)
                        }
                        Picker("", selection: $model.speakerSound) {
                            ForEach(SpeakerMode.Sound.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .help(tr("Melody: the lead line as one clear tone, with a pulse on every kick. Whole mix: everything at once, mostly noise.",
                                 "Мелодия: ведущая партия одним чистым тоном и толчок на каждую бочку. Весь звук: всё сразу, в основном каша."))
                        Toggle(tr("Mute the Mac's speakers", "Глушить динамики мака"), isOn: $model.speakerMute)
                            .font(.system(size: 12))
                            .toggleStyle(.checkbox)
                        ValueSlider(title: tr("Volume", "Громкость"), value: $model.speakerVolume, range: 0.2...0.8, format: "%.0f%%", scale: 100)
                    }
                    Text(tr("The motor runs without a break here, and nobody knows what that does to it over time. Short demos only; it switches off after 5 minutes.",
                            "Мотор здесь работает без перерыва, и что это с ним делает со временем, никто не знает. Только короткие показы, через 5 минут выключается сам."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 9)
                    if !speakerMode.status.isEmpty && !speakerMode.status.hasPrefix(tr("Playing", "Играет")) {
                        Text(speakerMode.status)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 9)
                    }
                }
            }
        }
    }

    // MARK: footer

    private var uncorkCard: some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(symbol: "gamecontroller.fill", color: Color(red: 0.12, green: 0.61, blue: 0.94), size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Also from us: Uncork", "Ещё от нас: Uncork"))
                    .font(.system(size: 13, weight: .semibold))
                Text(tr("Runs Windows games from your Steam library on this Mac. Free, no Uncork account.",
                        "Запускает Windows-игры из твоей библиотеки Steam на этом маке. Бесплатно, без аккаунта Uncork."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    model.openUncork("card")
                } label: {
                    Text(tr("Take a look →", "Посмотреть →")).font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }
            Spacer(minLength: 4)
            Button {
                model.dismissUncorkCard()
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(tr("Don't show again", "Больше не показывать"))
            .accessibilityLabel(tr("Don't show again", "Больше не показывать"))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.showUncorkCard { uncorkCard.padding(.bottom, 4) }
            HStack(spacing: 8) {
                Button {
                    model.demo()
                } label: {
                    Label(tr("Feel it", "Пощупать"), systemImage: "hand.tap.fill")
                }
                .controlSize(.regular)
                if let release = updater.available {
                    Button {
                        NSWorkspace.shared.open(release.page)
                    } label: {
                        Label(tr("Update \(release.version)", "Обновить до \(release.version)"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
                Spacer()
                settingsMenu
            }
            if !model.testStatus.isEmpty {
                Text(model.testStatus).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !updater.lastResult.isEmpty {
                Text(updater.lastResult).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var settingsMenu: some View {
        Menu {
            Toggle(tr("Open at login", "Запускать при входе"), isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Toggle(tr("Check for updates automatically", "Проверять обновления"), isOn: $model.checkUpdates)
            Button(tr("Check for updates now", "Проверить обновления")) { model.updater.check(manual: true) }
            Divider()
            Menu(tr("Troubleshooting", "Если что-то не так")) {
                Picker(tr("Motor handling", "Способ работы с мотором"), selection: $model.openMode) {
                    ForEach(HapticEngine.OpenMode.allCases) { Text($0.title).tag($0) }
                }
                Button(tr("Test: 5 taps", "Проверка: 5 щелчков")) { model.motorTest() }
                Text(model.statsLine)
                Button(tr("Show the log", "Показать журнал")) { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }
            }
            Button(tr("Welcome window", "Окно приветствия")) { WelcomeWindow.show() }
            Button(tr("Thrum on GitHub", "Thrum на GitHub")) { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repository)")!) }
            Button(tr("About Thrum", "О программе")) { showAbout() }
            Divider()
            Button(tr("Also from us: Uncork, Windows games on a Mac", "Ещё от нас: Uncork, игры с Windows на маке")) {
                model.openUncork("menu")
            }
            Divider()
            Button(tr("Quit Thrum", "Выйти из Thrum")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape.fill")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(tr("Settings", "Настройки"))
    }

    private func showAbout() {
        let credits = NSMutableAttributedString(
            string: tr("Haptic feedback for everything your trackpad touches.\nnazaroff.studio · github.com/\(Updater.repository)",
                       "Вибро-отклик на всё, чего касается трекпад.\nnazaroff.studio · github.com/\(Updater.repository)"),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        let uncork = NSMutableAttributedString(
            string: tr("\n\nAlso from us: Uncork, Windows games from your Steam library on Apple Silicon Macs.",
                       "\n\nЕщё от нас: Uncork, Windows-игры из библиотеки Steam на маках с Apple Silicon."),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        uncork.addAttribute(.link, value: UncorkPromo.url("about"), range: (uncork.string as NSString).range(of: "Uncork"))
        credits.append(uncork)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}


/// Live force under the finger, with marks where the click and the deep click fire.
struct ForceMeter: View {
    let pressure: PressureEffect

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let force = Double(pressure.force)
            let click = Double(pressure.clickThreshold)
            let deep = pressure.deepThreshold.map(Double.init)
            let top = max(deep ?? click * 2.6, click * 2) * 1.15
            HStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.1))
                        Capsule()
                            .fill(LinearGradient(colors: [Brand.press.opacity(0.7), Brand.press], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geo.size.width * min(1, force / top)))
                        ForEach([click] + (deep.map { [$0] } ?? []), id: \.self) { mark in
                            Rectangle().fill(Color.primary.opacity(0.45))
                                .frame(width: 1.5, height: 9)
                                .offset(x: geo.size.width * min(1, mark / top) - 0.75)
                        }
                    }
                }
                .frame(height: 9)
                Text(deep == nil ? String(format: tr("click %.0f", "клик %.0f"), click)
                                 : String(format: tr("%.0f · %.0f", "%.0f · %.0f"), click, deep!))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 74, alignment: .trailing)
            }
            .help(tr("Force under your finger right now. The marks are where the click and the deep click fire.",
                     "Сила нажатия прямо сейчас. Риски — где срабатывают клик и глубокий клик."))
        }
    }
}
