import ColorSync
import CoreGraphics
import Foundation

/// What a three- or four-finger swipe will do on this Mac: the person's trackpad gesture settings,
/// and which desktops exist next to the current one (SkyLight, private; read only).
enum Desktops {
    enum Swipe { case desktops, pages, missionControl, nothing }

    struct Settings {
        var threeHorizontal = 2, fourHorizontal = 2, threeVertical = 2, fourVertical = 2
        var threeFingerDrag = false
    }

    private static let lock = NSLock()
    private static var cached: (Settings, Double)?

    /// The trackpad settings, re-read at most every 5 seconds.
    static func settings() -> Settings {
        let now = Date().timeIntervalSince1970
        lock.lock(); defer { lock.unlock() }
        if let cached, now - cached.1 < 5 { return cached.0 }
        var s = Settings()
        if let d = UserDefaults(suiteName: "com.apple.AppleMultitouchTrackpad") {
            func int(_ key: String, _ fallback: Int) -> Int { d.object(forKey: key) == nil ? fallback : d.integer(forKey: key) }
            s.threeHorizontal = int("TrackpadThreeFingerHorizSwipeGesture", 2)
            s.fourHorizontal = int("TrackpadFourFingerHorizSwipeGesture", 2)
            s.threeVertical = int("TrackpadThreeFingerVertSwipeGesture", 2)
            s.fourVertical = int("TrackpadFourFingerVertSwipeGesture", 2)
            s.threeFingerDrag = d.bool(forKey: "TrackpadThreeFingerDrag")
        }
        cached = (s, now)
        return s
    }

    /// What macOS does with this swipe, given the settings.
    static func meaning(fingers: Int, horizontal: Bool, settings s: Settings) -> Swipe {
        if fingers == 3 && s.threeFingerDrag { return .nothing }        // three fingers drag windows instead
        let value = horizontal ? (fingers == 3 ? s.threeHorizontal : s.fourHorizontal)
                               : (fingers == 3 ? s.threeVertical : s.fourVertical)
        switch (horizontal, value) {
        case (_, 0): return .nothing
        case (true, 1): return .pages
        case (true, _): return .desktops
        case (false, _): return .missionControl
        }
    }

    /// Fingers moving left bring the next desktop (to the right); moving right, the previous one.
    static func canMove(index: Int, count: Int, fingersMovedLeft: Bool) -> Bool {
        fingersMovedLeft ? index + 1 < count : index > 0
    }

    /// Position of the current desktop among the desktops and full-screen apps of the display under
    /// the pointer, or nil if SkyLight doesn't answer.
    static func position() -> (index: Int, count: Int)? {
        guard let connection = sky.connection, let copy = sky.copySpaces,
              let list = copy(connection())?.takeRetainedValue() as? [[String: Any]], !list.isEmpty else { return nil }
        var display = list.first!
        if list.count > 1, let uuid = pointerDisplayUUID(),
           let match = list.first(where: { ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(uuid) == .orderedSame }) {
            display = match
        }
        guard let current = (display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
              let spaces = display["Spaces"] as? [[String: Any]],
              let index = spaces.firstIndex(where: { ($0["ManagedSpaceID"] as? Int) == current }) else { return nil }
        return (index, spaces.count)
    }

    private static func pointerDisplayUUID() -> String? {
        guard let point = CGEvent(source: nil)?.location else { return nil }
        var id = CGDirectDisplayID(0), count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count > 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let sky: (connection: ConnectionFn?, copySpaces: CopySpacesFn?) = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else { return (nil, nil) }
        let connection = dlsym(handle, "CGSMainConnectionID").map { unsafeBitCast($0, to: ConnectionFn.self) }
        let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: CopySpacesFn.self) }
        return (connection, copy)
    }()
}
