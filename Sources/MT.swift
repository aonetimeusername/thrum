import Foundation
import IOKit

/// Bindings to the private MultitouchSupport framework, resolved at runtime with dlsym.
///
/// What is known (checked on a MacBook Pro M3 Pro, macOS 27.0.1, see docs/HOW-IT-WORKS.md):
/// - MTActuatorActuate(actuator, id, flags, intensity, timeScale). Valid ids: 1-6, 15, 16.
///   intensity scales the base pulse (result clamped to 14...70) and the tones (x255).
///   timeScale scales durations (base pulse clamped to 4...8 ms). 0 means "factory value".
///   flags bit 0/1/2 apply the Light/Medium/Firm multipliers of the system click setting.
/// - MTActuationCreateFromDictionary(dict, 0) builds a custom waveform with the same keys
///   as the factory table (BaseWaveform, BaseMultipliers, Tones, ToneMultipliers).
/// - Contact frames: 96-byte records, normalized x/y at +32/+36, state at +20, size at +48.
enum MT {
    typealias ActuatorCreateFn = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    typealias ActuatorOpenFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32
    typealias ActuatorCloseFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
    typealias ActuatorActuateFn = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32
    typealias ActuationCreateFn = @convention(c) (UnsafeMutableRawPointer, UInt64) -> UnsafeMutableRawPointer?
    typealias ActuationActuateFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, Float, Float, UInt32) -> Int32
    typealias DeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    typealias ContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    typealias RegisterContactFn = @convention(c) (UnsafeMutableRawPointer?, ContactCallback) -> Void
    typealias DeviceStartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    typealias DeviceStopFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    typealias DeviceIsBuiltInFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool

    static let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    static let handle: UnsafeMutableRawPointer? = dlopen(path, RTLD_NOW)

    private static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else {
            Log.write("MultitouchSupport: symbol \(name) not found")
            return nil
        }
        return unsafeBitCast(p, to: T.self)
    }

    static let actuatorCreate = sym("MTActuatorCreateFromDeviceID", ActuatorCreateFn.self)
    static let actuatorOpen = sym("MTActuatorOpen", ActuatorOpenFn.self)
    static let actuatorClose = sym("MTActuatorClose", ActuatorCloseFn.self)
    static let actuatorActuate = sym("MTActuatorActuate", ActuatorActuateFn.self)
    static let actuationCreate = sym("MTActuationCreateFromDictionary", ActuationCreateFn.self)
    static let actuationActuate = sym("MTActuationActuate", ActuationActuateFn.self)
    static let deviceCreateList = sym("MTDeviceCreateList", DeviceCreateListFn.self)
    static let registerContact = sym("MTRegisterContactFrameCallback", RegisterContactFn.self)
    static let unregisterContact = sym("MTUnregisterContactFrameCallback", RegisterContactFn.self)
    static let deviceStart = sym("MTDeviceStart", DeviceStartFn.self)
    static let deviceStop = sym("MTDeviceStop", DeviceStopFn.self)
    static let deviceIsBuiltIn = sym("MTDeviceIsBuiltIn", DeviceIsBuiltInFn.self)

    static var hapticsAvailable: Bool {
        actuatorCreate != nil && actuatorOpen != nil && actuatorClose != nil
            && actuatorActuate != nil && actuationCreate != nil && actuationActuate != nil
    }

    static var touchAvailable: Bool {
        deviceCreateList != nil && registerContact != nil && deviceStart != nil
    }

    struct ActuatorDevice: CustomStringConvertible {
        let id: UInt64
        let product: String
        let builtIn: Bool
        var description: String { "\(product) [\(builtIn ? "built-in" : "external")] id=\(id)" }
    }

    /// The multitouch devices in the IORegistry, by registry entry ID. A trackpad that drops off Bluetooth and comes
    /// back is a new entry, even though it is the same trackpad: its old handles are dead. Nil when the registry
    /// can't be read: that is not the same as no devices.
    static func multitouchServices() -> Set<UInt64>? {
        var result = Set<UInt64>()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { result.insert(id) }
        }
        return result
    }

    /// Multitouch devices that report ActuationSupported, built-in first.
    static func actuatorDevices() -> [ActuatorDevice] {
        var result: [ActuatorDevice] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard (prop("ActuationSupported") as? Bool) == true,
                  let id = (prop("Multitouch ID") as? NSNumber)?.uint64Value else { continue }
            let product = prop("Product") as? String ?? "Trackpad"
            let builtIn = (prop("MT Built-In") as? Bool) ?? false
            result.append(ActuatorDevice(id: id, product: product, builtIn: builtIn))
        }
        return result.sorted { $0.builtIn && !$1.builtIn }
    }

    /// Builds a custom actuation; keeps the dictionary alive for the duration of the call.
    static func makeActuation(_ dictionary: NSDictionary) -> UnsafeMutableRawPointer? {
        guard let create = actuationCreate else { return nil }
        return withExtendedLifetime(dictionary) {
            create(Unmanaged.passUnretained(dictionary).toOpaque(), 0)
        }
    }

    static func describe(_ code: Int32) -> String {
        switch UInt32(bitPattern: code) {
        case 0: return "ok"
        case 0xe00002c2: return "bad argument"
        case 0xe00002f0: return "not found"
        case 0xe00002cd: return "not open"
        case 0xe00002c5: return "exclusive access"
        default: return String(format: "0x%08x", UInt32(bitPattern: code))
        }
    }
}
