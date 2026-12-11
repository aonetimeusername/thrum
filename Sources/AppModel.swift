import AppKit
import Carbon.HIToolbox
import ApplicationServices
import ServiceManagement

/// Settings (saved in UserDefaults) and the wiring between them and the effects.
/// What "Pointer texture" feels like.
enum SandGrain: String, CaseIterable, Identifiable {
    case fine, coarse
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fine: return tr("Fine", "Мелкое")
        case .coarse: return tr("Coarse", "Крупное")
        }
    }
    var recipe: TextureStream.Recipe { self == .fine ? .fine : .coarse }
}

enum TextureStyle: String, CaseIterable, Identifiable {
    case sand, ribs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sand: return tr("Sand", "Песок")
        case .ribs: return tr("Ribs", "Рябь")
        }
    }
}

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
    @Published var textureStyle: TextureStyle { didSet { save(textureStyle.rawValue, "textureStyle") } }
    @Published var sandDensity: Double { didSet { save(sandDensity, "sandDensity") } }
    @Published var sandStrength: Double { didSet { save(sandStrength, "sandStrength") } }
    @Published var sandPressure: Double { didSet { save(sandPressure, "sandPressure") } }
    @Published var sandGrain: SandGrain { didSet { save(sandGrain.rawValue, "sandGrain") } }
    @Published var pressOn: Bool { didSet { save(pressOn, "pressOn") } }
    @Published var pressStrength: Double { didSet { save(pressStrength, "pressStrength") } }
    @Published var pressSteps: Double { didSet { save(pressSteps, "pressSteps") } }
    /// Deep-click force learned on the panel (0 = not yet).
    @Published var deepForce: Double { didSet { save(deepForce, "deepForce") } }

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

    /// Game zones: the feature is on. The zones act only while a remembered game is in front
    /// (⌃⌥G in a game adds or removes it), never right after launch in another app.
    @Published var zonesOn: Bool { didSet { save(zonesOn, "zonesOn") } }
    @Published var zoneSet: ZoneSet {
        didSet { if persist, let d = try? JSONEncoder().encode(zoneSet) { defaults.set(d, forKey: "zoneSet") }; apply() }
    }
    @Published var zoneApps: [ZoneApp] {
        didSet { if persist, let d = try? JSONEncoder().encode(zoneApps) { defaults.set(d, forKey: "zoneApps") }; apply() }
    }
    @Published private(set) var zonesActive = false
    /// The remembered game the zones are on for, nil while they are off.
    private var zonesGame: String?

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
        textureStyle = TextureStyle(rawValue: stored.string(forKey: "textureStyle") ?? "") ?? .sand
        sandDensity = double("sandDensity", 1.5)
        sandStrength = double("sandStrength", 0.8)
        sandPressure = double("sandPressure", 0.5)
        sandGrain = SandGrain(rawValue: stored.string(forKey: "sandGrain") ?? "") ?? .fine
        pressOn = bool("pressOn", false)
        pressStrength = double("pressStrength", 1.0)
        pressSteps = double("pressSteps", 2)
        deepForce = double("deepForce", 0)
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
        zonesOn = bool("zonesOn", false)
        zoneSet = stored.data(forKey: "zoneSet").flatMap { try? JSONDecoder().decode(ZoneSet.self, from: $0) } ?? .standard
        // 1.1.0 could remember Wine as a whole ("org.winehq.wine"), which caught Steam and every Wine window: drop it.
        zoneApps = (stored.data(forKey: "zoneApps").flatMap { try? JSONDecoder().decode([ZoneApp].self, from: $0) } ?? [])
            .filter { !ZoneApp.isWine($0.id) && $0.id.lowercased() != "wine:steam" }   // 1.1.1: Steam's loader copy, shared by games
        hasSeenWelcome = bool("hasSeenWelcome", false)
        checkUpdates = bool("checkUpdates", true)
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Zones on exactly while a remembered game is in front.
    func refreshZones() {
        let keys = NSWorkspace.shared.frontmostApplication.map(ZoneApp.keys(of:))
        let front = keys?.now
        if let moved = ZoneApp.movedOver(zoneApps, from: keys?.legacy, to: front?.id) {
            // A game remembered by 1.1.1 came to the front. Setting the list comes back here through apply(),
            // with nothing left to move.
            Log.write("zones: \(front?.name ?? "a game") remembered by 1.1.1, now under \(front?.id ?? "?")")
            zoneApps = moved
            return
        }
        let game = front.flatMap { f in zoneApps.contains { $0.id == f.id } ? f.id : nil }
        let next = enabled && zonesOn ? game : nil
        if Self.switchesGame(from: zonesGame, to: next) { setZonesActive(false) }
        zonesGame = next
        setZonesActive(next != nil)
    }

    /// Straight from one remembered game into another the zones go off and on again, so nothing held in the first
    /// game (a key, a button, a steering offset) carries into the second.
    static func switchesGame(from current: String?, to next: String?) -> Bool {
        guard let current, let next else { return false }
        return current != next
    }

    private func setZonesActive(_ on: Bool) {
        if zonesActive != on { zonesActive = on }
        guard on != GameZones.shared.isActive else { return }
        GameZones.shared.setActive(on)
        input.pressure.enabled = enabled && pressOn && PressureEffect.forceSupported && !on
        input.pressure.setLearnsClicks(!on, at: CACurrentMediaTime())
        if on && zoneSet.holdsPointer { PointerHold.shared.start() } else { PointerHold.shared.stop() }
        TextureStream.shared.recipe = on ? .fine : sandGrain.recipe
        HapticEngine.shared.gameMode = on
    }

    /// The key that remembers or forgets the game in front: ⌃⌥G. Caps Lock doesn't count, and a held key's
    /// repeats are ignored (each one would remember and forget the game again).
    static func isZonesHotkey(_ e: NSEvent) -> Bool {
        !e.isARepeat && e.keyCode == UInt16(kVK_ANSI_G)
            && e.modifierFlags.intersection([.command, .control, .option, .shift]) == [.control, .option]
    }

    /// ⌃⌥G: add the app in front to the zone games, or take it off.
    func toggleZonesHere() {
        guard enabled, zonesOn, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        guard let ref = ZoneApp.of(app) else {
            // Plain Wine with no program name to go by: remembering it would catch Steam and every other Wine window.
            Log.write("zones: can't tell \(app.localizedName ?? "this program") apart from other Wine programs, not remembered")
            HapticEngine.shared.playNow(.knock, strength: 1)
            return
        }
        if zoneApps.contains(where: { $0.id == ref.id }) {
            zoneApps.removeAll { $0.id == ref.id }
            Log.write("zones: forgot \(ref.name)")
        } else {
            zoneApps.append(ref)
            Log.write("zones: remembered \(ref.name) (\(ref.id))")
        }
        refreshZones()
        HapticEngine.shared.playNow(zonesActive ? .thump : .tick, strength: 1)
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
        hoverOn = false; textureOn = false; pressOn = false; zonesOn = false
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

        // Thrum switched off: no clicks, and no Accessibility queries either (page ends, buttons under the cursor).
        input.scroll.enabled = enabled && scrollOn
        input.scroll.step = scrollStep
        input.scroll.strength = scrollStrength
        input.scroll.stopAtEnd = scrollStopAtEnd
        input.edges.enabled = edgesOn
        input.edges.strength = edgesStrength
        input.hover.enabled = enabled && hoverOn
        input.hover.strength = hoverStrength
        input.texture.enabled = textureOn && textureStyle == .ribs
        input.texture.step = textureStep
        input.texture.strength = textureStrength
        // The sand needs the motor to itself; the speaker experiment has its own stream.
        input.sand.enabled = enabled && textureOn && textureStyle == .sand && !speakerOn
        input.sand.strength = sandStrength
        input.sand.density = sandDensity
        input.sand.pressureCoupling = sandPressure
        TextureStream.shared.recipe = zonesActive ? .fine : sandGrain.recipe
        input.pressure.enabled = enabled && pressOn && PressureEffect.forceSupported && !zonesActive
        GameZones.shared.set = zoneSet
        GameZones.shared.calibrate(click: input.pressure.clickThreshold, deep: input.pressure.deepThreshold)
        if started { refreshZones() }
        input.pressure.strength = pressStrength
        input.pressure.steps = Int(pressSteps.rounded())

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

    /// Sand stream counters for the stats line, empty until it has run once.
    private var sandCounters: String {
        let t = TextureStream.shared.stats
        guard t.sessions > 0 else { return "" }
        let usual = input.sand.usualPointingForce
        return " | sand: runs \(t.sessions), grains \(t.grains) in \(t.grainFrames) frames, pulses via sand \(t.pulses), failed \(t.failed), late \(t.late), usual force \(Int(usual))\(t.limited > 0 ? ", thinned by the motor limit \(t.limited) hops" : "")"
    }

    /// Press travel counters for the stats line.
    private var zoneCounters: String {
        guard zonesOn else { return "" }
        let c = GameZones.shared.counters
        return " | zones: \(zoneApps.count) games, on \(c.activations)×, key events \(c.keyEvents), clicks \(c.buttonEvents), mouse moves \(c.moves), pointer events held \(PointerHold.shared.dropped)"
    }

    private var pressCounters: String {
        let p = input.pressure
        guard PressureEffect.forceSupported else { return "" }
        let deep = p.deepThreshold.map { "\(Int($0))" } ?? "not calibrated"
        return " | press: click at \(Int(p.clickThreshold)) from \(p.clickSamples) clicks, deep \(deep), steps \(p.stepsPlayed), deep thuds \(p.deepPlayed)"
    }

    func start() {
        guard !started else { return }
        started = true
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        Log.write("app: Thrum \(version) start, haptics \(MT.hapticsAvailable ? "ok" : "MISSING"), touch \(MT.touchAvailable ? "ok" : "MISSING"), accessibility \(AXIsProcessTrusted() ? "granted" : "NOT granted")")
        apply()
        HapticEngine.shared.start()
        let gestures = self.gestures
        TouchMonitor.shared.onFrame.append { fingers, now in
            gestures.process(fingers, now: now, surface: TouchMonitor.shared.surfaceMM)
        }
        let sand = input.sand
        TouchMonitor.shared.onFrame.append { fingers, now in
            sand.fingerFrame(fingers, at: now, surface: TouchMonitor.shared.surfaceMM)
        }
        sand.onStart = { TextureStream.shared.poke() }
        let pressure = input.pressure
        pressure.restoreDeep(Float(deepForce))
        pressure.onDeepLearned = { [weak self] value in
            DispatchQueue.main.async {
                self?.deepForce = Double(value)
                Log.write("press: deep click learned at force \(Int(value)) (click \(Int(pressure.clickThreshold)))")
            }
        }
        TouchMonitor.shared.onFrame.append { fingers, now in
            pressure.process(fingers, at: now, surface: TouchMonitor.shared.surfaceMM)
        }
        let zones = GameZones.shared
        TouchMonitor.shared.onFrame.append { fingers, now in
            zones.process(fingers, at: now, surface: TouchMonitor.shared.surfaceMM)
        }
        zones.onHum = { TextureStream.shared.poke() }
        TextureStream.shared.source = { now in
            if zones.isActive { return zones.hum(at: now) }
            return sand.rate(at: now, scrolling: InputActivity.shared.scrolling(at: now))
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.refreshZones() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            GameZones.shared.setActive(false)
            PointerHold.shared.stop()
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if AppModel.isZonesHotkey(e) { DispatchQueue.main.async { self?.toggleZonesHere() } }
        }
        TouchMonitor.shared.start()
        TrackpadWatch.shared.onChange = { [weak self] in self?.reopenTrackpads() }
        TrackpadWatch.shared.start()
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
            // A Mac that never sleeps checks once a day too, and a failed check is tried again an hour later.
            if self.checkUpdates { self.updater.checkIfDue() }
        }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Log.write("app: woke up, reopening the trackpad")
            self?.reopenTrackpads()
            // A little later: right after waking the network is often not back yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                if self?.checkUpdates == true { self?.updater.checkIfDue() }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshStats() }
        var lastLogged = ""
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let s = HapticEngine.shared.stats
            let line = "stats: sent \(s.sent), no finger \(s.droppedNoTouch), busy \(s.droppedBusy), failed \(s.failed) \(s.lastError) | \(self.effectCounters) | touch frames \(TouchMonitor.shared.frames), events \(self.input.events)\(self.speaker.running ? ", speaker frames \(self.speaker.framesSent)" : "")\(self.sandCounters)\(self.pressCounters)\(self.zoneCounters)"
            if line != lastLogged { lastLogged = line; Log.write(line) }
            TrackpadWatch.shared.check()   // in case IOKit's notice of a trackpad coming or going was missed
        }
    }

    /// After sleep, and when a trackpad comes or goes: touches and the motor are set up again, and whether there is
    /// a Force Touch trackpad at all is asked again (the panel, the press travel and the zones depend on it).
    private func reopenTrackpads() {
        HapticEngine.shared.reset()
        TouchMonitor.shared.restart()
        HapticEngine.shared.refreshAvailability()
        PressureEffect.refreshForceSupported()
        objectWillChange.send()
        apply()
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
