import Foundation

/// The languages the UI is written in. English is the fallback.
public enum AppLanguage: String, CaseIterable, Sendable {
    case en
    case ko
    case ja
    case zhHans = "zh-Hans"

    /// The first language in the user's order of preference that the app supports
    /// (System Settings › General › Language & Region, including a per-app choice).
    public static func resolve(preferred: [String]) -> AppLanguage {
        for tag in preferred {
            let t = tag.lowercased()
            if t == "ko" || t.hasPrefix("ko-") { return .ko }
            if t == "ja" || t.hasPrefix("ja-") { return .ja }
            if t == "zh" || t.hasPrefix("zh-hans") || t == "zh-cn" || t == "zh-sg" { return .zhHans }
            if t == "en" || t.hasPrefix("en-") { return .en }
        }
        return .en
    }

    /// Chosen once at launch from the system's preferred languages.
    nonisolated(unsafe) public static var current: AppLanguage = resolve(preferred: Locale.preferredLanguages)
}

/// One user-visible text in every supported language, picked by `AppLanguage.current`.
public func L(ko: String, en: String, ja: String, zh: String) -> String {
    switch AppLanguage.current {
    case .ko: return ko
    case .en: return en
    case .ja: return ja
    case .zhHans: return zh
    }
}
