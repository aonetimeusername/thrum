import AppKit

/// Our other app, Uncork, offered once and at a sensible moment:
/// only on Macs it runs on (Apple Silicon), only if it isn't installed yet,
/// only after Thrum has been in use for a while, and never again after a click or a ×.
enum UncorkPromo {
    static let bundleID = "app.uncork"
    static let steamBundleID = "com.valvesoftware.steam"
    static let firstLaunchKey = "firstLaunchDate"
    static let doneKey = "uncorkCardDone"

    /// Every link says where it came from, so it's clear which place brings people.
    static func url(_ place: String) -> URL {
        URL(string: "https://uncorkmac.com/?src=thrum-\(place)")!
    }

    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// Worth mentioning at all on this Mac.
    static var relevant: Bool {
        if ProcessInfo.processInfo.environment["THRUM_UNCORK"] == "1" { return true }   // pictures and tests
        return isAppleSilicon && !isInstalled
    }

    /// The card waits a day if Steam is installed (Uncork is for Steam games), three days otherwise.
    static func cardDue(now: Date = Date()) -> Bool {
        let defaults = UserDefaults.standard
        guard relevant, !defaults.bool(forKey: doneKey) else { return false }
        let first = defaults.double(forKey: firstLaunchKey)
        guard first > 0 else { return false }
        let hasSteam = NSWorkspace.shared.urlForApplication(withBundleIdentifier: steamBundleID) != nil
        let days: Double = hasSteam ? 1 : 3
        return now.timeIntervalSince1970 - first > days * 86400
    }
}
