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
        guard !running, MT.touchAvailable, let list = MT.deviceCreateList!()?.takeRetainedValue() else {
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

private func touchFrameCallback(_ device: UnsafeMutableRawPointer?, _ data: UnsafeMutableRawPointer?, _ count: Int32, _ time: Double, _ frame: Int32) -> Int32 {
    TouchMonitor.shared.handle(data, count: count, time: time)
    return 0
}
