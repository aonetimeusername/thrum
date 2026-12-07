import AppKit
import ApplicationServices
import ServiceManagement

/// Settings (saved in UserDefaults) and the wiring between them and the effects.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let input = InputMonitor()
    let gestures = GestureEffect()
    let music = MusicEffect()
    let speaker = SpeakerMode()
    let updater = Updater()
    private let defaults = UserDefaults.standard
    private var started = false
    /// Off while drawing pictures (--render-*), so showcase values never reach the real settings.
    private var persist = true

    @Published var enabled: Bool { didSet { save(enabled, "enabled") } }
    @Published var masterStrength: Double { didSet { save(masterStrength, "masterStrength") } }
    @Published var requireTouch: Bool { didSet { save(requireTouch, "requireTouch") } }

    @Published var scrollOn: Bool { didSet { save(scrollOn, "scrollOn") } }
    @Published var scrollStep: Double { didSet { save(scrollStep, "scrollStep") } }
    @Published var scrollStrength: Double { didSet { save(scrollStrength, "scrollStrength") } }
    @Published var scrollStopAtEnd: Bool { didSet { save(scrollStopAtEnd, "scrollStopAtEnd"); if scrollStopAtEnd && persist && started && !accessibilityGranted { askForAccessibility() } } }

    @Published var zoomOn: Bool { didSet { save(zoomOn, "zoomOn") } }
    @Published var zoomStrength: Double { didSet { save(zoomStrength, "zoomStrength") } }

    @Published var swipeOn: Bool { didSet { save(swipeOn, "swipeOn") } }
    @Published var swipeStrength: Double { didSet { save(swipeStrength, "swipeStrength") } }

    @Published var edgesOn: Bool { didSet { save(edgesOn, "edgesOn") } }
    @Published var edgesStrength: Double { didSet { save(edgesStrength, "edgesStrength") } }

    @Published var hoverOn: Bool { didSet { save(hoverOn, "hoverOn"); if hoverOn && persist { askForAccessibility() } } }
    @Published var hoverStrength: Double { didSet { save(hoverStrength, "hoverStrength") } }

    @Published var textureOn: Bool { didSet { save(textureOn, "textureOn") } }
    @Published var textureStep: Double { didSet { save(textureStep, "textureStep") } }
    @Published var textureStrength: Double { didSet { save(textureStrength, "textureStrength") } }

    @Published var musicOn: Bool {
        didSet {
            if musicOn && speakerOn { speakerOn = false }   // switching beat haptics on stops the speaker
            save(musicOn, "musicOn")
        }
    }
    @Published var musicStrength: Double { didSet { save(musicStrength, "musicStrength") } }
    @Published var musicSensitivity: Double { didSet { save(musicSensitivity, "musicSensitivity") } }
    @Published var musicMode: MusicEffect.Mode { didSet { save(musicMode.rawValue, "musicMode") } }
    @Published var musicOffset: Double { didSet { save(musicOffset, "musicOffset") } }

    @Published var openMode: HapticEngine.OpenMode { didSet { save(openMode.rawValue, "openMode") } }

    /// Experimental trackpad speaker. Never saved as on, so the Mac never starts muted by surprise.
    /// While it plays, beat haptics pause (same sound, same motor); the beat haptics setting stays as it is.
    @Published var speakerOn = false { didSet { apply() } }
    @Published var speakerMute: Bool { didSet { save(speakerMute, "speakerMute"); speaker.muteSpeakers = speakerMute; speaker.restartIfRunning() } }
    @Published var speakerVolume: Double { didSet { save(speakerVolume, "speakerVolume") } }
    @Published var speakerSound: SpeakerMode.Sound { didSet { save(speakerSound.rawValue, "speakerSound") } }
    /// The person read the warning once.
    @Published var speakerAcknowledged: Bool { didSet { if persist { defaults.set(speakerAcknowledged, forKey: "speakerAcknowledged") } } }

    @Published var hasSeenWelcome: Bool { didSet { if persist { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } } }
    @Published var checkUpdates: Bool { didSet { if persist { defaults.set(checkUpdates, forKey: "checkUpdates") }; if checkUpdates && started { updater.checkIfDue() } } }

    @Published var showUncorkCard = false
    @Published var launchAtLogin = false
    @Published var accessibilityGranted = AXIsProcessTrusted()
    @Published var testStatus = ""
    @Published var statsLine = ""

    private init() {
        let stored = UserDefaults.standard
        func bool(_ key: String, _ fallback: Bool) -> Bool { stored.object(forKey: key) == nil ? fallback : stored.bool(forKey: key) }
        func double(_ key: String, _ fallback: Double) -> Double { stored.object(forKey: key) == nil ? fallback : stored.double(forKey: key) }
        enabled = bool("enabled", true)
        masterStrength = double("masterStrength", 1.0)
        requireTouch = bool("requireTouch", true)
        scrollOn = bool("scrollOn", true)
        scrollStep = double("scrollStep", 50)
        scrollStrength = double("scrollStrength", 0.8)
        scrollStopAtEnd = bool("scrollStopAtEnd", true)
        zoomOn = bool("zoomOn", true)
        zoomStrength = double("zoomStrength", 0.9)
        swipeOn = bool("swipeOn", true)
        swipeStrength = double("swipeStrength", 1.0)
        edgesOn = bool("edgesOn", true)
        edgesStrength = double("edgesStrength", 1.0)
        hoverOn = bool("hoverOn", false)
        hoverStrength = double("hoverStrength", 0.8)
        textureOn = bool("textureOn", false)
        textureStep = double("textureStep", 28)
        textureStrength = double("textureStrength", 0.6)
        musicOn = bool("musicOn", false)
        musicStrength = double("musicStrength", 1.0)
        musicSensitivity = double("musicSensitivity", 0.5)
        musicMode = MusicEffect.Mode(rawValue: stored.string(forKey: "musicMode") ?? "") ?? .rhythm
        musicOffset = double("musicOffset", 0)
        openMode = HapticEngine.OpenMode(rawValue: stored.string(forKey: "openMode") ?? "") ?? .recycle
        speakerMute = bool("speakerMute", true)
        speakerVolume = min(0.8, double("speakerVolume", 0.5))
        speakerSound = SpeakerMode.Sound(rawValue: stored.string(forKey: "speakerSound") ?? "") ?? .melody
        speakerAcknowledged = bool("speakerAcknowledged", false)
        hasSeenWelcome = bool("hasSeenWelcome", false)
        checkUpdates = bool("checkUpdates", true)
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save(_ value: Any, _ key: String) {
        if persist { defaults.set(value, forKey: key) }
        apply()
    }

    /// A typical, good-looking state for screenshots. Never saved.
    func showcase() {
        persist = false
        showUncorkCard = false
        enabled = true; masterStrength = 1.0; requireTouch = true
        scrollOn = true; scrollStep = 50; scrollStrength = 0.8; scrollStopAtEnd = true
        zoomOn = true; zoomStrength = 0.9
        swipeOn = true; swipeStrength = 1.0
        edgesOn = true; edgesStrength = 1.0
        hoverOn = false; textureOn = false
        musicOn = true; musicStrength = 1.0; musicSensitivity = 0.5; musicMode = .rhythm; musicOffset = 0
        checkUpdates = true; launchAtLogin = true
        accessibilityGranted = true
        music.showcase()
    }

    /// Push the current settings into the engine and effects.
    func apply() {
        let engine = HapticEngine.shared
        engine.enabled = enabled
        engine.masterStrength = masterStrength
        engine.requireTouch = requireTouch
        engine.openMode = openMode

        input.scroll.enabled = scrollOn
        input.scroll.step = scrollStep
        input.scroll.strength = scrollStrength
        input.scroll.stopAtEnd = scrollStopAtEnd
        input.edges.enabled = edgesOn
        input.edges.strength = edgesStrength
        input.hover.enabled = hoverOn
        input.hover.strength = hoverStrength
        input.texture.enabled = textureOn
        input.texture.step = textureStep
        input.texture.strength = textureStrength

        gestures.zoomEnabled = zoomOn
        gestures.zoomStrength = zoomStrength
        gestures.swipeEnabled = swipeOn
        gestures.swipeStrength = swipeStrength

        music.strength = musicStrength
        music.sensitivity = musicSensitivity
        music.mode = musicMode
        music.offsetMS = musicOffset
        speaker.volume = speakerVolume
        speaker.sound = speakerSound
        speaker.muteSpeakers = speakerMute
        guard started else { return }
        if enabled && musicOn && !speakerOn { music.start() } else { music.stop() }
        if enabled && speakerOn { speaker.start() } else { speaker.stop() }
    }

    func start() {
        guard !started else { return }
        started = true
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        Log.write("app: Thrum \(version) start, haptics \(MT.hapticsAvailable ? "ok" : "MISSING"), touch \(MT.touchAvailable ? "ok" : "MISSING")")
        apply()
        HapticEngine.shared.start()
        let gestures = self.gestures
        TouchMonitor.shared.onFrame.append { fingers, now in
            gestures.process(fingers, now: now, surface: TouchMonitor.shared.surfaceMM)
        }
        TouchMonitor.shared.start()
        input.start()
        speaker.onStoppedBySelf = { [weak self] in self?.speakerOn = false }
        apply()
        // `open -a Thrum --args -registerLoginItem YES` (launch argument only, never a stored setting).
        if defaults.volatileDomain(forName: UserDefaults.argumentDomain)["registerLoginItem"] != nil,
           defaults.bool(forKey: "registerLoginItem") {
            setLaunchAtLogin(true)
        }
        if checkUpdates { updater.checkIfDue() }
        if hasSeenWelcome {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.askForAccessibilityOnce() }
        }
        if defaults.double(forKey: UncorkPromo.firstLaunchKey) == 0 {
            defaults.set(Date().timeIntervalSince1970, forKey: UncorkPromo.firstLaunchKey)
        }
        showUncorkCard = UncorkPromo.cardDue()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            guard let self, self.persist else { return }
            let due = UncorkPromo.cardDue()
            if self.showUncorkCard != due { self.showUncorkCard = due }
        }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Log.write("app: woke up, reopening the trackpad")
            HapticEngine.shared.reset()
            TouchMonitor.shared.restart()
            if self?.checkUpdates == true { self?.updater.checkIfDue() }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshStats() }
        var lastLogged = ""
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let s = HapticEngine.shared.stats
            let line = "stats: sent \(s.sent), no finger \(s.droppedNoTouch), busy \(s.droppedBusy), failed \(s.failed) \(s.lastError) | \(self.effectCounters) | touch frames \(TouchMonitor.shared.frames), events \(self.input.events)\(self.speaker.running ? ", speaker frames \(self.speaker.framesSent)" : "")"
            if line != lastLogged { lastLogged = line; Log.write(line) }
        }
    }

    /// Something that is switched on can't work until Accessibility is allowed.
    var needsAccessibility: Bool {
        !accessibilityGranted && (hoverOn || (scrollOn && scrollStopAtEnd))
    }

    /// Per-effect counters, for the settings window and the log.
    var effectCounters: String {
        let g = gestures
        let s = input.scroll
        return "scroll \(s.ticks) (quiet at page end \(s.silenced), end knocks \(s.endKnocks)), zoom \(g.zoomTicks), rotate \(g.rotateTicks), swipe \(g.swipeTicks), desktop walls \(g.wallKnocks), edges \(input.edges.hits), vetoed \(g.vetoed)"
    }

    private func refreshStats() {
        let s = HapticEngine.shared.stats
        var line = tr("\(s.sent) pulses · \(s.droppedNoTouch) skipped without a finger", "Ударов \(s.sent) · без пальца пропущено \(s.droppedNoTouch)")
        if s.failed > 0 { line += tr(" · \(s.failed) errors (\(s.lastError))", " · ошибок \(s.failed) (\(s.lastError))") }
        if statsLine != line { statsLine = line }
        let trusted = AXIsProcessTrusted()
        if accessibilityGranted != trusted { accessibilityGranted = trusted }
    }

    /// "place" ends up in the link (?src=thrum-<place>).
    func openUncork(_ place: String) {
        NSWorkspace.shared.open(UncorkPromo.url(place))
        if place == "card" { dismissUncorkCard() }
    }

    func dismissUncorkCard() {
        defaults.set(true, forKey: UncorkPromo.doneKey)
        showUncorkCard = false
    }

    func askForAccessibility() {
        if persist { defaults.set(true, forKey: "accessibilityAsked") }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(options)
    }

    /// macOS asks once by itself: after the welcome window, or on the first start of a version
    /// that needs the permission for something already switched on (the end of a page).
    func askForAccessibilityOnce() {
        guard persist, needsAccessibility, !defaults.bool(forKey: "accessibilityAsked") else { return }
        askForAccessibility()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("login item: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// The speaker switch goes through here: the first time, the warning has to be accepted.
    func requestSpeaker(_ on: Bool) {
        guard on else { speakerOn = false; return }
        if speakerAcknowledged { speakerOn = true; return }
        let alert = NSAlert()
        alert.messageText = tr("Play music through the trackpad?", "Включить музыку из трекпада?")
        alert.informativeText = tr(
            "This is an experiment. The haptic motor works without a break while music plays, and nobody knows how that affects it in the long run. Thrum keeps the tones below Apple's own strongest factory tone and the beat pulses within the strength of a normal click, and switches the mode off after 5 minutes. Use it for short demos, not as your speaker.",
            "Это эксперимент. Пока играет музыка, вибромотор работает без перерыва, и как это скажется на нём со временем, никто не знает. Thrum держит тоны ниже самого сильного заводского тона Apple, а толчки на бит не сильнее обычного клика, и выключает режим через 5 минут. Это для коротких показов, а не вместо динамиков.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: tr("Turn on", "Включить"))
        alert.addButton(withTitle: tr("Cancel", "Отмена"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            speakerAcknowledged = true
            speakerOn = true
        } else {
            objectWillChange.send()   // flip the switch back
        }
    }

    // MARK: tests from the panel and the welcome window

    /// Waits (up to 15 s) for a finger on the trackpad, then runs `body` on a background queue.
    func withFinger(_ title: String, _ body: @escaping () -> Void) {
        testStatus = tr("Rest a finger on the trackpad…", "Положи палец на трекпад…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let deadline = Date().addingTimeInterval(15)
            while !TouchMonitor.shared.isTouching(within: 0) && Date() < deadline { usleep(20_000) }
            guard TouchMonitor.shared.isTouching(within: 0.3) else {
                DispatchQueue.main.async { self?.testStatus = tr("No finger on the trackpad", "Не дождался пальца") }
                return
            }
            DispatchQueue.main.async { self?.testStatus = title }
            usleep(300_000)
            body()
            HapticEngine.shared.drain()
            DispatchQueue.main.async { self?.testStatus = "" }
        }
    }

    func demo() {
        withFinger(tr("Feel this: click, tick, tap, knock, thump, bass, snap", "Щупаем: клик, щелчок, тап, стук, толчок, бас, хлопок")) {
            for wave in [Waveform.system(6)] + Waveform.presets {
                HapticEngine.shared.playNow(wave, strength: 1.0)
                usleep(450_000)
            }
        }
    }

    func motorTest() {
        let mode = openMode
        withFinger(tr("5 taps, mode “\(mode.title)”", "5 щелчков, способ «\(mode.title)»")) {
            for _ in 0..<5 {
                HapticEngine.shared.playNow(.tap, strength: 1.0, mode: mode)
                usleep(300_000)
            }
        }
    }
}
