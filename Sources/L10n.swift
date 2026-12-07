import Foundation

/// English for everyone, Russian when the Mac's first preferred language is Russian.
/// Both texts sit side by side at the call site, so a change never forgets the other language.
/// THRUM_LANG=en|ru forces one (screenshots, tests).
enum L10n {
    static let isRussian: Bool = {
        if let forced = ProcessInfo.processInfo.environment["THRUM_LANG"] { return forced == "ru" }
        return (Locale.preferredLanguages.first ?? "en").hasPrefix("ru")
    }()
}

@inline(__always)
func tr(_ en: String, _ ru: String) -> String { L10n.isRussian ? ru : en }
