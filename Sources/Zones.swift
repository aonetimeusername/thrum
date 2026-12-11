import AppKit
import Carbon.HIToolbox
import QuartzCore

// Game zones: the trackpad split into sections, each one a pedal, a key or a mouse button, pressed
// with force. macOS gives no virtual gamepad without a restricted entitlement (CoreHID virtual
// devices, 2026), so the output is keys and mouse buttons; a pedal's force becomes how long its key
// is held (gas at 40 % = W held 40 % of the time, in steps no shorter than a game frame).

enum ZoneAction: String, Codable, CaseIterable, Identifiable {
    case none, gas, brake, steer, camera, key, leftClick, rightClick, twoStage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return tr("Nothing (pointer)", "Ничего (курсор)")
        case .gas: return tr("Gas", "Газ")
        case .brake: return tr("Brake", "Тормоз")
        case .steer: return tr("Steering (slide)", "Руль (веди пальцем)")
        case .camera: return tr("Camera (mouse)", "Камера (мышь)")
        case .key: return tr("Key", "Клавиша")
        case .leftClick: return tr("Left click", "Левая кнопка мыши")
        case .rightClick: return tr("Right click", "Правая кнопка мыши")
        case .twoStage: return tr("Light / deep click", "Лёгкий / глубокий клик")
        }
    }
    var short: String {
        switch self {
        case .steer: return tr("Steering", "Руль")
        case .camera: return tr("Camera", "Камера")
        case .twoStage: return tr("Two clicks", "Два клика")
        case .leftClick: return tr("Left click", "Левый клик")
        case .rightClick: return tr("Right click", "Правый клик")
        case .none: return tr("Pointer", "Курсор")
        default: return title
        }
    }
    /// Force sets how much, not just on/off.
    var isPedal: Bool { self == .gas || self == .brake }
    /// The Start slider's range. A key or a button can't start at 0: no finger at all would count as pressed.
    var startRange: ClosedRange<Double> { isPedal ? 0...0.6 : 0.02...0.6 }
    var usesKey: Bool { self == .gas || self == .brake || self == .key || self == .steer }
}

struct ZoneKey: Codable, Equatable, Hashable {
    var code: UInt16
    var label: String

    static let w = ZoneKey(code: UInt16(kVK_ANSI_W), label: "W")
    static let s = ZoneKey(code: UInt16(kVK_ANSI_S), label: "S")
    static let a = ZoneKey(code: UInt16(kVK_ANSI_A), label: "A")
    static let d = ZoneKey(code: UInt16(kVK_ANSI_D), label: "D")
    static let space = ZoneKey(code: UInt16(kVK_Space), label: "Space")
    static let e = ZoneKey(code: UInt16(kVK_ANSI_E), label: "E")

    /// What the editor's key field listens to: keys, and modifiers, which come only as flag changes.
    static let editorEvents: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]

    /// A readable name for a key pressed in the editor, or nil for an event that names no key: a modifier let go,
    /// Caps Lock or Fn.
    static func from(_ event: NSEvent) -> ZoneKey? {
        let code = Int(event.keyCode)
        if event.type == .flagsChanged {
            // A flag change has no characters (asking it for them throws): a modifier is pressed when its flag is set.
            guard let m = modifiers[code], event.modifierFlags.contains(m.flag) else { return nil }
            return ZoneKey(code: UInt16(code), label: m.label)
        }
        guard event.type == .keyDown else { return nil }
        let label = names[code] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        return ZoneKey(code: UInt16(code), label: label.isEmpty ? "#\(code)" : label)
    }

    private static let names: [Int: String] = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Escape: "Esc",
                                               kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←",
                                               kVK_RightArrow: "→", kVK_Delete: "Delete"]
    /// Caps Lock and Fn aren't here: they don't name a key a game could use.
    private static let modifiers: [Int: (label: String, flag: NSEvent.ModifierFlags)] = [
        kVK_Shift: ("Shift", .shift), kVK_RightShift: ("Right Shift", .shift),
        kVK_Control: ("Ctrl", .control), kVK_RightControl: ("Right Ctrl", .control),
        kVK_Option: ("Option", .option), kVK_RightOption: ("Right Option", .option),
        kVK_Command: ("Cmd", .command), kVK_RightCommand: ("Right Cmd", .command),
    ]
}

struct Zone: Codable, Equatable, Identifiable {
    var id = UUID()
    /// 0...1, y from the top, as the editor draws the pad.
    var x: Double, y: Double, w: Double, h: Double
    var action: ZoneAction = .none
    var key: ZoneKey?
    /// Steering: the key for the right side (`key` is the left one).
    var keyRight: ZoneKey?
    /// Share of the press travel (light touch ... deep click) where it starts and where it is full.
    var start = 0.1
    var full = 0.5
    /// Feel it: an engine hum on the gas, ABS on a hard brake, a tick when a key goes down,
    /// a tick at straight ahead and a knock at full lock on the steering.
    var feel = true
    // Added later, optional so older saved sets still load.
    var steerByMouse: Bool?
    var centreInZone: Bool?
    var lockMM: Double?
    var mouseRange: Double?
    var cameraStick: Bool?
    var sensitivity: Double?

    /// Steering moves the mouse (smooth, for games with mouse steering) instead of pulsing two keys.
    var steersByMouse: Bool { get { steerByMouse ?? false } set { steerByMouse = newValue } }
    /// Straight ahead is the middle of the zone, not where the finger landed.
    var centredInZone: Bool { get { centreInZone ?? false } set { centreInZone = newValue } }
    /// Slide for full lock (steering) or full speed (camera stick), mm.
    var fullLockMM: Double { get { lockMM ?? 14 } set { lockMM = newValue } }
    /// Mouse steering: how far the mouse goes for full lock, px.
    var mouseTravel: Double { get { mouseRange ?? 400 } set { mouseRange = newValue } }
    /// Camera: hold the finger off centre and it keeps turning (a stick), instead of moving like a mouse.
    var isStick: Bool { get { cameraStick ?? false } set { cameraStick = newValue } }
    var speed: Double { get { sensitivity ?? 1 } set { sensitivity = newValue } }

    func contains(x px: Double, yFromTop py: Double) -> Bool {
        px >= x && px < x + w && py >= y && py < y + h
    }
}

enum ZoneLayout: String, CaseIterable, Identifiable {
    case whole, leftRight, topAndBottomPair, quarters, threeColumns
    var id: String { rawValue }
    var title: String {
        switch self {
        case .whole: return tr("Whole pad", "Целиком")
        case .leftRight: return tr("Left | right", "Лево | право")
        case .topAndBottomPair: return tr("Top + bottom pair", "Верх + низ на два")
        case .quarters: return tr("2 × 2", "2 × 2")
        case .threeColumns: return tr("Three columns", "Три колонки")
        }
    }
    var rects: [(Double, Double, Double, Double)] {
        switch self {
        case .whole: return [(0, 0, 1, 1)]
        case .leftRight: return [(0, 0, 0.5, 1), (0.5, 0, 0.5, 1)]
        case .topAndBottomPair: return [(0, 0, 1, 0.5), (0, 0.5, 0.5, 0.5), (0.5, 0.5, 0.5, 0.5)]
        case .quarters: return [(0, 0, 0.5, 0.5), (0.5, 0, 0.5, 0.5), (0, 0.5, 0.5, 0.5), (0.5, 0.5, 0.5, 0.5)]
        case .threeColumns: return [(0, 0, 1.0 / 3, 1), (1.0 / 3, 0, 1.0 / 3, 1), (2.0 / 3, 0, 1.0 / 3, 1)]
        }
    }
    func zones() -> [Zone] { rects.map { Zone(x: $0.0, y: $0.1, w: $0.2, h: $0.3) } }
}

struct ZoneSet: Codable, Equatable {
    var preset: String
    var layout: String
    var zones: [Zone]
    /// The pointer keeps moving and clicking (shooters aim with it); otherwise it holds still while a
    /// finger is on the pad, so pressing the gas doesn't drag the camera or click on things.
    var pointer: Bool

    /// Thrum moves the mouse itself (camera, mouse steering): the real pointer must hold still.
    var holdsPointer: Bool { !pointer || zones.contains { $0.action == .camera || ($0.action == .steer && $0.steersByMouse) } }

    struct Preset: Identifiable {
        let id: String
        let title: String
        let make: () -> ZoneSet
    }

    static let presets: [Preset] = [
        Preset(id: "race", title: tr("Racing", "Гонки")) {
            var z = ZoneLayout.topAndBottomPair.zones()
            z[0].action = .steer; z[0].key = .a; z[0].keyRight = .d
            z[1].action = .brake; z[1].key = .s
            z[2].action = .gas; z[2].key = .w
            return ZoneSet(preset: "race", layout: ZoneLayout.topAndBottomPair.rawValue, zones: z, pointer: false)
        },
        Preset(id: "pedals", title: tr("Pedals, steer on keys", "Гонки, руль на клавишах")) {
            var z = ZoneLayout.leftRight.zones()
            z[0].action = .brake; z[0].key = .s
            z[1].action = .gas; z[1].key = .w
            return ZoneSet(preset: "pedals", layout: ZoneLayout.leftRight.rawValue, zones: z, pointer: false)
        },
        Preset(id: "shooter", title: tr("Shooter: two clicks", "Шутер: два клика")) {
            var z = ZoneLayout.whole.zones()
            z[0].action = .twoStage
            return ZoneSet(preset: "shooter", layout: ZoneLayout.whole.rawValue, zones: z, pointer: true)
        },
        Preset(id: "action", title: tr("Action: camera + buttons", "Экшен: камера и кнопки")) {
            var z = ZoneLayout.topAndBottomPair.zones()
            z[0].action = .camera
            z[1].action = .key; z[1].key = .space; z[1].start = 0.12
            z[2].action = .key; z[2].key = .e; z[2].start = 0.12
            return ZoneSet(preset: "action", layout: ZoneLayout.topAndBottomPair.rawValue, zones: z, pointer: false)
        },
        Preset(id: "platformer", title: tr("Platformer", "Платформер")) {
            var z = ZoneLayout.threeColumns.zones()
            z[0].action = .key; z[0].key = .a
            z[1].action = .key; z[1].key = .space
            z[2].action = .key; z[2].key = .d
            for i in z.indices { z[i].start = 0.12 }
            return ZoneSet(preset: "platformer", layout: ZoneLayout.threeColumns.rawValue, zones: z, pointer: false)
        },
    ]
    static var standard: ZoneSet { presets[0].make() }
}

/// A game the zones turn on in. Wine games have no bundle id: the executable path stands in.
struct ZoneApp: Codable, Hashable, Identifiable {
    var id: String
    var name: String

    /// The app as Thrum remembers it, or nil when it can't be told apart from other programs.
    static func of(_ app: NSRunningApplication) -> ZoneApp? { keys(of: app).now }

    /// The app as Thrum remembers it now and, for a Wine game, the key 1.1.1 gave it (see `legacyKey`).
    static func keys(of app: NSRunningApplication) -> (now: ZoneApp?, legacy: String?) {
        let arguments = isWine(app.bundleIdentifier) ? processArguments(app.processIdentifier) : []
        let path = app.executableURL?.path
        return (identify(bundleID: app.bundleIdentifier, executable: path, name: app.localizedName, arguments: arguments),
                legacyKey(bundleID: app.bundleIdentifier, executable: path, arguments: arguments))
    }

    /// 1.1.1 keyed a Wine program by the loader copy's file name before its .exe; since 1.1.2 the .exe goes first.
    /// So a game Uncork starts from a copy named after it, with its .exe on the command line, was remembered by 1.1.1
    /// as "wine:Counter-Strike 2" and is "wine:cs2.exe" now. Nil for Steam's copy: under it 1.1.1 remembered Steam.
    /// Every program started from the copy (a launcher, the game, its helpers) has the same 1.1.1 key.
    static func legacyKey(bundleID: String?, executable: String?, arguments: [String]) -> String? {
        guard isWine(bundleID), arguments.contains(where: { windowsExe($0) != nil }) else { return nil }
        let file = executable.map { ($0 as NSString).lastPathComponent } ?? ""
        guard !file.isEmpty, !genericWineNames.contains(file.lowercased()), file.lowercased() != "steam" else { return nil }
        return "wine:" + file
    }

    /// The remembered entry an app goes by: its key now or, for a Wine game remembered by 1.1.1, its key then. An
    /// entry from 1.1.1 is kept as it is and covers every program started from the game's loader copy, as it did
    /// in 1.1.1: moving it over to one .exe could hand it to a launcher or a helper that came to the front first.
    static func entry(in apps: [ZoneApp], key: String?, legacy: String?) -> ZoneApp? {
        apps.first { $0.id == key } ?? apps.first { $0.id == legacy }
    }

    /// The remembered games without this app, by both its keys: forgetting only one would leave it remembered.
    static func forgetting(_ apps: [ZoneApp], key: String?, legacy: String?) -> [ZoneApp] {
        apps.filter { $0.id != key && $0.id != legacy }
    }

    /// Wine reports one bundle identifier for every program it runs (Steam, its helpers, games started without
    /// their own bundle), so for Wine the program is told apart by the Windows .exe on its command line, else by
    /// the loader's file name when it was copied under the program's name. The .exe goes first: a game Uncork has
    /// no name for yet runs from Steam's own loader copy ("Steam"), and only the .exe tells it from Steam. Only file
    /// names count: the folder of the runtime changes with updates.
    static func identify(bundleID: String?, executable: String?, name: String?, arguments: [String]) -> ZoneApp? {
        let file = executable.map { ($0 as NSString).lastPathComponent } ?? ""
        guard isWine(bundleID) else {
            guard let id = bundleID ?? executable ?? name else { return nil }
            return ZoneApp(id: id, name: name ?? (file.isEmpty ? id : file))
        }
        let usefulName = name.flatMap { genericWineNames.contains($0.lowercased()) ? nil : $0 }
        let copy = !file.isEmpty && !genericWineNames.contains(file.lowercased()) ? file : nil
        if let exe = arguments.lazy.compactMap(windowsExe).first {
            // The copy's name reads better than "drt.exe", unless it is Steam's copy the game merely inherited:
            // then the Dock says "Steam" too, and only the .exe is the game's own.
            let inherited = copy?.lowercased() == "steam" && exe.lowercased() != "steam.exe"
            return ZoneApp(id: "wine:" + exe.lowercased(), name: inherited ? exe : usefulName ?? copy ?? exe)
        }
        if let copy { return ZoneApp(id: "wine:" + copy, name: usefulName ?? copy) }
        return nil
    }

    static let genericWineNames: Set<String> = ["wine", "wine64", "wine-preloader", "wine64-preloader", "wineloader"]

    static func isWine(_ bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return id == "org.winehq.wine" || id.hasPrefix("org.winehq.wine.")
    }

    /// "C:\Games\Foo\Foo.exe" or "/…/drive_c/Foo/foo.EXE" → the file name; nil for anything that isn't an .exe.
    static func windowsExe(_ arg: String) -> String? {
        let last = arg.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? ""
        return last.lowercased().hasSuffix(".exe") && last.count > 4 ? last : nil
    }

    /// Which program a process runs, to tell apart programs that share a key (`--zone-apps`): for Wine the whole path
    /// of the .exe (both spellings of drive C read the same, case doesn't count), else the loader's path. Any other
    /// app is its key: several processes of one app are one program.
    static func program(key: String, wine: Bool, loader: String?, exeArgument: String?) -> String {
        guard wine else { return key }
        if let exe = exeArgument {
            var path = exe.lowercased().replacingOccurrences(of: "\\", with: "/")
            if let r = path.range(of: "/drive_c/") { path = "c:/" + path[r.upperBound...] }
            return path
        }
        return (loader ?? key).lowercased()
    }

    /// Keys that more than one program runs under: remembering one would catch the others.
    static func clashes(_ rows: [(key: String, program: String)]) -> [String: Set<String>] {
        var programs: [String: Set<String>] = [:]
        for r in rows { programs[r.key, default: []].insert(r.program) }
        return programs.filter { $0.value.count > 1 }
    }

    /// The command line of a process of the same user (KERN_PROCARGS2), [] when it can't be read.
    static func processArguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = MemoryLayout<Int32>.size
        while i < size && buf[i] != 0 { i += 1 }        // the executable path
        while i < size && buf[i] == 0 { i += 1 }        // its padding
        var args: [String] = []
        while args.count < argc && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

/// Where zone output goes: real key and mouse events, or a recorder in the self-test.
protocol ZoneOutput: AnyObject {
    func key(_ code: UInt16, down: Bool)
    func mouse(_ button: CGMouseButton, down: Bool)
    /// Relative mouse movement in points (games that capture the mouse read the deltas).
    func mouseMove(dx: Double, dy: Double)
}

/// Marks events Thrum posts itself, so the pointer hold lets them through.
let thrumEventMark: Int64 = 0x7468_726D

final class SystemZoneOutput: ZoneOutput {
    private let source = CGEventSource(stateID: .hidSystemState)

    func key(_ code: UInt16, down: Bool) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: thrumEventMark)
        e.post(tap: .cghidEventTap)
    }

    func mouse(_ button: CGMouseButton, down: Bool) {
        let at = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType = switch (button, down) {
        case (.left, true): .leftMouseDown
        case (.left, false): .leftMouseUp
        case (.right, true): .rightMouseDown
        case (.right, false): .rightMouseUp
        default: down ? .otherMouseDown : .otherMouseUp
        }
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: button) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: thrumEventMark)
        e.post(tap: .cghidEventTap)
        if button == .left { leftDown = down }
    }

    private var leftDown = false

    func mouseMove(dx: Double, dy: Double) {
        guard abs(dx) < 100_000, abs(dy) < 100_000 else { return }   // NaN or junk: Int64(_:) would stop the app
        let at = CGEvent(source: nil)?.location ?? .zero
        var to = CGPoint(x: at.x + dx, y: at.y + dy)
        let screens = Self.displaysBounds()
        if !screens.isNull { to.x = min(max(to.x, screens.minX), screens.maxX - 1); to.y = min(max(to.y, screens.minY), screens.maxY - 1) }
        let type: CGEventType = leftDown ? .leftMouseDragged : .mouseMoved
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: .left) else { return }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
        e.setIntegerValueField(.eventSourceUserData, value: thrumEventMark)
        e.post(tap: .cghidEventTap)
    }

    private static func displaysBounds() -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(8, &ids, &count) == .success else { return .null }
        return ids.prefix(Int(count)).reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
    }
}

/// Turns a level 0...1 into key down/up with the same average, never switching faster than a game
/// frame (a 4 ms tap of W can fall between two frames and never be seen).
struct KeyModulator {
    static let minDwell = 0.018
    private(set) var down = false
    private var since = 0.0
    private var error = 0.0
    private var last = -1.0

    mutating func step(level: Double, at now: Double) -> Bool {
        let dt = last < 0 ? 0 : min(0.05, now - last)
        last = now
        if level <= 0.02 { error = 0; return set(false, now) }
        if level >= 0.97 { error = 0; return set(true, now) }
        error += (level - (down ? 1 : 0)) * dt
        error = max(-0.05, min(0.05, error))
        guard now - since >= Self.minDwell else { return down }
        if down, error < 0 { return set(false, now) }
        if !down, error > 0 { return set(true, now) }
        return down
    }

    private mutating func set(_ value: Bool, _ now: Double) -> Bool {
        if value != down { down = value; since = now }
        return down
    }
}

/// The engine: which finger is in which zone, how hard it presses, what that sends.
final class GameZones {
    static let shared = GameZones()

    struct Live {
        struct Dot { var x: Double; var yFromTop: Double; var travel: Double; var zone: UUID? }
        var dots: [Dot] = []
        var levels: [UUID: Double] = [:]
        var active = false
    }

    var output: ZoneOutput = SystemZoneOutput()
    /// A resting thumb and the deep click, in force units. A finger lying still presses up to
    /// ~90 on a 120 click (08.12.2026), so rest sits at 0.6 of the click and nothing below it counts.
    var restForce: Float = 72
    var deepForce: Float = 330

    /// Thresholds from this Mac's click and learned deep click (capped: a hard press overshoots).
    func calibrate(click: Float, deep: Float?) {
        let c = max(60, click)
        restForce = 0.6 * c
        deepForce = min(deep ?? c * 2.6, c * 2.8)
        clickTravel = Double(c - restForce) / Double(max(40, deepForce - restForce))
    }
    /// Where the trackpad's own click sits on the travel (camera zones click there).
    private(set) var clickTravel = 0.18

    /// Counters for the stats line.
    struct Counters { var keyEvents = 0, buttonEvents = 0, activations = 0, moves = 0 }
    private var _counters = Counters()
    var counters: Counters { lock.lock(); defer { lock.unlock() }; return _counters }
    /// Plays the feel pulses; the self-test swaps it.
    var player: (Waveform, Double) -> Void = { HapticEngine.shared.playNow($0, strength: $1) }
    var onActiveChanged: ((Bool) -> Void)?
    /// Runs its own 4 ms output clock; the self-test turns it off and drives `tick` itself.
    var usesTimer = true
    /// Self-test only: runs inside a tick after it has read the state and before it sends anything.
    var midTick: (() -> Void)?

    private let lock = NSLock()
    private var _set = ZoneSet.standard
    private var _active = false
    /// Finger id -> zone it landed in (sticky until it lifts) and where it landed (steering).
    private var owner: [Int32: (zone: UUID, x0: Double, y0: Double)] = [:]
    private var dots: [Live.Dot] = []
    private var levels: [UUID: Double] = [:]
    private var lastFrame = 0.0
    private var modulators: [UInt16: KeyModulator] = [:]
    private var keysDown: Set<UInt16> = []
    private var buttonsDown: Set<UInt32> = []
    private var latched: Set<UUID> = []
    private var nextAbs = 0.0
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "thrum.zones", qos: .userInteractive)

    var set: ZoneSet {
        get { lock.lock(); defer { lock.unlock() }; return _set }
        set {
            lock.lock()
            let changed = _set != newValue
            if changed { _set = newValue; owner = [:] }
            let active = _active
            lock.unlock()
            // The old set's zones aren't looked at any more, so what they hold would stay held: let go of all of it.
            // On the zones queue: unlike switching off, the timer keeps running, and a tick that slipped in between
            // could press a key after the release without it being on record. The new set presses from the next tick.
            if changed && active { queue.sync { releaseAll() } }
        }
    }
    /// The gas is pressed: wake the texture stream for the engine hum.
    var onHum: (() -> Void)?

    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return _active }

    func setActive(_ on: Bool) {
        lock.lock()
        let changed = on != _active
        _active = on
        if changed && on { _counters.activations += 1 }
        lock.unlock()
        guard changed else { return }
        if on {
            if usesTimer { startTimer() }
        } else {
            stopTimer()
            // A tick already running read "on" before this and may still press a key: let it finish first,
            // so the release below is the last word. Nothing on the zones queue ever waits for the caller.
            queue.sync {}
            releaseAll()
        }
        onActiveChanged?(on)
        if usesTimer { Log.write("zones: \(on ? "on" : "off") (\(set.preset))") }
    }

    var live: Live {
        lock.lock(); defer { lock.unlock() }
        let fresh = CACurrentMediaTime() - lastFrame < 0.1
        return Live(dots: fresh ? dots : [], levels: fresh ? levels : [:], active: _active)
    }

    /// Press travel: 0 at a light touch, 1 at the deep click.
    func travel(_ force: Float) -> Double {
        let span = max(40, Double(deepForce - restForce))
        return max(0, min(1.2, Double(force - restForce) / span))
    }

    /// How much a zone is on, 0...1, from the travel (start..full).
    static func level(travel: Double, zone: Zone) -> Double {
        let span = max(0.02, zone.full - zone.start)
        return max(0, min(1, (travel - zone.start) / span))
    }

    /// Steering: -1...1 from the slide, full lock at `lockMM`, gentler near the centre so small
    /// slides make small corrections.
    static func steer(dxMM: Double, lockMM: Double = 14) -> Double {
        let u = max(-1, min(1, dxMM / max(4, lockMM)))
        if abs(u) < 0.05 { return 0 }
        return (u < 0 ? -1 : 1) * pow(abs(u), 1.5)
    }

    /// The editor is open: compute the live view (and feel the steering) even with the zones off.
    var previewing: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _previewing }
        set { lock.lock(); _previewing = newValue; lock.unlock() }
    }
    private var _previewing = false
    private var lastPos: [Int32: (x: Double, y: Double)] = [:]
    /// Camera, mouse-like: finger movement waiting to go out (mm).
    private var pendingMove: [UUID: (dx: Double, dy: Double)] = [:]
    /// Camera, stick-like: where the finger is off its landing point, -1...1 per axis.
    private var stick: [UUID: (x: Double, y: Double)] = [:]
    private var steerSide: [UUID: Int] = [:]
    private var steerAtLock: Set<UUID> = []

    func process(_ fingers: [Finger], at now: Double, surface: CGSize) {
        var feel: [(Waveform, Double)] = []
        lock.lock()
        guard _active || _previewing else {
            lastFrame = now
            forgetFingers()
            lock.unlock()
            return
        }
        // Junk in the frame (see Finger.isSane): the whole frame is left out, as if it never came. Leaving out only
        // the bad finger would cost it its zone, and the next frame would press whatever lies under it now (a pedal
        // changing without a lift). Junk that keeps coming looks like no frames at all: the tick lets everything go
        // after 0.1 s, and from then on the fingers are forgotten too, so the next clean frame starts over like a
        // new touch instead of pressing what a finger held before.
        if fingers.contains(where: { $0.state >= 1 && $0.state <= 5 && !$0.isSane }) {
            if now - lastFrame >= 0.1 { forgetFingers() }
            lock.unlock()
            return
        }
        lastFrame = now
        let zones = _set.zones
        let width = Double(surface.width), height = Double(surface.height)
        var seen = Set<Int32>()
        var newDots: [Live.Dot] = []
        var newLevels: [UUID: Double] = [:]
        var newStick: [UUID: (x: Double, y: Double)] = [:]
        for f in fingers where f.state >= 1 && f.state <= 5 {
            let x = Double(f.x), yTop = 1 - Double(f.y)
            // A palm on the very edge is not a finger (it set the thumb probe off once).
            if owner[f.id] == nil, x < 0.02 || x > 0.98 || yTop < 0.015 || yTop > 0.985 { continue }
            seen.insert(f.id)
            if owner[f.id] == nil, let z = zones.first(where: { $0.contains(x: x, yFromTop: yTop) }) {
                owner[f.id] = (z.id, x, yTop)
            }
            let t = travel(f.pressure)
            let land = owner[f.id]
            newDots.append(Live.Dot(x: x, yFromTop: yTop, travel: t, zone: land?.zone))
            defer { lastPos[f.id] = (x, yTop) }
            guard let land, let z = zones.first(where: { $0.id == land.zone }) else { continue }
            switch z.action {
            case .steer:
                let centre = z.centredInZone ? z.x + z.w / 2 : land.x0
                let v = Self.steer(dxMM: (x - centre) * width, lockMM: z.fullLockMM)
                if abs(v) >= abs(newLevels[z.id] ?? 0) { newLevels[z.id] = v }
            case .camera:
                newLevels[z.id] = max(newLevels[z.id] ?? 0, t)
                if z.isStick {
                    let r = max(4, z.fullLockMM)
                    newStick[z.id] = (max(-1, min(1, (x - land.x0) * width / r)), max(-1, min(1, (yTop - land.y0) * height / r)))
                } else if _active, let p = lastPos[f.id] {
                    // Only while the zones are on: movement made with them off (the editor open, other apps)
                    // would otherwise go out all at once on the first tick after they come on.
                    let m = pendingMove[z.id] ?? (0, 0)
                    pendingMove[z.id] = (m.dx + (x - p.x) * width, m.dy + (yTop - p.y) * height)
                }
            case .twoStage, .key, .leftClick, .rightClick:
                newLevels[z.id] = max(newLevels[z.id] ?? 0, t)
            default:
                newLevels[z.id] = max(newLevels[z.id] ?? 0, Self.level(travel: t, zone: z))
            }
        }
        for z in zones where z.action == .steer {
            if let v = newLevels[z.id] {
                if z.feel { feel += steerFeel(z.id, v) }
            } else {
                steerSide[z.id] = nil; steerAtLock.remove(z.id)
            }
        }
        owner = owner.filter { seen.contains($0.key) }
        lastPos = lastPos.filter { seen.contains($0.key) }
        dots = newDots
        levels = newLevels
        stick = newStick
        lock.unlock()
        for (wave, strength) in feel { player(wave, strength) }
    }

    /// Every finger and what it was doing, forgotten. With the lock held.
    private func forgetFingers() {
        dots = []; levels = [:]; owner = [:]; lastPos = [:]; stick = [:]; steerSide = [:]; steerAtLock = []
    }

    /// Steering you can feel without looking: a tick coming back to straight, a knock at full lock.
    private func steerFeel(_ id: UUID, _ v: Double) -> [(Waveform, Double)] {
        var out: [(Waveform, Double)] = []
        let side = v > 0 ? 1 : v < 0 ? -1 : 0
        if side == 0, let last = steerSide[id], last != 0 { out.append((.tick, 0.9)) }
        steerSide[id] = side
        if abs(v) >= 0.99 {
            if steerAtLock.insert(id).inserted { out.append((.knock, 0.9)) }
        } else if abs(v) < 0.85 {
            steerAtLock.remove(id)
        }
        return out
    }

    // MARK: output

    private func startTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick(at: CACurrentMediaTime()) }
        timer = t
        t.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    /// One output step. Public for the self-test, which drives time itself.
    func tick(at now: Double) {
        lock.lock()
        let active = _active
        let fresh = now - lastFrame < 0.1
        let zones = _set.zones
        let lv = fresh ? levels : [:]
        let sticks = fresh ? stick : [:]
        var moves = fresh ? pendingMove : [:]
        pendingMove = [:]
        if !fresh { moves = [:] }
        let dt = lastTick < 0 ? 0.004 : min(0.05, max(0, now - lastTick))
        lastTick = now
        let deepTravel = 1.0
        let clickAt = clickTravel
        let holds = _set.holdsPointer
        lock.unlock()
        guard active else { return }
        midTick?()
        var moveX = 0.0, moveY = 0.0

        var wantKeys: [UInt16: Double] = [:]
        var wantButtons: [CGMouseButton: Bool] = [:]
        var hum = 0.0, absOn = false
        for z in zones {
            let v = lv[z.id] ?? 0
            switch z.action {
            case .none: break
            case .gas, .brake:
                if let k = z.key { wantKeys[k.code] = max(wantKeys[k.code] ?? 0, v) }
                if z.feel {
                    if z.action == .gas { hum = max(hum, v) } else if v > 0.85 { absOn = true }
                }
            case .steer:
                if z.steersByMouse {
                    // The mouse sits where the finger is: lifting the finger brings it back to straight.
                    let target = v * z.mouseTravel
                    lock.lock(); let was = steerOffset[z.id] ?? 0; steerOffset[z.id] = target; lock.unlock()
                    moveX += target - was
                } else {
                    if let l = z.key { wantKeys[l.code] = max(wantKeys[l.code] ?? 0, max(0, -v)) }
                    if let r = z.keyRight { wantKeys[r.code] = max(wantKeys[r.code] ?? 0, max(0, v)) }
                }
            case .camera:
                // The trackpad's own click is the left button, the deep click the right one.
                let left = latch(z.id, v, start: clickAt)
                wantButtons[.left] = (wantButtons[.left] ?? false) || left
                let right = deepLatch(z.id, v, deep: deepTravel)
                wantButtons[.right] = (wantButtons[.right] ?? false) || right
                if z.isStick, let s = sticks[z.id] {
                    func curve(_ u: Double) -> Double { abs(u) < 0.08 ? 0 : (u < 0 ? -1 : 1) * pow(abs(u), 1.6) }
                    let pxPerSecond = 1400 * z.speed
                    moveX += curve(s.x) * pxPerSecond * dt
                    moveY += curve(s.y) * pxPerSecond * dt
                } else if let m = moves[z.id] {
                    let pxPerMM = 14 * z.speed
                    moveX += m.dx * pxPerMM
                    moveY += m.dy * pxPerMM
                }
            case .key:
                let on = latch(z.id, v, start: z.start)
                if let k = z.key { wantKeys[k.code] = max(wantKeys[k.code] ?? 0, on ? 1 : 0) }
                if on, z.feel { feelTick(z.id) }
            case .leftClick, .rightClick:
                let on = latch(z.id, v, start: z.start)
                let b: CGMouseButton = z.action == .leftClick ? .left : .right
                wantButtons[b] = (wantButtons[b] ?? false) || on
            case .twoStage:
                // The light click is the trackpad's own, unless the pointer is held: then macOS never gets it, so
                // the zone presses the left button itself at the click. The deep one is the right button.
                let light = holds && latch(z.id, v, start: clickAt)
                wantButtons[.left] = (wantButtons[.left] ?? false) || light
                let on = deepLatch(z.id, v, deep: deepTravel)
                wantButtons[.right] = (wantButtons[.right] ?? false) || on
            }
        }
        lock.lock()
        for (code, level) in wantKeys {
            var m = modulators[code] ?? KeyModulator()
            let down = m.step(level: level, at: now)
            modulators[code] = m
            if down != keysDown.contains(code) {
                if down { keysDown.insert(code) } else { keysDown.remove(code) }
                _counters.keyEvents += 1
                lock.unlock(); output.key(code, down: down); lock.lock()
            }
        }
        for (button, down) in wantButtons where down != buttonsDown.contains(button.rawValue) {
            if down { buttonsDown.insert(button.rawValue) } else { buttonsDown.remove(button.rawValue) }
            _counters.buttonEvents += 1
            lock.unlock(); output.mouse(button, down: down); lock.lock()
        }
        rumble = (hum, absOn)
        moveRest.x += moveX; moveRest.y += moveY
        let sendX = moveRest.x.rounded(.towardZero), sendY = moveRest.y.rounded(.towardZero)
        moveRest.x -= sendX; moveRest.y -= sendY
        if sendX != 0 || sendY != 0 { _counters.moves += 1 }
        lock.unlock()
        if sendX != 0 || sendY != 0 { output.mouseMove(dx: sendX, dy: sendY) }
        if hum > 0.02 { onHum?() }
        if absOn, now >= nextAbs { nextAbs = now + 0.07; player(.tick, 1.0) }
    }

    private var ticked: Set<UUID> = []
    private func feelTick(_ id: UUID) {
        lock.lock(); let first = ticked.insert(id).inserted; lock.unlock()
        if first { player(.tick, 0.9) }
    }

    /// A button zone goes down at its start and up a little below it. A start of 0 would count "no finger"
    /// as pressed and flip the key every tick, so the start is never below 2 % (older saved sets included).
    private func latch(_ id: UUID, _ travel: Double, start: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let start = max(0.02, start)
        let on = latched.contains(id) ? travel > max(0.01, start - 0.04) : travel >= start
        if on { latched.insert(id) } else { latched.remove(id); ticked.remove(id) }
        return on
    }

    private func deepLatch(_ id: UUID, _ travel: Double, deep: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let on = deepLatched.contains(id) ? travel > deep * 0.75 : travel >= deep * 0.95
        if on { deepLatched.insert(id) } else { deepLatched.remove(id) }
        return on
    }
    private var deepLatched: Set<UUID> = []
    private var steerOffset: [UUID: Double] = [:]
    private var moveRest = (x: 0.0, y: 0.0)
    private var lastTick = -1.0

    /// Lets go of every key and button Thrum holds (mode off, app switch, quit).
    func releaseAll() {
        lock.lock()
        let keys = keysDown, buttons = buttonsDown
        let back = -steerOffset.values.reduce(0, +)
        keysDown = []; buttonsDown = []; modulators = [:]; latched = []; deepLatched = []; ticked = []
        steerOffset = [:]; pendingMove = [:]; moveRest = (0, 0); lastTick = -1
        rumble = (0, false)
        lock.unlock()
        for k in keys { output.key(k, down: false) }
        for b in buttons { output.mouse(CGMouseButton(rawValue: b) ?? .left, down: false) }
        // Mouse steering left off lock: bring it back to straight.
        if abs(back) >= 1 { output.mouseMove(dx: back.rounded(), dy: 0) }
    }

    /// Engine hum for the gas: (level, ABS on). Read by the texture stream.
    private var rumble: (hum: Double, abs: Bool) = (0, false)

    /// The texture stream's source while the zones are on: a low hum that thickens with the gas.
    func hum(at now: Double) -> (lambda: Double, intensity: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard _active, now - lastFrame < 0.1, rumble.hum > 0.02 else { return nil }
        return (40 + 200 * rumble.hum, 0.8 + 0.4 * rumble.hum)
    }

    var holdsSomething: Bool { lock.lock(); defer { lock.unlock() }; return !keysDown.isEmpty || !buttonsDown.isEmpty }
}

/// Holds the pointer still while the zones are on and a finger is on the pad, so pressing the gas
/// doesn't move the camera or click things. Needs Accessibility; Thrum's own events pass.
final class PointerHold {
    static let shared = PointerHold()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var dropped = 0
    /// Buttons whose down went through: their up must too.
    fileprivate var passedDown: Set<Int> = []

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        guard AXIsProcessTrusted() else { Log.write("zones: pointer hold needs Accessibility, not granted"); return }
        // Buttons held right now (the click that brought the game to the front) keep their up.
        if CGEventSource.buttonState(.combinedSessionState, button: .left) { passedDown.insert(0) }
        if CGEventSource.buttonState(.combinedSessionState, button: .right) { passedDown.insert(1) }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .rightMouseUp, .rightMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let hold = Unmanaged<PointerHold>.fromOpaque(refcon!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = hold.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == thrumEventMark { return Unmanaged.passUnretained(event) }
            // A button that went down before the hold keeps its drags and its up (else it sticks).
            switch type {
            case .leftMouseUp, .leftMouseDragged, .rightMouseUp, .rightMouseDragged:
                let button = type == .leftMouseUp || type == .leftMouseDragged ? 0 : 1
                if hold.passedDown.contains(button) {
                    if type == .leftMouseUp || type == .rightMouseUp { hold.passedDown.remove(button) }
                    return Unmanaged.passUnretained(event)
                }
            default: break
            }
            guard GameZones.shared.isActive, TouchMonitor.shared.isTouching(within: 0.15) else {
                if type == .leftMouseDown { hold.passedDown.insert(0) }
                if type == .rightMouseDown { hold.passedDown.insert(1) }
                return Unmanaged.passUnretained(event)
            }
            hold.dropped += 1
            return nil
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.write("zones: pointer hold could not start (Accessibility?)")
            return
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }
}
