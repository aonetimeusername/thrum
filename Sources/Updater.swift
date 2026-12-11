import Foundation

/// Asks GitHub once a day whether a newer release exists. Sends nothing but the request itself;
/// installing stays manual (download the new DMG).
final class Updater: ObservableObject {
    static let repository = "aonetimeusername/thrum"
    static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!

    struct Release: Equatable {
        let version: String
        let page: URL
    }

    enum Outcome: Equatable { case newer(Release), upToDate, failed }

    /// Where the few values live: UserDefaults, or a dictionary in the self-test.
    struct Store {
        var get: (String) -> Any?
        var set: (String, Any?) -> Void

        static var standard: Store {
            Store(get: { UserDefaults.standard.object(forKey: $0) },
                  set: { key, value in
                      if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
                  })
        }
    }

    @Published private(set) var available: Release?
    @Published private(set) var lastResult = ""

    private let store: Store
    private static let lastCheckKey = "lastUpdateCheck"
    private static let foundVersionKey = "updateFoundVersion"
    private static let foundPageKey = "updateFoundPage"
    private var checking = false
    /// "Check now" was pressed: the next answer is shown, also when it belongs to a check already under way.
    private var manualWaiting = false
    private var lastAttempt = -Double.infinity

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    init(store: Store = .standard, current: String = Updater.currentVersion) {
        self.store = store
        // An update found before a restart is offered again, as long as it is newer than the version running.
        if let version = store.get(Self.foundVersionKey) as? String, Self.isNewer(version, than: current) {
            let page = (store.get(Self.foundPageKey) as? String).flatMap(URL.init(string:)) ?? Self.releasesPage
            available = Release(version: version, page: page)
        }
    }

    /// A day after a good answer, about an hour after a failed one. Asked at start, a little after waking (the network
    /// comes back later than the Mac), when the setting is switched on, and every hour while Thrum runs.
    static func isDue(now: Double, lastSuccess: Double, lastAttempt: Double) -> Bool {
        now - lastSuccess > 24 * 3600 && now - lastAttempt > retryAfterFailure
    }

    /// Under the hourly timer's period: a failed check is stamped a moment after a tick, so with a full hour the
    /// next tick would come a hair too early and the retry would slip to two hours.
    static let retryAfterFailure = 50 * 60.0

    /// How long the answer to "Check now" stays; the self-test shortens it.
    var noteStays = 60.0
    private var noteNumber = 0

    func checkIfDue() {
        let last = store.get(Self.lastCheckKey) as? Double ?? 0
        guard Self.isDue(now: Date().timeIntervalSince1970, lastSuccess: last, lastAttempt: lastAttempt) else { return }
        check()
    }

    func check(manual: Bool = false) {
        if manual { manualWaiting = true }
        guard !checking else { return }
        checking = true
        lastAttempt = Date().timeIntervalSince1970
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Thrum/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            var outcome = Outcome.failed
            if let data, (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? Self.releasesPage
                outcome = Self.isNewer(version, than: Self.currentVersion) ? .newer(Release(version: version, page: page)) : .upToDate
            } else {
                Log.write("update check failed: \(error?.localizedDescription ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")")
            }
            DispatchQueue.main.async { self?.finish(outcome) }
        }.resume()
    }

    /// Takes a check's answer (main thread). What was found is kept for the next start.
    func finish(_ outcome: Outcome) {
        checking = false
        if outcome != .failed { store.set(Self.lastCheckKey, Date().timeIntervalSince1970) }
        available = Self.merge(available, outcome)
        store.set(Self.foundVersionKey, available?.version)
        store.set(Self.foundPageKey, available?.page.absoluteString)
        if manualWaiting {
            manualWaiting = false
            switch outcome {
            case .newer: show("")
            case .upToDate: show(tr("You have the latest version", "У тебя последняя версия"))
            case .failed: show(tr("Couldn't reach GitHub", "GitHub не ответил"))
            }
        } else if case .newer = outcome {
            lastResult = ""
        }
    }

    /// What the panel offers after an answer: a failed check keeps the update found before.
    static func merge(_ current: Release?, _ outcome: Outcome) -> Release? {
        switch outcome {
        case .newer(let release): return release
        case .upToDate: return nil
        case .failed: return current
        }
    }

    /// The answer to "Check now" stays a minute. Counted, not compared: the same answer again a little later must
    /// get its own minute.
    func show(_ note: String) {
        lastResult = note
        noteNumber += 1
        guard !note.isEmpty else { return }
        let number = noteNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + noteStays) { [weak self] in
            if self?.noteNumber == number { self?.lastResult = "" }
        }
    }

    /// "1.10" is newer than "1.9"; missing parts count as 0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
