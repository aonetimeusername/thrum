import Foundation
import IOKit
import QuartzCore

/// One contact from a raw multitouch frame.
struct Finger {
    var id: Int32
    var state: Int32      // 3 make touch, 4 touching, 5 break touch
    var x: Float          // 0...1, left to right
    var y: Float          // 0...1, bottom to top
    var size: Float
    /// Force on the glass from the Force Touch sensors (+52). Units are the driver's own; 0 on
    /// trackpads without force sensing. Calibrated against the system click with `--pressure-probe`.
    var pressure: Float = 0
}

extension Finger {
    /// Within what a trackpad reports. A frame read wrong (a new macOS changing the record) gives NaN or huge
    /// numbers, and the touch monitor lets such frames through until it has seen 50: whoever turns a position or a
    /// force into a step count, a mouse move or a learned threshold skips a finger that isn't sane.
    var isSane: Bool { x > -0.2 && x < 1.2 && y > -0.2 && y < 1.2 && abs(pressure) < 10_000 }
}

/// Raw finger data straight from the trackpad (no permission needed).
/// Record layout (96 bytes): id +16, state +20, normalized x/y +32/+36 and their velocity +40/+44,
/// capacitance total +48, force +52, angle +56, ellipse axes +60/+64, position in mm +68/+72, density +92.
/// Used to know whether a finger is on the pad and to recognise pinch / rotate / swipes.
final class TouchMonitor {
    static let shared = TouchMonitor()

    /// Physical size of the touch surface, mm (read from the IORegistry on start).
    private(set) var surfaceMM = CGSize(width: 124.8, height: 76.8)
    private(set) var running = false
    private(set) var layoutLooksWrong = false
    /// The multitouch devices in the IORegistry when the monitor last started: `TrackpadWatch` compares with them.
    private(set) var services: Set<UInt64> = []
    /// How many of them started without an error then.
    private(set) var devicesStarted = 0

    /// Frame listeners, called on the multitouch thread. Keep them light.
    var onFrame: [([Finger], Double) -> Void] = []

    private let lock = NSLock()
    private var lastContact = -1.0
    private var _fingers = 0
    private var _frames = 0
    private var badFrames = 0
    private var devices: [UnsafeMutableRawPointer] = []
    private var deviceList: CFArray?

    var frames: Int { lock.lock(); defer { lock.unlock() }; return _frames }
    var fingerCount: Int { lock.lock(); defer { lock.unlock() }; return _fingers }

    func isTouching(within seconds: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard lastContact > 0 else { return false }
        let age = CACurrentMediaTime() - lastContact
        // Frames arrive ~120 times a second while touched; a stale count (frames stopped) does not count.
        return (_fingers > 0 && age < 0.3) || age < seconds
    }

    func start() {
        guard !running else { return }
        // Read before the device list: a trackpad turning up in between is then a change to pick up, not a miss.
        // When the IORegistry can't be read just now, none are known: the next check then opens everything again
        // and asks again whether there is a Force Touch trackpad, which can't be read just now either.
        services = MT.multitouchServices() ?? []
        devicesStarted = 0
        guard MT.touchAvailable, let list = MT.deviceCreateList!()?.takeRetainedValue() else {
            if !MT.touchAvailable { Log.write("touch: MultitouchSupport functions are missing") }
            return
        }
        readSurfaceSize()
        deviceList = list
        let count = CFArrayGetCount(list)
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            MT.registerContact!(dev, touchFrameCallback)
            let result = MT.deviceStart!(dev, 0)
            devices.append(dev)
            if result == 0 { devicesStarted += 1 }
            Log.write("touch: device \(i) started (\(MT.describe(result)))")
        }
        running = !devices.isEmpty
    }

    func stop() {
        for dev in devices {
            MT.unregisterContact?(dev, touchFrameCallback)
            _ = MT.deviceStop?(dev)
        }
        devices.removeAll()
        deviceList = nil
        devicesStarted = 0
        running = false
    }

    func restart() {
        stop()
        start()
    }

    fileprivate func handle(_ data: UnsafeMutableRawPointer?, count: Int32, time: Double) {
        var fingers: [Finger] = []
        if let data = data, count > 0, count <= 20 {
            fingers.reserveCapacity(Int(count))
            for i in 0..<Int(count) {
                let p = data.advanced(by: i * 96)
                let f = Finger(id: p.load(fromByteOffset: 16, as: Int32.self),
                               state: p.load(fromByteOffset: 20, as: Int32.self),
                               x: p.load(fromByteOffset: 32, as: Float.self),
                               y: p.load(fromByteOffset: 36, as: Float.self),
                               size: p.load(fromByteOffset: 48, as: Float.self),
                               pressure: p.load(fromByteOffset: 52, as: Float.self))
                fingers.append(f)
            }
        }
        let contacts = fingers.filter { $0.state >= 3 && $0.state <= 5 }
        let sane = fingers.allSatisfy { $0.x > -0.2 && $0.x < 1.2 && $0.y > -0.2 && $0.y < 1.2 && $0.state >= 0 && $0.state < 10 }
        let now = CACurrentMediaTime()
        lock.lock()
        _frames += 1
        _fingers = contacts.count
        if !contacts.isEmpty { lastContact = now }
        if !sane { badFrames += 1 }
        let broken = badFrames > 50
        lock.unlock()
        if broken {
            if !layoutLooksWrong {
                layoutLooksWrong = true
                Log.write("touch: frame layout looks wrong on this macOS, gestures disabled (finger presence still works)")
            }
            return
        }
        let touching = contacts.filter { $0.state == 4 }
        for listener in onFrame { listener(touching, now) }
    }

    private func readSurfaceSize() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func num(_ key: String) -> Double? {
                (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue
            }
            if let w = num("Sensor Surface Width"), let h = num("Sensor Surface Height"), w > 0, h > 0 {
                surfaceMM = CGSize(width: w / 100, height: h / 100)
                return
            }
        }
    }
}

/// Trackpads coming and going while Thrum runs: a Magic Trackpad switched on, or connecting over Bluetooth after
/// Thrum started at login. IOKit tells when a multitouch device appears or goes; a second later, once it has
/// settled, `check()` compares the devices in the IORegistry with the ones the touch monitor started with, and
/// only a real difference calls `onChange`. The app also calls `check()` every minute, in case a notice is missed.
final class TrackpadWatch {
    static let shared = TrackpadWatch()

    /// Called on main when the devices differ from the ones the touch monitor started with.
    var onChange: (() -> Void)?

    private let current: () -> Set<UInt64>?
    private let startedWith: () -> Set<UInt64>
    private let started: () -> Int
    private let settle: Double
    private let retries: [Double]
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var pending: DispatchWorkItem?
    private var retry: DispatchWorkItem?

    /// The self-test passes its own lists and short waits. `retries`: after a change, if fewer devices started than
    /// the IORegistry lists (MultitouchSupport may not be ready for a new trackpad yet), how long to wait before
    /// each new try: 3 s, then 7 s more. Then it's left until the next change or wake, so a Mac where the two never
    /// agree isn't restarted over and over.
    init(current: @escaping () -> Set<UInt64>? = MT.multitouchServices,
         startedWith: @escaping () -> Set<UInt64> = { TouchMonitor.shared.services },
         started: @escaping () -> Int = { TouchMonitor.shared.devicesStarted },
         settle: Double = 1, retries: [Double] = [3, 7]) {
        self.current = current
        self.startedWith = startedWith
        self.started = started
        self.settle = settle
        self.retries = retries
    }

    /// Main thread. `noticed`: the check at the end of a notice's settling, which gives fresh tries even when the
    /// devices are the ones the last open saw.
    func check(noticed: Bool = false) {
        // A notice is settling: its own check comes within `settle`. Checking now would reopen before the trackpad
        // settled and leave the notice nothing to do.
        guard noticed || pending == nil else { return }
        guard let now = current() else {
            // The IORegistry can't be read just now. The minute's check leaves it to the next one; a notice would be
            // lost that way, so it opens everything again and gets its tries.
            guard noticed else { return }
            Log.write("touch: the multitouch devices can't be read at a notice, opening them again")
            reopen(then: retries)
            return
        }
        let before = startedWith()
        if now != before {
            Log.write("touch: trackpads changed, \(before.count) → \(now.count) multitouch devices")
        } else if noticed, started() < now.count {
            // The devices the last open saw, but not all of them started: a last try can take in a trackpad that
            // turned up meanwhile without starting it. A notice gets fresh tries; the minute's check alone doesn't.
            Log.write("touch: \(started()) of \(now.count) multitouch devices started at a notice, trying again")
        } else {
            return
        }
        reopen(then: retries)
    }

    private func reopen(then waits: [Double]) {
        retry?.cancel()
        retry = nil
        onChange?()
        // When the IORegistry can't be read just now, the tries go on: giving up could leave a trackpad unopened.
        let running = started(), listed = current()?.count
        if let listed, running >= listed { return }
        let of = listed.map { "\($0)" } ?? "?"
        guard let wait = waits.first else {
            Log.write("touch: \(running) of \(of) multitouch devices started, left until the next change or wake")
            return
        }
        Log.write("touch: \(running) of \(of) multitouch devices started, trying again in \(String(format: "%g", wait)) s")
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retry = nil
            // Waking, or another change, may have started them all in the meantime.
            if let listed = self.current()?.count, self.started() >= listed { return }
            self.reopen(then: Array(waits.dropFirst()))
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// A notice from IOKit (main thread): Bluetooth brings a device up in steps, so wait for it to settle, then
    /// check once for the whole burst.
    func noticed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.check(noticed: true)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settle, execute: work)
    }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        var found = 0
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"), { me, iterator in
                TrackpadWatch.drain(iterator)
                guard let me else { return }
                Unmanaged<TrackpadWatch>.fromOpaque(me).takeUnretainedValue().noticed()
            }, me, &iterator)
            guard result == KERN_SUCCESS else {
                Log.write("touch: can't watch for trackpads (\(type): \(result))")
                continue
            }
            iterators.append(iterator)
            // Emptying the iterator arms the notice; the devices already there are not news.
            let n = Self.drain(iterator)
            if type == kIOFirstMatchNotification { found = n }
        }
        Log.write("touch: watching for trackpads, \(found) multitouch devices now")
    }

    @discardableResult
    private static func drain(_ iterator: io_iterator_t) -> Int {
        var n = 0
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service); n += 1 }
        return n
    }
}

private func touchFrameCallback(_ device: UnsafeMutableRawPointer?, _ data: UnsafeMutableRawPointer?, _ count: Int32, _ time: Double, _ frame: Int32) -> Int32 {
    TouchMonitor.shared.handle(data, count: count, time: time)
    return 0
}
